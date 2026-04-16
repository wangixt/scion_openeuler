// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

package runtime

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os/exec"
	"strings"

	"github.com/GoogleCloudPlatform/scion/pkg/api"
	"github.com/GoogleCloudPlatform/scion/pkg/gcp"
	"github.com/GoogleCloudPlatform/scion/pkg/util"
)

type ISuladRuntime struct {
	Command string
	Host    string
}

func NewISuladRuntime() *ISuladRuntime {
	return &ISuladRuntime{
		Command: "isula",
	}
}

func (r *ISuladRuntime) Name() string {
	return "isulad"
}

func (r *ISuladRuntime) ExecUser() string {
	// TODO: When running with iSulad, some images may not have scion user.
	// For now, return root to allow containers to work.
	// This should be adjusted based on the actual user in the container.
	return "root"
}

func (r *ISuladRuntime) Run(ctx context.Context, config RunConfig) (string, error) {
	var secretMountSpecs []string
	if config.HomeDir != "" && len(config.ResolvedSecrets) > 0 {
		mounts, err := writeFileSecrets(config.HomeDir, util.GetHomeDir(config.UnixUsername), config.ResolvedSecrets)
		if err != nil {
			return "", fmt.Errorf("failed to stage file secrets: %w", err)
		}
		secretMountSpecs = mounts

		if err := writeVariableSecrets(config.HomeDir, config.ResolvedSecrets); err != nil {
			return "", fmt.Errorf("failed to write variable secrets: %w", err)
		}
	}

	if credPath := findGCPTelemetryCredentialPath(config.ResolvedSecrets, util.GetHomeDir(config.UnixUsername)); credPath != "" {
		config.Env = append(config.Env, telemetryGCPCredentialsEnvVar+"="+credPath)
	}

	// 先调用 buildCommonRunArgs 获取基本参数和 harness 命令
	commonArgs, err := buildCommonRunArgs(config)
	if err != nil {
		return "", err
	}

	// 从 commonArgs 中提取 harness 命令（tmux 命令中的部分）
	harnessCmd := extractHarnessCommandFromTmuxArgs(commonArgs)

	// 构建 iSulad 专用的启动参数（不使用 tmux）
	args := []string{"run", "-t", "-d", "-i", "--ipc", "none"}

	// 从 commonArgs 中提取基本参数（排除 tmux 命令部分）
	args = appendISuladBaseArgs(args, commonArgs, config)

	// 资源限制
	if config.Resources != nil {
		if config.Resources.Limits.Memory != "" {
			bytes, err := util.ParseMemory(config.Resources.Limits.Memory)
			if err != nil {
				return "", fmt.Errorf("invalid memory limit %q: %w", config.Resources.Limits.Memory, err)
			}
			args = appendBeforeImage(args, "--memory", util.FormatMemoryForDocker(bytes))
		}
		if config.Resources.Requests.Memory != "" {
			bytes, err := util.ParseMemory(config.Resources.Requests.Memory)
			if err != nil {
				return "", fmt.Errorf("invalid memory request %q: %w", config.Resources.Requests.Memory, err)
			}
			args = appendBeforeImage(args, "--memory-reservation", util.FormatMemoryForDocker(bytes))
		}
		if config.Resources.Limits.CPU != "" {
			cores, err := util.ParseCPU(config.Resources.Limits.CPU)
			if err != nil {
				return "", fmt.Errorf("invalid cpu limit %q: %w", config.Resources.Limits.CPU, err)
			}
			args = appendBeforeImage(args, "--cpus", util.FormatCPU(cores))
		}
	}

	// 卷挂载
	args = insertVolumeFlags(args, config.Image, secretMountSpecs)

	// 添加镜像名（在启动命令之前）
	args = append(args, config.Image)

	// 启动命令（方案 A：harness 进程 + sleep infinity）
	if harnessCmd != "" {
		args = append(args, "sh", "-c", fmt.Sprintf("%s ; sleep infinity", harnessCmd))
	} else {
		args = append(args, "sh", "-c", "sleep infinity")
	}

	WriteRuntimeDebugFile(config, r.Command, args)

	out, err := runSimpleCommand(ctx, r.Command, args...)
	if err != nil {
		return "", fmt.Errorf("container run failed: %w (output: %s)", err, out)
	}

	return strings.TrimSpace(out), nil
}

// extractHarnessCommandFromTmuxArgs 从 tmux 命令参数中提取 harness 命令
// tmux 命令格式: tmux new-session -d -s scion -n agent <harness_cmd> \; ...
func extractHarnessCommandFromTmuxArgs(args []string) string {
	for _, arg := range args {
		// 查找 tmux 命令
		if strings.Contains(arg, "tmux new-session") {
			// 提取 harness 命令部分
			// 格式: tmux new-session -d -s scion -n agent <harness_cmd> \; ...

			// 找到 "-n agent" 之后到第一个 "\;" 之间的内容
			agentIdx := strings.Index(arg, "-n agent")
			if agentIdx == -1 {
				continue
			}

			// 从 "-n agent" 之后开始
			rest := arg[agentIdx+8:] // len("-n agent") = 8

			// 找到第一个 "\;" 的位置
			semiIdx := strings.Index(rest, "\\;")
			if semiIdx == -1 {
				// 没有 \;，取到末尾
				return strings.TrimSpace(rest)
			}

			// 提取 harness 命令
			harnessCmd := strings.TrimSpace(rest[:semiIdx])
			return harnessCmd
		}
	}
	return ""
}

// appendISuladBaseArgs 从 commonArgs 中提取基本参数（排除 tmux 命令）
func appendISuladBaseArgs(args []string, commonArgs []string, config RunConfig) []string {
	// 提取 -e (环境变量), --label, --workdir, --name, -v (卷挂载) 等参数
	skipNext := false
	for i, arg := range commonArgs {
		if skipNext {
			skipNext = false
			continue
		}

		// 跳过 run, -d, -i 等基础命令（我们自己构建了）
		if i == 0 && arg == "run" {
			continue
		}
		if arg == "-d" || arg == "-i" || arg == "-t" {
			continue
		}

		// 跳过 tmux 命令部分
		if arg == "sh" && i+1 < len(commonArgs) && commonArgs[i+1] == "-c" {
			skipNext = true // 跳过 "-c"
			if i+2 < len(commonArgs) {
				// 下一个是 tmux 命令，也跳过
			}
			break // 跳过剩余的 tmux 命令
		}

		// 添加需要的参数
		if strings.HasPrefix(arg, "-e") ||
			strings.HasPrefix(arg, "--label") ||
			strings.HasPrefix(arg, "--name") ||
			strings.HasPrefix(arg, "--workdir") ||
			strings.HasPrefix(arg, "-v") ||
			strings.HasPrefix(arg, "--volume") {
			args = append(args, arg)
		}

		// 处理需要值的参数
		if arg == "-e" || arg == "--label" || arg == "--name" || arg == "--workdir" || arg == "-v" {
			if i+1 < len(commonArgs) {
				args = append(args, commonArgs[i+1])
				skipNext = true
			}
		}
	}

	// 确保必要的参数存在
	hasName := false
	for _, arg := range args {
		if arg == "--name" {
			hasName = true
			break
		}
	}
	if !hasName && config.Name != "" {
		args = append(args, "--name", config.Name)
	}

	return args
}

// appendBeforeImage 在镜像参数之前插入参数
func appendBeforeImage(args []string, flag string, value string) []string {
	// 找到镜像的位置（最后一个不以 - 开头的参数之前）
	imageIdx := -1
	for i := len(args) - 1; i >= 0; i-- {
		if !strings.HasPrefix(args[i], "-") && !strings.Contains(args[i], "=") {
			// 可能是镜像名
			if strings.Contains(args[i], "/") || strings.Contains(args[i], ":") {
				imageIdx = i
				break
			}
		}
	}

	if imageIdx == -1 {
		// 没找到镜像，直接追加
		return append(args, flag, value)
	}

	// 在镜像之前插入
	newArgs := args[:imageIdx]
	newArgs = append(newArgs, flag, value)
	newArgs = append(newArgs, args[imageIdx:]...)
	return newArgs
}

func (r *ISuladRuntime) Stop(ctx context.Context, id string) error {
	out, err := runSimpleCommand(ctx, r.Command, "stop", id)
	if err != nil && out != "" {
		return fmt.Errorf("%w: %s", err, strings.TrimSpace(out))
	}
	return err
}

func (r *ISuladRuntime) Delete(ctx context.Context, id string) error {
	_, err := runSimpleCommand(ctx, r.Command, "rm", "-f", id)
	return err
}

type isuladListOutput struct {
	ID     string `json:"ID"`
	Names  string `json:"Names"`
	Status string `json:"Status"`
	Image  string `json:"Image"`
	Labels string `json:"Labels"`
}

func (r *ISuladRuntime) List(ctx context.Context, labelFilter map[string]string) ([]api.AgentInfo, error) {
	args := []string{"ps", "-a", "--format", "{{.ID}}|{{.Names}}|{{.Status}}|{{.Image}}"}
	cmd := exec.CommandContext(ctx, r.Command, args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return nil, fmt.Errorf("isula ps failed: %w", err)
	}

	var agents []api.AgentInfo
	lines := strings.Split(strings.TrimSpace(string(out)), "\n")
	for _, line := range lines {
		if line == "" {
			continue
		}
		parts := strings.Split(line, "|")
		if len(parts) < 4 {
			continue
		}
		id := parts[0]
		name := parts[1]
		status := parts[2]
		image := parts[3]

		// Get labels via inspect
		inspectOut, err := runSimpleCommand(ctx, r.Command, "inspect", "--format", "{{json .Config.Labels}}", id)
		if err != nil {
			continue
		}

		labels := make(map[string]string)
		if inspectOut != "" && inspectOut != "null" {
			if err := json.Unmarshal([]byte(inspectOut), &labels); err != nil {
				continue
			}
		}

		match := true
		for k, v := range labelFilter {
			if labels[k] != v {
				match = false
				break
			}
		}

		if match {
			agentName := labels["scion.name"]
			if agentName == "" {
				agentName = name
			}
			agents = append(agents, api.AgentInfo{
				ContainerID:     id,
				Name:            agentName,
				ContainerStatus: status,
				Phase:           phaseFromContainerStatus(status),
				Image:           image,
				Labels:          labels,
				Annotations:     labels,
				Template:        labels["scion.template"],
				HarnessConfig:   labels["scion.harness_config"],
				HarnessAuth:     labels["scion.harness_auth"],
				Grove:           labels["scion.grove"],
				GroveID:         labels["scion.grove_id"],
				GrovePath:       labels["scion.grove_path"],
				Runtime:         r.Name(),
			})
		}
	}

	return agents, nil
}

func (r *ISuladRuntime) GetLogs(ctx context.Context, id string) (string, error) {
	return runSimpleCommand(ctx, r.Command, "logs", id)
}

func (r *ISuladRuntime) Attach(ctx context.Context, id string) error {
	agents, err := r.List(ctx, nil)
	if err != nil {
		return fmt.Errorf("failed to list containers: %w", err)
	}

	var agent *api.AgentInfo
	for _, a := range agents {
		if a.ContainerID == id || (len(id) >= 12 && strings.HasPrefix(a.ContainerID, id)) || (len(a.ContainerID) >= 12 && strings.HasPrefix(id, a.ContainerID)) ||
			a.Name == id || a.Name == "/"+id || strings.TrimPrefix(a.Name, "/") == id {
			agent = &a
			break
		}
	}

	if agent == nil {
		return fmt.Errorf("agent '%s' container not found. It may have exited and been removed.", id)
	}

	status := strings.ToLower(agent.ContainerStatus)
	if !strings.HasPrefix(status, "up") && status != "running" {
		return fmt.Errorf("agent '%s' is not running (status: %s). Use 'scion start %s' to resume it.", id, agent.ContainerStatus, id)
	}

	// iSulad 方案 A：不使用 tmux attach
	// 直接 exec 进入容器，用户可以在容器内与 harness 进程交互
	// 使用 root 用户（因为 ExecUser() 返回 root）
	return runInteractiveCommand(r.Command, "exec", "-it", agent.ContainerID, "sh")
}

func (r *ISuladRuntime) ImageExists(ctx context.Context, image string) (bool, error) {
	_, err := runSimpleCommand(ctx, r.Command, "inspect", image)
	return err == nil, nil
}

func (r *ISuladRuntime) PullImage(ctx context.Context, image string) error {
	return runInteractiveCommand(r.Command, "pull", image)
}

func (r *ISuladRuntime) Sync(ctx context.Context, id string, direction SyncDirection) error {
	agents, err := r.List(ctx, nil)
	if err != nil {
		return fmt.Errorf("failed to list containers: %w", err)
	}

	var agent *api.AgentInfo
	for _, a := range agents {
		if a.ContainerID == id || (len(id) >= 12 && strings.HasPrefix(a.ContainerID, id)) || (len(a.ContainerID) >= 12 && strings.HasPrefix(id, a.ContainerID)) ||
			a.Name == id || a.Name == "/"+id || strings.TrimPrefix(a.Name, "/") == id {
			agent = &a
			break
		}
	}

	if agent == nil {
		return fmt.Errorf("agent '%s' container not found", id)
	}

	if val, ok := agent.Labels["scion.gcs_volumes"]; ok && val != "" {
		decoded, err := base64.StdEncoding.DecodeString(val)
		if err != nil {
			return fmt.Errorf("failed to decode gcs volume info: %w", err)
		}

		type gcsVolInfo struct {
			Source string `json:"source"`
			Target string `json:"target"`
			Bucket string `json:"bucket"`
			Prefix string `json:"prefix"`
		}
		var vols []gcsVolInfo
		if err := json.Unmarshal(decoded, &vols); err != nil {
			return fmt.Errorf("failed to parse gcs volume info: %w", err)
		}

		for _, v := range vols {
			if v.Source == "" {
				continue
			}
			if direction == SyncTo {
				if err := gcp.SyncToGCS(ctx, v.Source, v.Bucket, v.Prefix); err != nil {
					return fmt.Errorf("failed to sync to GCS: %w", err)
				}
			} else if direction == SyncFrom {
				if err := gcp.SyncFromGCS(ctx, v.Bucket, v.Prefix, v.Source); err != nil {
					return fmt.Errorf("failed to sync from GCS: %w", err)
				}
			} else {
				return fmt.Errorf("sync direction must be specified for GCS volumes")
			}
		}
		return nil
	}

	return nil
}

func (r *ISuladRuntime) Exec(ctx context.Context, id string, cmd []string) (string, error) {
	if agents, err := r.List(ctx, nil); err == nil {
		id = resolveContainerID(agents, id)
	}
	args := append([]string{"exec", "--user", "scion", id}, cmd...)
	return runSimpleCommand(ctx, r.Command, args...)
}

func (r *ISuladRuntime) GetWorkspacePath(ctx context.Context, id string) (string, error) {
	out, err := runSimpleCommand(ctx, r.Command, "inspect", "--format", "{{json .Mounts}}", id)
	if err != nil {
		return "", fmt.Errorf("failed to inspect container: %w", err)
	}

	type mountInfo struct {
		Source      string `json:"Source"`
		Destination string `json:"Destination"`
		Type        string `json:"Type"`
	}

	var mounts []mountInfo
	if err := json.Unmarshal([]byte(out), &mounts); err != nil {
		return "", fmt.Errorf("failed to parse mounts: %w", err)
	}

	for _, m := range mounts {
		if m.Destination == "/workspace" {
			return m.Source, nil
		}
	}

	return "", fmt.Errorf("no /workspace mount found for container %s", id)
}
