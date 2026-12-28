# 配置与UAPI

> 状态：待复核生成稿
> 生成日期 / 核实日期：2026-12-28
> 基准提交：`adrian@477986a16f7ea86dd083b76e5d9dabe99dd3000c`
> 工作区：clean
> 源码范围：`src/configuration/`
> 生成方式：源码静态分析

## 快速摘要

### 一句话定位

配置层把 UAPI 文本协议转成对 `WireGuard` 的操作：`LineParser` 逐行解析 `set=1`，`get=1` 由 `serialize` 生成状态快照，`WireGuardConfig` 负责绑定 UDP 与启动 listener。

### 架构总览（模块与依赖）

`Configuration` trait、`WireGuardConfig` 包装器、`LineParser`、`serialize`、错误映射。

### 核心调用序列（逐步逻辑）

1. UAPI 连接进入 `configuration::uapi::handle`。
2. `set=1` 走 `LineParser::parse_line`，逐行更新设备状态。
3. `get=1` 走 `serialize` 生成状态快照。
4. 错误按类型映射为 errno 返回给客户端。

### 易错点与边界条件

`set_listen_port` 在未绑定时只保存端口；只有 `up` 才真正 `bind`。peer 字段在下一个 `public_key` 或结束空行时才 flush；若在 flush 前读取，则看不到未提交的 peer。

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
- **Why listen_port 只保存不 bind**：接口没 up 时不应有端口监听；把绑定推迟到 up 保证"配置完成"与"接口可用"两个状态分离。
- **Why peer 延迟提交**：一个 peer 的多个字段分散在多行，逐行更新会留下半个 peer；解析器在下一个 `public_key` 或空行时才整体提交。

## 1. 配置接口

| 能力 | 源码 | 说明 |
|---|---|---|
| 抬起接口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `up` `+0` | 绑定 UDP 并启动 reader |
| 放下接口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `down` `+0` | 关闭 UDP |
| 设置端口 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `set_listen_port` `+0` | 已绑定则重启 listener |
| 添加 peer | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `add_peer` `+0` | 加入 WireGuard |
| 添加 allowed IP | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `add_allowed_ip` `+0` | 插入路由表 |
| 状态快照 | `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `get_peers` `+0` | 返回 peer 状态 |

## 2. UAPI 文本协议

| 动作 | 源码 | 说明 |
|---|---|---|
| 主循环 | `src/configuration/uapi/mod.rs` · `fn handle` `+0` | 读行、按 `get=1`/`set=1` 分派 |
| 解析 set 行 | `src/configuration/uapi/set.rs` · `impl LineParser` · `parse_line` `+0` | 接口与 peer 字段 |
| 序列化 get | `src/configuration/uapi/get.rs` · `fn serialize` `+0` | 输出接口与 peer 状态 |

## 3. 错误映射

| 错误 | errno | 说明 |
|---|---|---|
| FailedToBind | EPERM | 绑定 UDP 失败 |
| 格式/操作错误 | EINVAL | 非法配置 |
| LineTooLong / InvalidKey / UnsupportedProtocolVersion | EPROTO | 协议错误 |
| IOError | EIO | IO 失败 |

## 4. 解析流程

```mermaid
flowchart LR
    A[UAPI 文本行] --> B[handle 读行]
    B --> C{get 还是 set?}
    C -- set --> D[LineParser.parse_line]
    D --> E[peer 切换或空行 flush]
    C -- get --> F[serialize 输出]
    E --> G[Configuration 方法]
```

## 5. 易错点

| 易错点 | 说明 | 何时不成立或例外 |
|---|---|---|
| 以为 `set_listen_port` 立即监听 | 未绑定时只保存 | 若已绑定则立即重启 listener |
| 以为 peer 字段立即生效 | 下一个 `public_key` 或空行才 flush | 若单个 peer 且以空行结束则生效 |
| 以为错误码都是 EINVAL | 不同错误映射不同 errno | 只有格式/操作错误映射到 EINVAL；否则映射到其他 errno |

## 6. 阅读顺序

1. 先看 03 的一次真实操作。
2. 再看 `config.rs` 与 `uapi/set.rs`。
3. 最后看 `get.rs` 与 `error.rs`。

## 7. 重新实现检查清单

- [ ] 定义 `Configuration` trait。
- [ ] 用 `LineParser` 解析 `set=1`。
- [ ] 用 `serialize` 生成 `get=1` 响应。
- [ ] 映射错误到 errno。
- [ ] 在 `up` 时绑定 UDP 并启动 reader。

## 调用关系表

| 调用方与符号 | 关系 | 被调用方与符号 | 触发与输入 | 返回与后续处理 | 错误、状态与副作用 |
|---|---|---|---|---|---|
| `src/configuration/uapi/mod.rs` · `fn handle` `+0` | 同步调用 | `src/configuration/uapi/set.rs` · `impl LineParser` · `parse_line` `+0` | 客户端写 `set=1` | 更新设备状态 | 解析失败映射 errno |
| `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `add_peer` `+0` | 同步调用 | peer 与 allowed IP 写入 | 解析出 peer 字段 | 进入设备对端表 | 对端表满时拒绝 |
| `src/configuration/config.rs` · `impl Configuration for WireGuardConfig` · `up` `+0` | 同步调用 | `src/configuration/config.rs` · `impl WireGuardConfig` · `start_listener` `+0` | TUN Up 事件 | 绑定 UDP 并启动 reader | 绑定失败记录日志 |
