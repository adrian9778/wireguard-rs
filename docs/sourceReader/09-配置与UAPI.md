# 配置与 UAPI

> 状态：待复核刷新稿
> 生成日期 / 核实日期：2026-12-29
> 基准提交：`adrian@39b7ac02dcd70a4d7ce63928914f8300009b2070`
> 工作区：clean
> 源码范围：`src/configuration/`、`src/configuration/uapi/`
> 所属层：第三层 · 逐环节拆解
> 生成方式：源码、测试、配置静态分析（运行验证未执行）

## 快速摘要

### 架构总览（模块与依赖）

配置层把 UAPI 文本协议转成对 `WireGuard` 的操作：`LineParser` 逐行解析 `set=1`，`serialize` 生成 `get=1` 状态快照，`WireGuardConfig` 负责绑定 UDP 与启动 listener。

### 核心调用序列（逐步逻辑）

1. UAPI 连接进入 `configuration::uapi::handle`。
2. `set=1` 走 `LineParser::parse_line`，逐行更新设备状态。
3. `get=1` 走 `serialize` 生成状态快照。
4. 错误按类型映射为 errno 返回给客户端。

### 易错点与边界条件

- **`set_listen_port` 在未绑定时只保存端口**：只有 `up` 才真正 `bind`；若已绑定则立即重启 listener。
- **peer 字段延迟提交**：字段在下一个 `public_key` 或结束空行时才 flush；若在 flush 前读取，则看不到未提交的 peer。
- **错误码不止 EINVAL**：`FailedToBind` 映射 `EPERM`，`LineTooLong` / `InvalidKey` / `UnsupportedProtocolVersion` 映射 `EPROTO`，`IOError` 映射 `EIO`。

## 0. 结论速览

### 0.1 配置层做什么

| 能力 | 机制 | 为什么这样设计 |
|---|---|---|
| 下发配置 | 解析 UAPI 文本 `set=1`，逐行更新 | 与 `wg` 工具协议一致，增量生效 |
| 读取状态 | `get=1` 序列化设备状态 | 工具无需理解内部结构即可读回 |
| 错误反馈 | 错误映射为 errno | 客户端可区分失败原因 |
| 端口绑定 | `up` 时才真正 bind | 接口未 up 不应监听端口 |

### 0.2 为什么这样设计

- **Why 文本协议**：UAPI 是公开协议，`wg` 工具与内核 WireGuard 都用它。文本行格式简单、可手工调试，也便于用管道做脚本化配置。
- **Why listen_port 只保存不 bind**：接口没 up 时不应有端口监听；把绑定推迟到 up 保证「配置完成」与「接口可用」两个状态分离。
- **Why peer 延迟提交**：一个 peer 的多个字段分散在多行，逐行更新会留下半个 peer；解析器在下一个 `public_key` 或空行时才整体提交。

## 1. 生产视角：运维与使用者看到什么

### 1.1 触发条件、前置条件与失败表现

- **触发**：`wg` 工具或脚本向 UAPI 写入 `set=1` / `get=1`。
- **前置条件**：接口已抬起或正在抬起；UDP 端口已绑定。
- **输入**：`key=value` 文本行，单行不超过 `MAX_LINE_LENGTH = 256`。
- **输出**：设备配置变更，或状态快照文本。
- **失败表现**：绑定失败映射 `EPERM`；格式错误映射 `EINVAL`；行过长或协议错误映射 `EPROTO`；IO 失败映射 `EIO`。

### 1.2 生产主流程图

```text
① 客户端连接 UAPI ──失败──▸ 连接错误
   │
   ▼
② 读首行 get=1 / set=1 ──未知──▸ InvalidOperation
   │
   ▼
③ set 逐行解析 ──格式错误──▸ errno=EINVAL
   │
   ▼
④ 下一个 public_key 或空行 flush peer
   │
   ▼
⑤ 写入 errno 并返回
```

### 1.3 输入、处理环节、输出与接收方

| 环节 | 输入 | 处理 | 输出与接收方 |
|---|---|---|---|
| handle | 连接流 | 读首行并分派 | set 或 get 分支 |
| LineParser | `key=value` 行 | 解析接口与 peer 字段 | 调用 `Configuration` 方法 |
| flush_peer | 完整 peer | 一次性写入设备 | 设备对端表 |
| serialize | 设备状态 | 序列化为文本 | 写回连接流 |
| errno | 解析结果 | 映射为数字 | 写回连接流 |

### 1.4 主流程、业务分支与异常结果

- **set 分支**：逐行解析，遇空行结束并 flush 最后一个 peer。
- **get 分支**：直接序列化接口与全部 peer 状态。
- **异常分支**：首行既不是 `get=1` 也不是 `set=1` 时返回 `InvalidOperation`。

### 1.5 一次真实操作示例

| 步骤 | 输入 | 可见结果 |
|---|---|---|
| 下发 | `set=1` + `public_key=...` + `endpoint=...` + 空行 | peer 被 flush 进设备 |
| 读回 | `get=1` | 返回 `public_key` / `endpoint` / `rx_bytes` 等 |

## 2. 开发视角：当前代码怎样实现

### 2.1 实现地图

| 环节 | 入口与核心源码 | 测试 |
|---|---|---|
| 抬起接口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `up` | 无单元测试 |
| 放下接口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `down` | 无单元测试 |
| 设置端口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `set_listen_port` | 无单元测试 |
| 添加 peer | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `add_peer` | 无单元测试 |
| 添加 allowed IP | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `add_allowed_ip` | 无单元测试 |
| 状态快照 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `get_peers` | 无单元测试 |
| 启动 listener | `src/configuration/config.rs` · `fn start_listener` | 无单元测试 |
| UAPI 主循环 | `src/configuration/uapi/mod.rs` · `fn handle` | 无单元测试 |
| 解析 set 行 | `src/configuration/uapi/set.rs` · `impl LineParser` · `parse_line` | 无单元测试 |
| 新 peer 状态 | `src/configuration/uapi/set.rs` · `impl LineParser` · `new_peer` | 无单元测试 |
| 序列化 get | `src/configuration/uapi/get.rs` · `fn serialize` | 无单元测试 |
| 错误映射 | `src/configuration/error.rs` · `impl ConfigError` · `errno` | 无单元测试 |

### 2.2 真实调用链

```text
handle ──▶ get=1 ──▶ serialize ──▶ get_private_key / get_listen_port / get_peers
   └─▶ set=1 ──▶ LineParser::parse_line ──▶ Configuration 方法
                              └─▶ flush_peer ──▶ add_peer / add_allowed_ip / set_endpoint
   └─▶ 结果 ──▶ ConfigError::errno ──▶ errno=N
```

### 2.3 步骤 ↔ 源码锚点

| 步骤 | 位置 | 在代码里是什么 |
|---|---|---|
| 抬起接口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `up` `+0` | 调用 `wireguard.up(mtu)` 并启动 listener |
| 放下接口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `down` `+0` | 调用 `wireguard.down()` 并释放 bind |
| 设置端口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `set_listen_port` `+0` | 已绑定则重启 listener |
| 添加 peer | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `add_peer` `+0` | 委托给 `wireguard.add_peer` |
| 添加 allowed IP | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `add_allowed_ip` `+0` | 查找 peer 后插入 |
| 状态快照 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `get_peers` `+0` | 遍历 peer 生成 `PeerState` |
| 启动 listener | `src/configuration/config.rs` · `fn start_listener` `+0` | 绑定 UDP 并挂载 reader |
| UAPI 主循环 | `src/configuration/uapi/mod.rs` · `fn handle` `+0` | 读首行并分派 |
| 解析 set 行 | `src/configuration/uapi/set.rs` · `impl LineParser` · `parse_line` `+0` | 接口与 peer 字段解析 |
| 新 peer 状态 | `src/configuration/uapi/set.rs` · `impl LineParser` · `new_peer` `+0` | 校验 32 字节公钥并建状态 |
| 序列化 get | `src/configuration/uapi/get.rs` · `fn serialize` `+0` | 输出接口与 peer 状态 |
| 错误映射 | `src/configuration/error.rs` · `impl ConfigError` · `errno` `+0` | 按错误类型返回 errno |

### 2.4 字段、转换、状态与持久化

| 字段或状态 | 来源 | 变化与去向 |
|---|---|---|
| `private_key` | `set_private_key` | 写入 `WireGuard` 的设备私钥 |
| `listen_port` | `set_listen_port` | 未绑定时只保存；已绑定时重启 listener |
| `fwmark` | `set_fwmark` | 写入 UDP owner |
| `preshared_key` | `set_preshared_key` | 写入 peer 的 PSK |
| `endpoint` | `set_endpoint` | 写入 peer 的端点 |
| `persistent_keepalive_interval` | `set_persistent_keepalive_interval` | 设置 keepalive 定时器 |
| `allowed_ip` | `add_allowed_ip` | 插入路由表 |

### 2.5 核心机制、分支与失败处理

**主循环**：`handle` 读首行，`get=1` 走 `serialize`，`set=1` 循环读行并调用 `LineParser::parse_line`，空行后再次 flush，最后写 `errno`。

**peer 延迟提交**：字段暂存在 `ParsedPeer`，`flush_peer` 在下一个 `public_key` 或空行时一次性提交。

**错误映射**：`FailedToBind` 映射 `EPERM`；格式类错误映射 `EINVAL`；`LineTooLong`、`InvalidKey`、`UnsupportedProtocolVersion` 映射 `EPROTO`；`IOError` 映射 `EIO`。

### 2.6 验证方式与可观察结果

- `get=1` 后输出字段是否与预期一致。
- 错误场景返回对应 errno。
- `set_listen_port` 在未 up 时不绑定端口。

## 3. 证据、缺口与源码索引

### 3.1 代码回核与实测记录

本篇所有结论来自对当前工作区源码的静态阅读，未执行运行验证。可回核的关键点：

- `MAX_LINE_LENGTH = 256`（`src/configuration/uapi/mod.rs`）。
- `flush_peer` 只在 `public_key` 切换或空行时提交。
- `set_listen_port` 仅在已绑定时重启 listener。

### 3.2 已知缺口与未验证项

- UAPI 的端到端测试未在本仓库覆盖 `[源码未确认]`。

### 3.3 阅读源码建议顺序

1. `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `up`、`set_listen_port`：先看配置接口。
2. `src/configuration/uapi/mod.rs` · `fn handle`：看主循环。
3. `src/configuration/uapi/set.rs` · `impl LineParser` · `parse_line`：看解析。
4. `src/configuration/uapi/get.rs` · `fn serialize`：看序列化。
5. `src/configuration/error.rs` · `impl ConfigError` · `errno`：看错误映射。

### 3.4 重新实现检查清单

- [ ] 定义 `Configuration` trait。
- [ ] 用 `LineParser` 解析 `set=1`。
- [ ] 用 `serialize` 生成 `get=1` 响应。
- [ ] 映射错误到 errno。
- [ ] 在 `up` 时绑定 UDP 并启动 reader。

## 调用关系表

| 调用方与符号 | 关系 | 被调用方与符号 | 触发与输入 | 返回与后续处理 | 错误、状态与副作用 |
|---|---|---|---|---|---|
| `src/configuration/uapi/mod.rs` · `fn handle` `+0` | 同步调用 | `src/configuration/uapi/set.rs` · `impl LineParser` · `parse_line` `+0` | 客户端写 `set=1` | 更新设备状态 | 解析失败映射 errno |
| `src/configuration/uapi/mod.rs` · `fn handle` `+0` | 同步调用 | `src/configuration/uapi/get.rs` · `fn serialize` `+0` | 客户端写 `get=1` | 输出状态快照 | 写失败映射 `EIO` |
| `src/configuration/uapi/set.rs` · `impl LineParser` · `parse_line` `+0` | 内部函数 | `src/configuration/uapi/set.rs` · `flush_peer` | 下一个 `public_key` 或空行 | 提交 peer | 协议版本不支持返回错误 |
| `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `up` `+0` | 同步调用 | `src/configuration/config.rs` · `fn start_listener` `+0` | TUN Up 事件 | 绑定 UDP 并启动 reader | 绑定失败返回 `FailedToBind` |
| `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `set_listen_port` `+0` | 同步调用 | `src/configuration/config.rs` · `fn start_listener` `+0` | 已绑定时改端口 | 重启 listener | 未绑定只保存端口 |
