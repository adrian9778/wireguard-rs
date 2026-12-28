# 2026-12-28 wireguard-rs 源码文档库

- 结论：四层文档库已生成于 `docs/sourceReader/`（13 篇正文 + README），基准 `adrian@509edcc2c6da33a43e2c84fe92a7bb71f3d3600e`。
- 依据：全库锚点校验 186/186 有效；结构校验无错误；Mermaid 14/14；门禁 G1/G3/G4 均为 0（G2 提示 3 条不阻断）；`cargo test` 与真实 Linux TUN/UDP/UAPI 未运行。
- 终检补做（2026-12-28 16:46）：按技能「交付前终检清单」第 6 条给 01~12 篇「快速摘要」补齐标准三件套标题「架构总览（模块与依赖）」「核心调用序列（逐步逻辑）」「易错点与边界条件」，原有段落内容保留为对应小节；补完后重跑锚点 186/186、结构无错误、Mermaid 14/14、门禁硬门禁 0。
- 非显然结论：`docs/sourceReader/` 未被 git 跟踪；`.progress/` 目录已不存在（此前断点已清理，工具在 `~/.dsh/skills/source-doc/assets/`）；`verify_docs.py` 有 1 条「加粗可疑」提示来自 00 篇第 169 行的命令示例，属误报；`pub(super)` 方法不可被锚点解析，文档改用 `PeerInner.send_raw`/`send_staged` 等可解析符号。
- 补齐 6 项缺口（2026-12-28 18:30，用户「补齐，同时还需要根据最新代码确认是否有新的内容新增」）：① 13 篇正文 + README 各新增 `## 0. 结论速览` 段（能力结论表 + Why 设计意图讲解）；② 04 篇 S1~S8、X1~X10 改为规格四件套列（触发条件/执行动作/输出结果/异常与失败表现），C1~C6 改为规格编号（C1 状态机、C2 配置总表、C3 日志可观测、C4 调用实例、C5 多副本不适用、C6 部署资产决定项），并补 C2 配置总表、C3 日志表、第 8 节调用实例（3 例，均标「按代码推断，未实测」）、第 9 节部署资产决定项；③ 05~10 六篇末尾各加一张标准六列「调用关系表」；④ 01 篇校验命令改用 `<技能目录>` / `<文档库目录>` 占位符路径；⑤ 全部 14 篇基准提交更新为 `adrian@477986a16f7ea86dd083b76e5d9dabe99dd3000c`。
- 源码基准核对：`509edcc..HEAD` 只有文档提交 `477986a`，`git diff -- src Cargo.toml netns.sh scripts` 无输出、未跟踪文件 0 → 无新增源码内容；信号处理检索 `SIGTERM|SIGINT|signal|sigaction|ctrlc` 在 `src/` 无命中（无优雅停机）；`route/receive` 回调锚点改为 `Callbacks::recv` 实现；`wait` 锚点归属 `impl WaitCounter`。
- 补齐后验证（2026-12-28 18:29）：锚点 210/210 有效；结构校验无错误（1 条加粗误报）；Mermaid 14/14 通过；门禁 G1/G3/G4 均为 0（G2 提示 3 条，不阻断）。
- 遗留：未运行 `cargo test` 与真实 Linux TUN/UDP/UAPI；04 篇 C4 调用实例为静态推断，需 Linux 环境实测后改为实测结果；本次改动尚未提交，等待用户指令。

## 04 篇推断核实与 cargo test（2026-12-28 19:45）

- 用户要求：commit & push 后运行 cargo test，并确认 04 篇推断内容。
- 已提交并推送：commit `4c46c74`，`477986a..4c46c74 adrian -> adrian`。
- 04 篇核实结论：
  - 「删除 socket 触发 UAPI accept 失败并退出」**不成立**。实测（Unix domain socket）：unlink 后 accept 仍阻塞、connect 报 `No such file or directory`。监听 fd 仍在 accept 阻塞，进程不退出。已修正 04 篇 X1/X3/S7、README、流程图、状态图与调用实例。
  - 新增核实：参数解析最后一个非开关参数为设备名（04 篇 S1 原写「第一个」，已改）；无信号处理、无文件锁、`TIMERS_TICK=100ms`、配置层日志均已源码核对。
- cargo test：macOS 本机（1.100.1/1.91.0/1.80.0/1.70.0）均编译失败——`rustc-serialize 0.3.24` E0310（Rust 1.80+）或 `ring 0.16.15` macOS aarch64 汇编失败。改用 Docker `rust:1.70` 容器执行，编译通过并运行 `cargo test`：**16 passed, 0 failed**（`test_pure_wireguard`、握手/Noise/cookie/ratelimit/anti_replay/queue 等）。
- 未执行：`netns.sh`、真实 Linux TUN/UDP/UAPI 交互。
- 文档同步：01 篇测试状态、11 篇缺口、12 篇易错点、README 验证段已改为 `cargo test` 通过、真实环境待验证。
