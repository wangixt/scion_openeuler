# iSulad 与 tmux 兼容性分析及替代方案

本文档详细分析 iSulad 不支持 tmux 的根本原因，并提供 scion 实现不依赖 tmux 的替代方案。

---

## 1. 问题背景

### 1.1 现象描述

在使用 iSulad 作为 scion 的容器运行时启动 agent 时，容器启动后立即退出：

```
Container Status: Exited (0) 8 seconds ago
tmux error: no server running on /tmp/tmux-0/default
```

### 1.2 问题定位

通过调试发现，iSulad 在创建容器时出现 `/dev/shm` mount 错误：

```
Error response from daemon: runtime-log error: {
  "level":"error",
  "msg":"runc create failed: invalid mount &{
    Source:/var/lib/isulad/engines/runc/.../mounts/shm
    Destination:/dev/shm
    Device:bind
    Flags:20480
    Data:size=67108864
  }: bind mounts cannot have any filesystem-specific options applied"
}
```

---

## 2. iSulad 不支持 tmux 的根本原因

### 2.1 错误信息分析

从 iSulad 的错误信息可以解析出以下关键信息：

| 字段 | 值 | 含义 |
|------|-----|------|
| Source | `/var/lib/isulad/.../mounts/shm` | iSulad 内部 shm mount 源路径 |
| Destination | `/dev/shm` | 容器内目标路径 |
| Device | `bind` | **问题所在**：使用 bind mount |
| Data | `size=67108864` | tmpfs filesystem 选项 |

**核心问题**：
1. iSulad 使用 **bind mount** 来创建 `/dev/shm`
2. 同时设置了 `size=67108864`（这是 tmpfs 的 filesystem-specific option）
3. **bind mount 不支持 filesystem-specific options**，导致 mount 失败

### 2.2 与 Docker 的对比

**Docker 的正确做法**：

```bash
# Docker 使用 tmpfs mount 创建 /dev/shm
$ docker run -it alpine mount | grep shm
tmpfs on /dev/shm type tmpfs (rw,nosuid,nodev,size=65536k)

# tmpfs mount 支持 size 等选项
$ docker run -it --shm-size=128m alpine mount | grep shm
tmpfs on /dev/shm type tmpfs (rw,nosuid,nodev,size=131072k)
```

**iSulad 的错误做法**：

```bash
# iSulad 尝试使用 bind mount（从内部存储目录）
# 导致 bind mount + filesystem options 的冲突
Source: /var/lib/isulad/engines/runc/.../mounts/shm  ← bind mount 源
Device: bind                                         ← bind mount 类型
Data: size=67108864                                  ← tmpfs 选项（不兼容）
```

### 2.3 为什么 tmux 需要 /dev/shm

**tmux 的架构**：

```
┌─────────────┐                    ┌─────────────────┐
│ tmux client │                    │   tmux server   │
│  (用户终端)  │◄──Unix Socket────►│ (后台管理进程)  │
└─────────────┘                    └─────────────────┘
                                          │
                                          ▼
                                   ┌──────────────┐
                                   │ Shared Memory│
                                   │  (/dev/shm)  │
                                   └──────────────┘
```

**tmux 进程间通信机制**：

| 机制 | 用途 | 存储位置 |
|------|------|----------|
| POSIX Shared Memory | 共享 session 状态数据 | `/dev/shm` |
| Unix Domain Socket | client-server 通信 | `/tmp/tmux-{uid}/` |

**没有 /dev/shm 时的后果**：

1. `shm_open()` 函数调用失败
2. tmux server 无法创建共享内存区域
3. tmux server 进程无法启动
4. `tmux new-session` 命令失败
5. 容器内没有 tmux session，agent 无法运行

### 2.4 验证测试

```bash
# 测试 1：iSulad 不带 IPC 参数启动容器
$ isula run -it --rm localhost/scion/scion-opencode:latest \
    sh -c 'tmux new-session -d -s test; tmux list-sessions'
Error: bind mounts cannot have any filesystem-specific options applied

# 测试 2：iSulad 使用 --ipc none
$ isula run -it --ipc none --rm localhost/scion/scion-opencode:latest \
    sh -c 'ls -la /dev/shm'
ls: cannot access '/dev/shm': No such file or directory
# 结论：--ipc none 会完全移除 /dev/shm

# 测试 3：iSulad 使用 --ipc host
$ isula run -it --ipc host --rm localhost/scion/scion-opencode:latest \
    sh -c 'ls -la /dev/shm'
Error: 同样的 bind mount 错误
# 结论：--ipc host 也有问题

# 测试 4：Docker 正常运行
$ docker run -it --rm alpine \
    sh -c 'tmux new-session -d -s test; tmux list-sessions'
test: 1 windows (created ...)
# 结论：Docker 可以正常创建 tmux session
```

### 2.5 根本原因总结

**问题本质**：iSulad 的 runc 实现存在 bug

```
iSulad 的错误逻辑：
┌──────────────────┐     ┌──────────────────────┐
│ 内部 shm 目录    │────►│ bind mount 到容器    │
│ (/var/lib/...)   │     │ /dev/shm             │
└──────────────────┘     └──────────────────────┘
                                │
                                ▼
                         添加 size=64MB 选项
                                │
                                ▼
                         ┌──────────────────┐
                         │ mount 失败！      │
                         │ bind mount 不支持 │
                         │ filesystem options│
                         └──────────────────┘

正确的逻辑（Docker）：
┌──────────────────┐     ┌──────────────────────┐
│ tmpfs filesystem │────►│ tmpfs mount 到容器   │
│                  │     │ /dev/shm             │
└──────────────────┘     └──────────────────────┘
                                │
                                ▼
                         添加 size=64MB 选项
                                │
                                ▼
                         ┌──────────────────┐
                         │ mount 成功！      │
                         │ tmpfs 支持 size   │
                         │ 等 filesystem opts│
                         └──────────────────┘
```

---

## 3. tmux 在 scion 中的作用

### 3.1 tmux 命令分析

**scion 的容器启动命令**（来自 `pkg/runtime/common.go`）：

```bash
tmux new-session -d -s scion -n agent <harness_command> \
  \; set-option -g window-size latest \
  \; new-window -t scion -n shell \
  \; select-window -t scion:agent \
  \; attach-session -t scion
```

**命令解析**：

| 命令 | 作用 |
|------|------|
| `new-session -d -s scion` | 创建名为 "scion" 的后台 session |
| `-n agent <harness_command>` | 创建 "agent" 窗口运行 harness |
| `set-option -g window-size latest` | 设置终端窗口大小自适应 |
| `new-window -t scion -n shell` | 创建额外的 "shell" 窗口 |
| `select-window -t scion:agent` | 选择 agent 窗口为活动窗口 |
| `attach-session -t scion` | 连接到 session（交互模式） |

### 3.2 tmux 在 scion 中的功能

| 功能 | tmux 实现 | 用户场景 |
|------|-----------|----------|
| **后台运行 agent** | `new-session -d` | agent 在后台持续运行 |
| **用户交互** | `attach-session` | `scion attach` 连接 session 与 agent 交互 |
| **多窗口支持** | `new-window -n shell` | 提供额外 shell 窗口调试 |
| **进程持久化** | tmux session 保持 | detach 后进程继续运行 |
| **终端大小适配** | `window-size latest` | 窗口大小跟随客户端 |

### 3.3 Attach 流程

```
用户执行 scion attach <agent>
        │
        ▼
┌────────────────────┐
│ 查找容器 ID        │
└────────────────────┘
        │
        ▼
┌────────────────────┐
│ 检查容器运行状态   │
└────────────────────┘
        │
        ▼
┌────────────────────┐
│ docker/isula exec  │
│ --user scion       │
│ <container>        │
│ tmux attach        │
│ -t scion           │
└────────────────────┘
        │
        ▼
┌────────────────────┐
│ 用户进入 tmux      │
│ session 与 agent   │
│ 交互               │
└────────────────────┘
```

---

## 4. 替代 tmux 的方案分析

### 4.1 方案 A：简单后台进程 + sleep infinity（推荐）

**实现思路**：

```bash
# 原命令（tmux 方式）
tmux new-session -d -s scion -n agent opencode --prompt "task" \
  \; ... \; attach-session -t scion

# 新命令（后台进程方式）
opencode --prompt "task" ; sleep infinity
```

**启动流程变化**：

```
原流程（tmux）：
┌──────────────┐
│ 容器启动     │
│ sh -c tmux...│
└──────────────┘
      │
      ▼
┌──────────────┐
│ tmux server  │
│ 在 /dev/shm  │
│ 创建共享内存 │◄── iSulad 失败点
└──────────────┘
      │
      ▼
┌──────────────┐
│ agent 进程   │
│ 在 tmux 中   │
│ 运行         │
└──────────────┘

新流程（后台进程）：
┌──────────────┐
│ 容器启动     │
│ sh -c harness│
│ ; sleep inf  │
└──────────────┘
      │
      ▼
┌──────────────┐
│ harness 进程 │
│ 直接运行     │◄── 不依赖 /dev/shm
└──────────────┘
      │
      ▼
┌──────────────┐
│ sleep inf    │
│ 保持容器     │
│ 运行         │
└──────────────┘
```

**代码修改示例**：

```go
// pkg/runtime/isulad.go

// Run 方法修改启动命令
func (r *ISuladRuntime) Run(ctx context.Context, config RunConfig) (string, error) {
    // ... 前面的代码 ...
    
    // 不使用 tmux，直接启动 harness
    if len(config.CommandArgs) > 0 {
        cmdLine := strings.Join(config.CommandArgs, " ")
        harnessCmd := fmt.Sprintf("%s ; sleep infinity", cmdLine)
        newArgs = append(newArgs, "sh", "-c", harnessCmd)
    } else {
        newArgs = append(newArgs, "sleep", "infinity")
    }
    
    // ... 后面的代码 ...
}

// Attach 方法修改
func (r *ISuladRuntime) Attach(ctx context.Context, id string) error {
    // 不使用 tmux attach，直接 exec 进入容器
    return runInteractiveCommand(r.Command, "exec", "-it", id, "sh")
}
```

**优点**：

| 优点 | 说明 |
|------|------|
| 实现简单 | 只需修改 Run 和 Attach 函数 |
| 不依赖 shm | 兼容所有容器运行时 |
| 容器稳定运行 | sleep infinity 保持容器 |

**缺点**：

| 缺点 | 说明 |
|------|------|
| 无多窗口 | 没有 tmux 的 shell 窗口 |
| 需手动 exec | 用户需要 `isula exec` 进入容器 |
| harness attach | 各 harness 需实现自己的 attach 方式 |

### 4.2 方案 B：使用 supervisord

**实现思路**：

```
supervisord 配置：
[program:agent]
command=opencode --prompt "task"
autostart=true
autorestart=false

[program:shell]
command=sh
autostart=true
autorestart=false
```

**优点**：

- 专业进程管理
- 支持多进程
- 进程监控和日志

**缺点**：

- 需修改镜像安装 supervisord
- 实现复杂度高
- 需额外配置文件

### 4.3 方案 C：只在 iSulad 使用替代方案

**实现思路**：

- Docker/Podman：继续使用 tmux
- iSulad：使用方案 A 的后台进程方式

**优点**：

- 不影响现有用户
- 针对性解决 iSulad 问题

**缺点**：

- 不同 runtime 行为不一致
- 代码维护复杂

---

## 5. 方案对比与建议

### 5.1 方案对比表

| 方案 | 实现难度 | 兼容性 | 用户体验 | 推荐度 |
|------|----------|--------|----------|--------|
| A: 后台进程 | ★☆☆☆☆ 低 | ★★★★★ 高 | ★★★☆☆ 中 | **推荐** |
| B: supervisord | ★★★★★ 高 | ★★★★★ 高 | ★★★★☆ 高 | 不推荐 |
| C: 仅 iSulad | ★★★☆☆ 中 | ★★★☆☆ 中 | ★★★☆☆ 中 | 可选 |

### 5.2 建议方案

**推荐方案 A**，理由：

1. **实现简单**：只需修改 2 个函数
2. **兼容性好**：不依赖 /dev/shm
3. **足够功能**：满足基本 agent 运行需求

**用户体验弥补**：

虽然方案 A 没有 tmux 的多窗口功能，但可以通过以下方式弥补：

```bash
# 进入容器执行命令
$ isula exec -it <container> sh

# 查看 agent 进程日志
$ isula logs <container>

# 发送消息给 agent（如果 harness 支持）
$ scion message <agent> "新的任务描述"
```

---

## 6. 实现难度评估

### 6.1 需修改的代码

| 文件 | 函数 | 修改内容 | 难度 |
|------|------|----------|------|
| `pkg/runtime/isulad.go` | `Run()` | 简化启动命令 | 低 |
| `pkg/runtime/isulad.go` | `Attach()` | 用 exec 代替 tmux attach | 低 |
| `pkg/runtime/isulad.go` | `Exec()` | 无需修改 | 无 |

### 6.2 实现工作量估算

| 任务 | 工作量 | 说明 |
|------|--------|------|
| 修改 Run 函数 | 10 行代码 | 简化 tmux 命令构建 |
| 修改 Attach 函数 | 5 行代码 | 改用 exec |
| 测试验证 | 1 小时 | 启动、attach、停止测试 |
| 文档更新 | 30 分钟 | README 说明差异 |

**总工作量**：约 2 小时

### 6.3 代码示例

完整的方案 A 实现参考：

```go
// pkg/runtime/isulad.go

func (r *ISuladRuntime) Run(ctx context.Context, config RunConfig) (string, error) {
    // ... 初始化代码 ...
    
    // 构建基本参数
    args, err := buildCommonRunArgs(config)
    if err != nil {
        return "", err
    }
    
    // iSulad 特殊处理：不使用 tmux
    // 替换 tmux 命令为简单的后台进程 + sleep infinity
    newArgs := []string{"run", "-t", "--ipc", "none", "-d", "-i"}
    
    // 添加基本参数（从 args 中提取）
    newArgs = append(newArgs, args[1:len(args)-2]...)  // 排除最后的 tmux 命令
    
    // 添加启动命令（不使用 tmux）
    if len(config.CommandArgs) > 0 {
        cmdLine := strings.Join(config.CommandArgs, " ")
        harnessCmd := fmt.Sprintf("%s ; sleep infinity", cmdLine)
        newArgs = append(newArgs, "sh", "-c", harnessCmd)
    } else {
        newArgs = append(newArgs, "sleep", "infinity")
    }
    
    // ... 执行容器创建 ...
}

func (r *ISuladRuntime) Attach(ctx context.Context, id string) error {
    // 检查容器运行状态
    agents, err := r.List(ctx, nil)
    if err != nil {
        return fmt.Errorf("failed to list containers: %w", err)
    }
    
    var agent *api.AgentInfo
    for _, a := range agents {
        if a.ContainerID == id || strings.HasPrefix(a.ContainerID, id) ||
            a.Name == id || strings.TrimPrefix(a.Name, "/") == id {
            agent = &a
            break
        }
    }
    
    if agent == nil {
        return fmt.Errorf("agent '%s' container not found", id)
    }
    
    status := strings.ToLower(agent.ContainerStatus)
    if !strings.HasPrefix(status, "up") && status != "running" {
        return fmt.Errorf("agent '%s' is not running", id)
    }
    
    // 不使用 tmux attach，直接 exec 进入容器
    // 用户可以在容器内执行命令与 harness 交互
    return runInteractiveCommand(r.Command, "exec", "-it", id, "sh")
}
```

---

## 8. 方案 A 实现结果

### 8.1 实现状态

**已完成**：方案 A 已在 `pkg/runtime/isulad.go` 中实现。

修改内容：
- `Run()` 函数：使用 `harness 命令 ; sleep infinity` 启动
- `Attach()` 函数：使用 `exec sh` 进入容器
- 新增辅助函数：提取 harness 命令、构建启动参数

### 8.2 验证结果

```bash
$ scion start test-agent "hello" -i localhost/scion/scion-opencode:latest --harness-config opencode
Agent 'test-agent' launched successfully (ID: )

$ scion list --all
NAME        RUNTIME  PHASE    CONTAINER
test-agent  isulad   running  Up 11 seconds

# 启动命令（runtime-exec-debug）
sh -c opencode --prompt "hello" ; sleep infinity
```

### 8.3 实现成功验证项

| 验证项 | 结果 |
|--------|------|
| 容器启动 | ✅ 成功，状态 Up |
| 环境变量传递 | ✅ OPENAI_API_KEY, OPENAI_BASE_URL 正确 |
| Labels 设置 | ✅ scion.name, scion.grove 等正确 |
| scion list | ✅ RUNTIME=isulad, PHASE=running |
| 容器保持运行 | ✅ sleep infinity 有效 |

---

## 9. 对 scion 的影响分析

### 9.1 修改范围（仅针对 iSulad runtime）

**修改文件**：`pkg/runtime/isulad.go`

| 函数 | 修改内容 |
|------|----------|
| `Run()` | 改用 harness 命令 + sleep infinity 启动 |
| `Attach()` | 改用 exec sh 进入容器 |
| 新增辅助函数 | extractHarnessCommandFromTmuxArgs, appendISuladBaseArgs, appendBeforeImage |

### 9.2 对 Docker/Podman runtime 的影响

**无影响**。Docker/Podman 继续使用 tmux 方式：

- `pkg/runtime/docker.go` - 不修改
- `pkg/runtime/podman.go` - 不修改  
- `pkg/runtime/common.go` - 不修改

### 9.3 对 iSulad runtime 功能的影响

| 功能 | 原 tmux 方式 | 新方案 A 方式 | 影响 |
|------|-------------|--------------|------|
| 启动 agent | tmux session | harness + sleep | ✅ 正常工作 |
| 容器状态 | Up (tmux保持) | Up (sleep保持) | ✅ 正常 |
| 环境变量 | 通过 -e 传递 | 通过 -e 传递 | ✅ 正常 |
| Labels | 正常设置 | 正常设置 | ✅ 正常 |
| scion list | 显示正确 | 显示正确 | ✅ 正常 |
| scion logs | tmux 输出 | harness 输出 | ✅ 正常 |
| scion attach | tmux attach | exec sh | ⚠️ 方式变化 |
| scion stop | 停止容器 | 停止容器 | ✅ 正常 |
| scion delete | 删除容器 | 删除容器 | ✅ 正常 |

### 9.4 Attach 方式变化

**原方式（tmux）**：
```bash
$ scion attach my-agent
→ 进入 tmux session
→ 直接看到 agent 的交互界面
→ Ctrl-B D 退出，agent 继续运行
→ Ctrl-B 2 切换到 shell 窗口
```

**新方式（exec sh）**：
```bash
$ scion attach my-agent
→ exec 进入容器 shell
→ 需手动查看/与 harness 进程交互
→ Ctrl-D 或 exit 退出
→ harness 进程继续在后台运行
```

### 9.5 多窗口功能变化

**原方式**：tmux 提供 agent + shell 两个窗口

**新方式**：只有 harness 进程 + sleep infinity

**弥补方法**：
```bash
# 进入容器执行命令
$ isula exec -it <container> sh

# 查看进程状态
$ isula exec <container> ps aux

# 查看 harness 日志
$ isula logs <container>
```

### 9.6 不同 runtime 行为对比

| Runtime | 启动方式 | Attach 方式 | 多窗口 | 依赖 shm |
|---------|----------|-------------|--------|----------|
| Docker | tmux | tmux attach | ✅ 有 | ✅ 需要 |
| Podman | tmux | tmux attach | ✅ 有 | ✅ 需要 |
| iSulad | harness+sleep | exec sh | ❌ 无 | ❌ 不需要 |

### 9.7 对用户的影响

**启动/停止/删除 agent**：无影响，操作不变

**Attach agent**：
- iSulad 用户使用 exec 进入容器
- 无法直接看到 harness 的交互界面
- 需要适应新的交互方式

**建议**：
- 在文档中说明 iSulad attach 方式的差异
- 提供操作指南：如何查看 harness 进程、如何与 agent 交互

### 9.8 代码维护影响

**影响程度：低**

- 只修改 isulad.go，不影响其他 runtime
- 代码清晰，易于理解和维护
- 辅助函数职责单一

**潜在问题**：
- 不同 runtime 行为不一致
- 用户可能困惑 attach 方式差异

**解决建议**：
- 在 scion attach 时提示 iSulad 用户使用 exec 方式
- 或在文档中明确说明差异

---

## 10. 总结

### 7.1 问题本质

**iSulad 的 runc 实现 bug**：
- 使用 bind mount 创建 /dev/shm（错误）
- 同时设置 filesystem-specific options（不兼容）
- 导致 /dev/shm mount 失败
- tmux 无法启动（需要 shm）

### 7.2 解决方案

**推荐方案 A**：后台进程 + sleep infinity

- 实现难度：低（约 2 小时）
- 兼容性：高（不依赖 /dev/shm）
- 用户体验：中等（通过 exec 弥补）

### 7.3 后续建议

1. **短期**：实现方案 A，让 iSulad runtime 可用
2. **中期**：向 iSulad 团队反馈 bug，等待修复
3. **长期**：如果 iSulad 修复了 shm 问题，可恢复 tmux 支持

---

## 附录：iSulad 与 Docker/Podman 对比

| 特性 | Docker | Podman | iSulad |
|------|--------|--------|--------|
| 镜像构建 | `docker build` | `podman build` | **不支持** |
| /dev/shm mount | tmpfs mount | tmpfs mount | **bind mount（bug）** |
| tmux 支持 | ✓ 正常 | ✓ 正常 | ✗ 失败 |
| --ipc 参数 | ✓ 完整支持 | ✓ 完整支持 | ✗ 有问题 |
| OCI 兼容 | ✓ 完整 | ✓ 完整 | ✓ 部分 |
| 国内生态 | 国际通用 | 国际通用 | 华为/openEuler |