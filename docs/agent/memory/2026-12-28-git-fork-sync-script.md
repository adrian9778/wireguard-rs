# git fork 同步脚本

## 结论

- 仓库：`/Users/vincent/workspace/13_RUST/wireguard-rs`
- fork：`origin` -> `git@github.adrian9778:adrian9778/wireguard-rs.git`（SSH host 别名 `github.adrian9778` 已在 `~/.ssh/config` 配置，`git ls-remote --heads` 验证可达）
- 上游：`upstream` -> `git@github.com:WireGuard/wireguard-rs.git`（已用 `git ls-remote --heads` 验证可达）
- 主分支：`master`；工作分支默认：`adrian`
- 产物：`scripts/sync.sh`（可执行）
- 默认同步模式：`merge`；可切换 `SYNC_MODE=rebase`
- 支持 `--dry-run`；不会真实执行同步/推送

## 依据

- 生成前核对 `git remote -v`、`git branch -a -vv`、`git status --porcelain=v1 -b`。
- 上游默认分支通过 GitHub API 核对：fork parent 为 `WireGuard/wireguard-rs`，默认分支为 `master`。
- 脚本通过 `bash -n` 语法检查。
- 临时 bare 仓夹具验证通过：
  - `--dry-run` 零副作用（HEAD / refs / remotes / stash / status 前后一致）
  - merge 模式：`master == upstream/master`，工作分支保留独有提交，WIP 和未跟踪文件恢复，用户原有 stash 保留
  - rebase 模式：工作分支线性、独有提交保留、使用 `--force-with-lease`
  - 幂等重跑：工作分支 tree 一致
  - main 推送被 pre-receive hook 拒绝时：脚本恢复后停在 `adrian`，WIP 恢复，不创建 backup 分支
  - 非法 `SYNC_MODE`、空 `UPSTREAM_URL` 均按预期报错退出
- 真实仓库 `./scripts/sync.sh --dry-run` 验证：HEAD / refs / remotes / stash / status 前后一致。

## 影响与遗留

- 当前仓库只有 `master`，没有 `adrian`；脚本首次真实运行会创建/拉取 `adrian` 分支并推送。
- 当前 `.gitignore` 未包含 `.codegraph/` 和 `.progress/`；脚本在 `adrian` 成功收尾时会自动追加（未提交），当前 `master` 上只告警、不修改。
- 未执行真实同步、未 push、未提交脚本；脚本当前处于未跟踪状态。
