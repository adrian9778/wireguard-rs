# 配置与UAPI

> 状态：待复核生成稿
> 生成日期 / 核实日期：2026-12-28
> 基准提交：`adrian@509edcc2c6da33a43e2c84fe92a7bb71f3d3600e`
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
