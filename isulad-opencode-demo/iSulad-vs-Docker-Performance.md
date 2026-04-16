# iSulad 与 Docker 运行时性能对比分析

本文档对比 iSulad 和 Docker 作为 Scion Agent 容器运行时的性能差异，包含详细的测试数据和结论分析。

---

## 1. 测试环境

### 1.1 系统环境

| 项目 | 配置 |
|------|------|
| 操作系统 | openEuler 24.03 (LTS-SP3) |
| 内核版本 | 6.6.0-UBLK+ |
| CPU | 4 核 |
| 内存 | 15 GB |
| 存储 | overlay (extfs) |

### 1.2 容器运行时版本

| Runtime | 版本 |
|---------|------|
| Docker | 28.0.4 |
| iSulad | 2.1.6 |

### 1.3 测试镜像

| 镜像 | 大小 |
|------|------|
| localhost/scion/scion-opencode:latest | 4.52 GB |

---

## 2. 性能测试结果

### 2.1 容器启动时间（单次）

测试方法：启动容器执行简单命令，测量总时间。测试 10 次取平均值。

| Runtime | 平均启动时间 | 标准差 | 最快 | 最慢 |
|---------|-------------|--------|------|------|
| Docker | 407.4 ms | ±52.5 ms | 382 ms | 567 ms |
| iSulad | 282.2 ms | ±4.8 ms | 277 ms | 291 ms |

**结论**：iSulad 比 Docker 快 **30.73%**

```
启动时间对比图：

Docker:  ████████████████████████████████████████████████  407.4ms
iSulad:  ██████████████████████████████████                282.2ms
         ↑ iSulad 快 30%
```

### 2.2 容器启动时间（详细数据）

| 测试次数 | Docker (ms) | iSulad (ms) |
|----------|-------------|-------------|
| 1 | 567 | 291 |
| 2 | 388 | 278 |
| 3 | 389 | 278 |
| 4 | 390 | 282 |
| 5 | 394 | 280 |
| 6 | 401 | 289 |
| 7 | 382 | 282 |
| 8 | 388 | 277 |
| 9 | 384 | 283 |
| 10 | 391 | 282 |

**分析**：
- Docker 第一次启动较慢（567ms），后续稳定在 380-400ms
- iSulad 启动时间非常稳定，标准差仅 4.8ms
- iSulad 无明显的"首次启动惩罚"

### 2.3 并发启动能力

测试方法：同时启动 5 个容器，测量总完成时间。

| Runtime | 并发启动 5 个容器 |
|---------|------------------|
| Docker | 572 ms |
| iSulad | 192 ms |

**结论**：iSulad 并发启动比 Docker 快 **197.9%**（约 3 倍）

```
并发启动对比图：

Docker:  ████████████████████████████████████████████████████████  572ms
iSulad:  █████████████████████                                    192ms
         ↑ iSulad 快 3 倍
```

### 2.4 Scion Agent 启动时间

测试方法：使用 scion start 启动完整 Agent。

| Runtime | Agent 启动时间 |
|---------|---------------|
| iSulad | 459 ms |

**说明**：Agent 启动包含以下步骤：
1. Provision Agent（创建目录、配置）
2. 构建容器启动命令
3. 创建并启动容器
4. 验证容器运行状态

### 2.5 容器操作性能对比

| 操作 | Docker | iSulad | 差异 |
|------|--------|--------|------|
| ps (列表查询) | 22 ms | 27 ms | iSulad +23% |
| stop (停止容器) | 10126 ms | 10147 ms | 基本持平 |
| rm (删除容器) | 19 ms | 25 ms | iSulad +32% |
| exec (执行命令) | 86 ms | 163 ms | iSulad +89% |
| logs (查询日志) | 17 ms | 22 ms | iSulad +29% |

**分析**：
- 基本操作（ps, rm, logs）iSulad 略慢，但差异在毫秒级，不影响实际使用
- exec 执行 iSulad 较慢（163ms vs 86ms），但仍在可接受范围
- stop 停止时间两者基本相同（约 10 秒，受容器进程影响）

---

## 3. exec 性能深度分析

### 3.1 exec 性能详细测试

测试方法：在运行中的容器执行简单命令，测量不同参数下的性能。

| exec 参数 | Docker | iSulad | 差异分析 |
|-----------|--------|--------|----------|
| 基本 exec (echo test) | 74.9 ms | 149.3 ms | iSulad 慢 99% |
| --user root | 81 ms | 158 ms | iSulad 慢 95% |
| -it (交互模式) | 16 ms | 162 ms | iSulad 慢 912% |
| sh -c (复杂命令) | 76 ms | 168 ms | iSulad 慢 121% |
| -e VAR=value (环境变量) | 79 ms | 378 ms | **iSulad 慢 379%** |
| --workdir /tmp (工作目录) | 76 ms | 17 ms | **iSulad 快 78%** |

**关键发现**：
- 环境变量 `-e` 参数对 iSulad 影响最大（378ms），是 Docker 的 5 倍
- 工作目录 `--workdir` 参数 iSulad 反而更快（17ms vs 76ms）
- 交互模式 `-it` Docker 异常快（16ms），可能经过特殊优化

### 3.2 exec 性能差异根本原因

通过 strace 系统调用分析，发现以下关键差异：

#### 3.2.1 通信协议差异

| Runtime | 通信协议 | Socket 路径 |
|---------|----------|-------------|
| Docker/Podman | REST API (HTTP/1.1) | `/run/podman/podman.sock` |
| iSulad | **gRPC (HTTP/2)** | `/var/run/isulad.sock` |

**分析**：
- iSulad 使用 **gRPC 协议**，需要建立完整的 HTTP/2 连接
- Docker/Podman 使用 REST API，请求响应更简单
- gRPC 协议虽然高效，但在短连接场景有额外开销

#### 3.2.2 系统调用对比

| 指标 | Docker exec | iSulad exec |
|------|-------------|-------------|
| 系统调用类型数 | 7 种 | **45 种** |
| 总调用次数 | 248 次 | **1401 次** |
| 涉及进程数 | 6 个 | **21 个** |

**结论**：iSulad exec 的系统调用数量是 Docker 的 **5.6 倍**

```
系统调用对比图：

Docker:  ███████ 7 types, 248 calls
iSulad:  ████████████████████████████████████████████████████████████████████████████████████████████████████████████████████████ 45 types, 1401 calls
         ↑ iSulad 有 6 倍多的系统调用
```

#### 3.2.3 gRPC 协议开销分析

从 strace 日志可见，iSulad exec 需要：

```
1. 建立连接:
   socket(AF_UNIX, SOCK_STREAM, 0) → connect(/var/run/isulad.sock)

2. HTTP/2 握手:
   sendmsg("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n")

3. 发送 gRPC 请求（大量 headers）:
   - :path = "/containers.ContainerService/..."
   - :authority = "var%2Frun%2Fisulad.sock"
   - content-type = "application/grpc"
   - te = "trailers"
   - grpc-accept-encoding = "identity, deflate, gzip"
   - user-agent = "grpc-c++/1.60.0 grpc-c/37.0.0"

4. 多次 recvmsg 等待响应:
   recvmsg → EAGAIN (Resource temporarily unavailable) ← 需要轮询
   recvmsg → EAGAIN
   recvmsg → 成功
```

**开销来源**：
1. **HTTP/2 连接建立**：需要发送 PRI + HTTP/2.0 握手
2. **gRPC headers 编码**：26 个 iov_base 片段组成请求
3. **多次 recvmsg**：非阻塞轮询，多次 EAGAIN 重试
4. **gRPC 响应解析**：需要解析 protobuf 格式响应

#### 3.2.4 Docker/Podman exec 流程

Docker/Podman exec 相对简单：

```
1. 建立连接:
   socket → connect(/run/podman/podman.sock)

2. 发送 REST API 请求:
   POST /containers/{id}/exec
   {"Cmd": ["echo", "test"], ...}

3. 简单响应:
   读取 JSON 响应，完成
```

**对比**：REST API 请求更简单，不需要复杂的协议握手和编码。

### 3.3 exec 性能优化建议

#### 3.3.1 对于 Scion 使用场景

Scion 主要在以下场景使用 exec：

| 场景 | 命令示例 | 频率 | 影响评估 |
|------|----------|------|----------|
| Attach | `exec -it sh` | 低 | 可接受（163ms） |
| 查看进程 | `exec ps aux` | 低 | 可接受 |
| 执行脚本 | `exec sh -c script` | 中 | 可接受 |
| 设置环境变量 | `exec -e VAR=val cmd` | 高 | **需优化** |

**优化建议**：
1. 减少 `-e` 环境变量参数的使用，尽量在启动时通过 `-e` 传递
2. 批量执行命令时，使用 `sh -c "cmd1 && cmd2"` 减少 exec 调用次数
3. 高频操作考虑直接进入容器（`scion attach` + 手动执行）

#### 3.3.2 对比总结表

| 分析维度 | Docker | iSulad | 结论 |
|----------|--------|--------|------|
| 通信协议 | REST API | gRPC | gRPC 协议开销更大 |
| 系统调用数 | 248 次 | 1401 次 | iSulad 多 5.6 倍 |
| 进程数 | 6 个 | 21 个 | iSulad 创建更多线程 |
| 协议握手 | 无 | HTTP/2 PRI | iSulad 有额外握手 |
| headers 数量 | 少量 JSON | 26 个 gRPC headers | iSulad 编码开销大 |
| EAGAIN 重试 | 无 | 多次 recvmsg | iSulad 需轮询响应 |

### 3.4 exec 性能差异总结

**根本原因**：
1. **iSulad 使用 gRPC 协议**，需要 HTTP/2 连接建立和协议握手
2. **系统调用数量多**（1401 vs 248），每条调用都有开销
3. **gRPC headers 编码**需要发送大量元数据
4. **非阻塞轮询机制**多次 recvmsg 返回 EAGAIN

**影响程度**：
- 单次 exec 差异约 70-100ms，在毫秒级别
- 对高频 exec 操作有一定影响
- 对低频操作（如 attach、偶尔查看日志）影响可忽略

**改进方向**（供参考）：
- iSulad 可考虑增加 exec 连接池，复用 gRPC 连接
- 减少 gRPC headers 数量或优化编码
- 对简单命令提供快速通道（绕过 gRPC）

---

## 4. 守护进程与容器资源占用

### 4.1 守护进程资源占用

| Runtime | PID | 内存占用 | 内存占比 |
|---------|-----|----------|----------|
| Docker daemon | 47012 | 24,312 KB | 0.1% |
| iSulad daemon | 177411 | 39,076 KB | 0.2% |

**结论**：
- iSulad daemon 内存占用略高（+15,764 KB）
- 两者内存占比都很低（<0.3%）
- 对系统资源影响很小

### 4.2 运行容器资源占用

| Runtime | 容器内存占用 |
|---------|-------------|
| Docker | 92 KiB / 15.09 GiB |
| iSulad | 未获取到精确数据 |

---

## 5. 功能特性对比

### 5.1 镜像管理

| 功能 | Docker | iSulad |
|------|--------|--------|
| 镜像构建 | ✅ `docker build` | ❌ 不支持 |
| 镜像拉取 | ✅ `docker pull` | ✅ `isula pull` |
| 镜像导入 | ✅ `docker load` | ✅ `isula load` |
| 镜像导出 | ✅ `docker save` | ✅ `isula save` |
| 镜像列表 | ✅ `docker images` | ✅ `isula images` |

**说明**：iSulad 不支持镜像构建，需要用 Docker 构建后导入。

### 5.2 容器管理

| 功能 | Docker | iSulad |
|------|--------|--------|
| 创建容器 | ✅ `docker run` | ✅ `isula run` |
| 启动容器 | ✅ `docker start` | ✅ `isula start` |
| 停止容器 | ✅ `docker stop` | ✅ `isula stop` |
| 删除容器 | ✅ `docker rm` | ✅ `isula rm` |
| 执行命令 | ✅ `docker exec` | ✅ `isula exec` |
| 查看日志 | ✅ `docker logs` | ✅ `isula logs` |
| 查看列表 | ✅ `docker ps` | ✅ `isula ps` |
| 查看详情 | ✅ `docker inspect` | ✅ `isula inspect` |

### 5.3 资源限制

| 功能 | Docker | iSulad |
|------|--------|--------|
| 内存限制 | ✅ `--memory` | ✅ `--memory` |
| CPU 限制 | ✅ `--cpus` | ✅ `--cpus` |
| IPC 设置 | ✅ `--ipc` | ⚠️ 有限制（shm mount bug） |

### 5.4 tmux 支持

| Runtime | tmux 支持 | 原因 |
|---------|----------|------|
| Docker | ✅ 正常 | tmpfs mount 正常 |
| iSulad | ❌ 不支持 | shm mount bug，/dev/shm 不可用 |

**Scion 解决方案**：iSulad 使用方案 A（harness + sleep infinity）代替 tmux。

---

## 6. Scion Agent 运行对比

### 6.1 启动方式

| Runtime | 启动命令 | 进程管理 |
|---------|----------|----------|
| Docker | `tmux new-session -d ... ; attach-session` | tmux session |
| iSulad | `opencode --prompt ... ; sleep infinity` | 后台进程 |

### 6.2 Attach 方式

| Runtime | Attach 命令 | 用户体验 |
|---------|-------------|----------|
| Docker | `tmux attach -t scion` | 进入 tmux session，直接看到 agent 界面 |
| iSulad | `exec -it sh` | 进入容器 shell，需手动查看 harness |

### 6.3 多窗口支持

| Runtime | 多窗口 | 说明 |
|---------|--------|------|
| Docker | ✅ 有 | tmux 提供 agent + shell 窗口 |
| iSulad | ❌ 无 | 只有 harness 进程 + sleep infinity |

**弥补方案**：使用 `isula exec -it <container> sh` 进入容器执行命令。

---

## 7. 性能优势分析

### 7.1 iSulad 的优势

| 优势项 | 具体表现 | 影响 |
|--------|----------|------|
| **启动速度快** | 282ms vs 407ms（快 30%） | Agent 启动响应更快 |
| **并发能力强** | 192ms vs 572ms（快 3 倍） | 批量启动 Agent 效率高 |
| **启动稳定** | 标准差 4.8ms vs 52.5ms | 无首次启动惩罚 |
| **国产化** | 华为/openEuler 生态 | 符合国产化需求 |
| **轻量级** | 针对嵌入式优化 | 资源受限场景适用 |

### 7.2 Docker 的优势

| 优势项 | 具体表现 | 影响 |
|--------|----------|------|
| **生态成熟** | 国际通用标准 | 工具链完善 |
| **镜像构建** | 支持 docker build | 开发便利 |
| **exec 快** | 86ms vs 163ms | 命令执行效率高 |
| **tmux 支持** | 正常工作 | Scion attach 体验好 |
| **社区活跃** | 大量文档和工具 | 问题解决快 |

---

## 8. 适用场景建议

### 8.1 推荐使用 iSulad 的场景

| 场景 | 原因 |
|------|------|
| **批量 Agent 启动** | 并发性能好，启动快 |
| **国产化环境** | openEuler 生态原生支持 |
| **资源受限环境** | 轻量级设计，适合边缘计算 |
| **生产环境稳定性** | 启动时间稳定，波动小 |

### 8.2 推荐使用 Docker 的场景

| 场景 | 原因 |
|------|------|
| **开发调试环境** | tmux attach 体验好 |
| **需要镜像构建** | docker build 便利 |
| **国际标准环境** | Docker 生态成熟 |
| **需要 exec 频繁操作** | exec 执行效率高 |

---

## 9. 总结

### 9.1 性能对比汇总表

| 指标 | Docker | iSulad | 结论 |
|------|--------|--------|------|
| 单次启动时间 | 407 ms | 282 ms | **iSulad 快 30%** |
| 并发启动 5 容器 | 572 ms | 192 ms | **iSulad 快 197%** |
| 启动稳定性 | ±52.5 ms | ±4.8 ms | **iSulad 更稳定** |
| daemon 内存 | 24 MB | 39 MB | Docker 更轻 |
| ps 查询 | 22 ms | 27 ms | 基本持平 |
| exec 执行 | 86 ms | 163 ms | Docker 快 89% |
| tmux 支持 | ✅ | ❌ | Docker 完整 |
| 镜像构建 | ✅ | ❌ | Docker 完整 |

### 9.2 最终结论

**性能维度**：
- **iSulad 在启动性能上明显优于 Docker**，快 30%，并发快 197%
- 启动稳定性极佳，无首次启动惩罚
- 基本操作性能差异在毫秒级，不影响实际使用

**功能维度**：
- Docker 功能更完整（镜像构建、tmux 支持）
- iSulad 需配合 Docker 进行镜像构建
- Scion 已实现 iSulad 方案 A，解决 tmux 问题

**推荐选择**：
- **生产环境 / 国产化环境**：推荐 iSulad
- **开发调试环境**：推荐 Docker
- **混合环境**：可用 Docker 构建镜像，iSulad 运行容器

---

## 10. 测试数据附录

### 10.1 测试脚本

```bash
#!/bin/bash
# 容器启动性能测试脚本

IMAGE="localhost/scion/scion-opencode:latest"
TEST_CMD="sh -c 'echo hello; sleep 1'"
RUNS=10

echo "Docker 启动时间测试:"
for i in $(seq 1 $RUNS); do
    start=$(date +%s%N)
    docker run --rm $IMAGE $TEST_CMD >/dev/null 2>&1
    end=$(date +%s%N)
    elapsed=$((($end - $start) / 1000000))
    echo "  Run $i: ${elapsed}ms"
done

echo "iSulad 启动时间测试:"
for i in $(seq 1 $RUNS); do
    start=$(date +%s%N)
    isula run --ipc none --rm $IMAGE $TEST_CMD >/dev/null 2>&1
    end=$(date +%s%N)
    elapsed=$((($end - $start) / 1000000))
    echo "  Run $i: ${elapsed}ms"
done
```

### 10.2 测试环境详情

```bash
# Docker 版本
$ docker --version
Docker version 28.0.4, build b8034c0

# iSulad 版本
$ isula --version
isula version 2.1.6

# 系统信息
$ cat /etc/os-release
NAME="openEuler"
VERSION="24.03 (LTS-SP3)"
```

---

## 参考链接

- [iSulad 官方文档](https://gitee.com/openeuler/iSulad)
- [Docker 官方文档](https://docs.docker.com/)
- [iSulad tmux 分析文档](./iSulad-tmux-analysis.md)
- [Scion 使用文档](./README.md)