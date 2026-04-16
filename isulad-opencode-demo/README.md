# OpenCode Demo with iSulad Runtime

本项目实现了使用 iSulad 作为容器运行时来运行 Scion Agent，并提供了一个完整的 OpenCode Demo 示例。

**注意**：由于 iSulad 的 runc 实现对 shm mount 有特殊限制，本实现使用方案 A（不依赖 tmux）来启动 agent。

**重要说明**：
- iSulad 不支持 tmux（需要 /dev/shm 共享内存）
- 本实现使用 `harness 命令 + sleep infinity` 方式启动容器
- Attach 使用 `exec sh` 代替 `tmux attach`
- 详细技术分析见 `iSulad-tmux-analysis.md`

## 目录结构

```
isulad-opencode-demo/
├── README.md                    # 本文档
├── iSulad-tmux-analysis.md      # 技术分析文档
├── Dockerfile.opendecode        # 镜像构建文件（安装 opencode）
├── build-images.sh              # 构建容器镜像脚本
├── run-opencode-demo.sh         # 运行 demo 脚本
├── settings.yaml                # Scion 全局配置（使用 iSulad runtime）
├── harness-configs/
│   └── opencode/
│       └── config.yaml          # OpenCode harness 配置
├── templates/
│   └── opencode/
│       ├── scion-agent.yaml     # Agent 模板定义
│       └── agents.md            # Agent 指令文档
└── demo-workspace/              # Demo 工作目录（运行时创建）
```

## 前置要求

### 1. 安装 iSulad

iSulad 是华为开源的轻量级容器运行时，兼容 OCI 标准。

```bash
# 在 CentOS/RHEL/openEuler 上安装
yum install -y iSulad

# 启动服务
systemctl start isulad
systemctl enable isulad

# 检查状态
isula --version
isula ps
```

### 2. 构建并安装 Scion CLI

```bash
# 在 Scion 项目根目录构建
cd /home/test/scion
go build -o /usr/local/bin/scion ./cmd/scion/
go build -o /usr/local/bin/sciontool ./cmd/sciontool/

# 检查安装
scion --version
```

## 快速开始

### 步骤 1: 构建容器镜像

**重要**：镜像需要包含 `opencode` 命令。如果现有镜像缺少 opencode，请按以下步骤构建：

```bash
cd /home/test/scion/isulad-opencode-demo

# 使用 Docker 构建镜像（iSulad 不支持 build）
docker build -f Dockerfile.opendecode -t localhost/scion/scion-opencode:latest .

# 导入镜像到 iSulad
docker save localhost/scion/scion-opencode:latest -o /tmp/scion-opencode.tar
isula load -i /tmp/scion-opencode.tar

# 验证镜像
isula run --ipc none --rm localhost/scion/scion-opencode:latest which opencode
# 应输出: /usr/local/bin/opencode
```

### 步骤 2: 设置环境变量

```bash
# 设置 DeepSeek API Key
export DEEPSEEK_API_KEY=sk-05f44bfa0ba94367bb58c714e5729566

# 设置 Scion profile（可选，已在 settings.yaml 中配置）
export SCION_ACTIVE_PROFILE=isulad
```

### 步骤 3: 启动 Agent

```bash
# 进入 demo workspace
cd /home/test/scion/isulad-opencode-demo/demo-workspace

# 启动 agent
scion start demo-agent "写一个简单的 Python hello world 程序" \
  -i localhost/scion/scion-opencode:latest \
  --harness-config opencode

# 输出:
# Starting agent 'demo-agent'...
# Auth: resolved as auth-file
# Agent 'demo-agent' launched successfully (ID: )
```

### 步骤 4: 检查 Agent 状态

```bash
# 查看运行中的 agent
scion list --all

# 输出示例:
# NAME        TEMPLATE       RUNTIME  PHASE    CONTAINER
# demo-agent  opencode-demo  isulad   running  Up 17 seconds

# 查看容器进程
isula exec demo-workspace--demo-agent ps aux

# 查看环境变量
isula exec demo-workspace--demo-agent env | grep OPENAI

# 查看 agent 日志
isula logs demo-workspace--demo-agent
```

### 步骤 5: 与 Agent 交互

由于 iSulad 不支持 tmux，attach 方式与 Docker/Podman 不同：

```bash
# 进入容器（iSulad 方式）
scion attach demo-agent
# 或直接使用 isula
isula exec -it demo-workspace--demo-agent sh

# 进入容器后可以:
# - 查看进程: ps aux
# - 查看文件: ls -la /workspace
# - 查看日志输出: cat /var/log/...
# - 与 harness 进程交互（如果支持）

# 退出容器
exit  # 或 Ctrl-D
```

### 步骤 6: 管理 Agent

```bash
# 停止 agent
scion stop demo-agent

# 删除 agent
scion delete demo-agent

# 重新启动已存在的 agent
scion start demo-agent "新的任务"
```

## 配置说明

### settings.yaml（全局配置）

```yaml
schema_version: "1"
active_profile: isulad          # 使用 isulad profile
default_template: opencode-demo # 默认使用 opencode 模板
default_harness_config: opencode # 默认使用 opencode harness

runtimes:
  isulad:
    type: isulad
    host: ""

profiles:
  isulad:
    runtime: isulad
```

### harness-configs/opencode/config.yaml

```yaml
harness: opencode
image: localhost/scion/scion-opencode:latest
user: root

# 环境变量
env:
  OPENAI_API_KEY: sk-05f44bfa0ba94367bb58c714e5729566
  OPENAI_BASE_URL: https://api.deepseek.com
```

## iSulad 与 Docker/Podman 行为差异

| Runtime | 启动方式 | Attach 方式 | 多窗口 | 依赖 /dev/shm |
|---------|----------|-------------|--------|---------------|
| Docker | tmux | tmux attach | ✅ 有 | ✅ 需要 |
| Podman | tmux | tmux attach | ✅ 有 | ✅ 需要 |
| iSulad | harness+sleep | exec sh | ❌ 无 | ❌ 不需要 |

### Attach 差异说明

**Docker/Podman（tmux 方式）**：
```bash
$ scion attach demo-agent
→ 进入 tmux session
→ 直接看到 agent 交互界面
→ Ctrl-B D 退出，agent 继续运行
→ Ctrl-B 2 切换到 shell 窗口
```

**iSulad（exec 方式）**：
```bash
$ scion attach demo-agent
→ exec 进入容器 shell
→ 需手动查看 harness 进程
→ Ctrl-D 或 exit 退出
→ harness 进程继续运行
```

## 常见问题

### Q: 镜像构建失败

检查 Docker 是否可用，网络是否正常：
```bash
docker --version
docker pull node:20-slim  # 测试网络
```

### Q: opencode 命令找不到

重新构建镜像，确保安装 opencode：
```bash
docker build -f Dockerfile.opendecode -t localhost/scion/scion-opencode:latest .
docker save localhost/scion/scion-opencode:latest -o /tmp/scion-opencode.tar
isula load -i /tmp/scion-opencode.tar
```

### Q: 容器启动后立即退出

检查启动命令是否正确：
```bash
cat /home/test/scion/isulad-opencode-demo/demo-workspace/.scion/agents/demo-agent/runtime-exec-debug
# 应包含: opencode --prompt ... ; sleep infinity
```

### Q: API Key 没有传递

检查环境变量和 harness-config：
```bash
isula exec demo-workspace--demo-agent env | grep OPENAI
# 应输出:
# OPENAI_API_KEY=sk-...
# OPENAI_BASE_URL=https://api.deepseek.com
```

### Q: scion list 找不到 agent

确保在正确的 grove 目录运行：
```bash
cd /home/test/scion/isulad-opencode-demo/demo-workspace
scion list --all
```

## 代码变更说明

### 新增/修改文件

| 文件 | 说明 |
|------|------|
| `pkg/runtime/isulad.go` | iSulad runtime 实现（方案 A） |
| `pkg/runtime/factory.go` | 添加 isulad runtime 支持 |
| `isulad-opencode-demo/` | Demo 文件夹 |
| `Dockerfile.opendecode` | 镜像构建文件 |

### 核心实现

`pkg/runtime/isulad.go` 的关键修改：

```go
// Run() 函数：使用 harness 命令 + sleep infinity 启动
func (r *ISuladRuntime) Run(ctx context.Context, config RunConfig) (string, error) {
    // ...
    // 启动命令：harness 进程 + sleep infinity
    args = append(args, "sh", "-c", fmt.Sprintf("%s ; sleep infinity", harnessCmd))
    // ...
}

// Attach() 函数：使用 exec sh 进入容器
func (r *ISuladRuntime) Attach(ctx context.Context, id string) error {
    // 不使用 tmux attach，直接 exec 进入容器
    return runInteractiveCommand(r.Command, "exec", "-it", agent.ContainerID, "sh")
}
```

## 参考链接

- [iSulad 官方文档](https://gitee.com/openeuler/iSulad)
- [Scion 项目文档](https://googlecloudplatform.github.io/scion/)
- [OpenCode](https://opencode.ai)
- [DeepSeek API](https://platform.deepseek.com/docs)
- [技术分析文档](./iSulad-tmux-analysis.md)

---

## 一键运行 Demo

```bash
#!/bin/bash
# 一键运行脚本

# 1. 设置环境变量
export DEEPSEEK_API_KEY=sk-05f44bfa0ba94367bb58c714e5729566

# 2. 构建镜像（如果需要）
cd /home/test/scion/isulad-opencode-demo
docker build -f Dockerfile.opendecode -t localhost/scion/scion-opencode:latest .
docker save localhost/scion/scion-opencode:latest -o /tmp/scion-opencode.tar
isula load -i /tmp/scion-opencode.tar

# 3. 启动 agent
cd demo-workspace
scion start demo-agent "写一个 Python hello world 程序" \
  -i localhost/scion/scion-opencode:latest \
  --harness-config opencode

# 4. 查看状态
sleep 10
scion list --all
isula ps -a | grep demo-agent

# 5. 查看日志
isula logs demo-workspace--demo-agent
```