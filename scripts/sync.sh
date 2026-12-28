#!/usr/bin/env bash
set -euo pipefail

# 用法:
#   ./scripts/sync.sh --dry-run
#   ./scripts/sync.sh
#   SYNC_MODE=rebase ./scripts/sync.sh
#   UPSTREAM_URL=... ./scripts/sync.sh
#
# SYNC_MODE:
#   merge  (默认) git merge main  -> 原提交 SHA 不变、不重写历史、普通推送; 多一个 merge commit
#   rebase        git rebase main -> 历史线性; 但 SHA 重写、需 --force-with-lease
#   两种都不丢工作分支的独有提交.
#
# 安全边界:
#   upstream 只读, 从不 push; 所有写操作只落自己的 fork;
#   main 严格等于上游; upstream/main 只获取 main 且不带 tags, main 阶段只刷新并推送 origin/main;
#   工作分支的处理只在 adrian 上做, 后续 sync_work 仍可推送该分支.

UPSTREAM_REMOTE="${UPSTREAM_REMOTE:-upstream}"
UPSTREAM_URL="${UPSTREAM_URL:-git@github.com:WireGuard/wireguard-rs.git}"
MAIN_REMOTE="${MAIN_REMOTE:-origin}"
MAIN_BRANCH="${MAIN_BRANCH:-master}"
DOCS_BRANCH="${DOCS_BRANCH:-adrian}"
SYNC_MODE="${SYNC_MODE:-merge}"
CODEGRAPH_INDEX="${CODEGRAPH_INDEX:-auto}"
IGNORE_DIRS=(".codegraph" ".progress")

DRY_RUN=0
STASHED=0
STASH_SHA=""
BACKUP_BRANCH=""
DIRTY=0

log()  { printf '\033[1;34m[sync]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[sync]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[sync]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  printf '用法: %s [--dry-run]\n' "$0"
  printf '  SYNC_MODE=merge|rebase  CODEGRAPH_INDEX=auto|on|off  UPSTREAM_URL=...\n'
}

run() {
  if (( DRY_RUN )); then
    log "(dry-run) $*"
  else
    log "$*"
    "$@"
  fi
}

run_soft() {
  if (( DRY_RUN )); then
    log "(dry-run) $*"
  else
    log "$*"
    "$@" || warn "命令失败(忽略): $*"
  fi
}

parse_args() {
  if (( $# > 1 )); then
    die "参数过多: $*"
  fi
  case "${1:-}" in
    "")
      ;;
    --dry-run)
      DRY_RUN=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "未知参数: $1"
      ;;
  esac
}

cd_to_git_root() {
  local toplevel
  toplevel="$(git rev-parse --show-toplevel 2>/dev/null)" || die "不在 git 仓库里"
  cd "$toplevel"
}

validate_config() {
  case "$SYNC_MODE" in
    merge|rebase)
      ;;
    *)
      die "SYNC_MODE 必须是 merge 或 rebase, 当前: $SYNC_MODE"
      ;;
  esac
  case "$CODEGRAPH_INDEX" in
    auto|on|off)
      ;;
    *)
      die "CODEGRAPH_INDEX 必须是 auto/on/off, 当前: $CODEGRAPH_INDEX"
      ;;
  esac
}

stash_workdir() {
  if [[ -z "$(git status --porcelain)" ]]; then
    STASHED=0
    DIRTY=0
    return 0
  fi
  DIRTY=1
  if (( DRY_RUN )); then
    log "(dry-run) git stash push --include-untracked ..."
    STASHED=0
    return 0
  fi
  local out
  out="$(git stash push --include-untracked -m "sync.sh auto-stash $(date '+%Y-%m-%d %H:%M:%S')")" || die "stash 失败"
  log "$out"
  STASHED=1
  STASH_SHA="$(git rev-parse 'stash@{0}')"
}

restore_one_stash() {
  if (( ! STASHED )); then
    return 0
  fi
  if [[ -z "$STASH_SHA" ]]; then
    warn "未记录到本次 stash 的 SHA, 跳过自动还原, 请手动 git stash list 检查"
    return 0
  fi
  local match
  match="$(git stash list --format='%H %gd' | awk -v s="$STASH_SHA" '$1==s{print $2; exit}')"
  if [[ -z "$match" ]]; then
    warn "本次 stash 已不在栈中, 跳过还原"
    STASHED=0
    return 0
  fi
  if git stash apply --index "$match"; then
    git stash drop "$match" >/dev/null 2>&1 || true
    STASHED=0
  else
    warn "stash 还原有冲突, 本次改动仍完整保留在 $match, 请手动处理(不要 git stash clear)"
  fi
}

restore_stash() {
  restore_one_stash
}

cleanup_backup() {
  if [[ -n "$BACKUP_BRANCH" ]] && git show-ref --verify -q "refs/heads/$BACKUP_BRANCH"; then
    run git branch -D "$BACKUP_BRANCH"
    BACKUP_BRANCH=""
  fi
}

restore_on_failure() {
  local rc=$?
  trap - EXIT
  if (( DRY_RUN )); then
    exit "$rc"
  fi
  if (( rc == 0 )); then
    exit 0
  fi
  git rebase --abort >/dev/null 2>&1 || true
  git merge --abort >/dev/null 2>&1 || true
  if (( DIRTY && ! STASHED )); then
    warn "stash 未成功, 跳过破坏性恢复, 请手动检查工作区与 git stash list"
    exit "$rc"
  fi
  if git show-ref --verify -q "refs/heads/$DOCS_BRANCH"; then
    git checkout -f "$DOCS_BRANCH" >/dev/null 2>&1 || true
  fi
  if [[ -n "$BACKUP_BRANCH" ]] && git show-ref --verify -q "refs/heads/$BACKUP_BRANCH"; then
    git reset --hard "$BACKUP_BRANCH" >/dev/null 2>&1 || true
  elif (( STASHED )); then
    git reset --hard >/dev/null 2>&1 || true
  fi
  if (( STASHED )); then
    warn "中途失败(rc=$rc), 恢复现场与 stash 改动"
    restore_one_stash
  fi
  if [[ -n "$BACKUP_BRANCH" ]]; then
    warn "$DOCS_BRANCH 已恢复到同步前状态, $BACKUP_BRANCH 保留作回滚锚点, 确认后 git branch -D $BACKUP_BRANCH"
  fi
  exit "$rc"
}

remote_branch_exists() {
  local rc=0
  git ls-remote --exit-code --heads "$1" "$2" >/dev/null 2>&1 || rc=$?
  if (( rc == 0 )); then
    return 0
  fi
  if (( rc == 2 )); then
    return 1
  fi
  die "无法访问远端 $1 (git ls-remote rc=$rc)"
}

sync_main() {
  if ! git remote get-url "$UPSTREAM_REMOTE" >/dev/null 2>&1; then
    if [[ -z "$UPSTREAM_URL" ]]; then
      die "未配置 $UPSTREAM_REMOTE 且 UPSTREAM_URL 为空, 请在脚本顶部设置 UPSTREAM_URL"
    fi
    if (( DRY_RUN )); then
      log "(dry-run) git remote add $UPSTREAM_REMOTE $UPSTREAM_URL"
    else
      git remote add "$UPSTREAM_REMOTE" "$UPSTREAM_URL"
    fi
  fi
  run git fetch --no-tags "$UPSTREAM_REMOTE" \
    "+refs/heads/${MAIN_BRANCH}:refs/remotes/${UPSTREAM_REMOTE}/${MAIN_BRANCH}"
  run git fetch --no-tags "$MAIN_REMOTE" \
    "+refs/heads/${MAIN_BRANCH}:refs/remotes/${MAIN_REMOTE}/${MAIN_BRANCH}"
  if (( DRY_RUN )); then
    log "(dry-run) 跳过 main 与上游比对/硬重置(需要真实 fetch 后的新 ref)"
    run git push --force-with-lease --no-follow-tags "$MAIN_REMOTE" "$MAIN_BRANCH"
    return 0
  fi
  if ! git show-ref --verify -q "refs/heads/${MAIN_BRANCH}"; then
    run git checkout -b "$MAIN_BRANCH" "$UPSTREAM_REMOTE/$MAIN_BRANCH"
  fi
  local local_main upstream_main
  local_main="$(git rev-parse "$MAIN_BRANCH")"
  upstream_main="$(git rev-parse "$UPSTREAM_REMOTE/$MAIN_BRANCH")"
  if [[ "$local_main" == "$upstream_main" ]]; then
    log "已与上游一致"
  else
    local ahead
    ahead="$(git rev-list --count "${UPSTREAM_REMOTE}/${MAIN_BRANCH}..${MAIN_BRANCH}")"
    if (( ahead > 0 )); then
      warn "本地 $MAIN_BRANCH 有 $ahead 个 fork 独有提交, 将被 reset --hard 丢弃(reflog 可找回)"
    fi
    run git checkout "$MAIN_BRANCH"
    run git reset --hard "$UPSTREAM_REMOTE/$MAIN_BRANCH"
  fi
  run git push --force-with-lease --no-follow-tags "$MAIN_REMOTE" "$MAIN_BRANCH"
}

sync_work() {
  if ! git show-ref --verify -q "refs/heads/$DOCS_BRANCH"; then
    if (( DRY_RUN )); then
      log "(dry-run) 本地无 $DOCS_BRANCH, 将拉取/创建并按 $SYNC_MODE 对齐 $MAIN_BRANCH 后推送 $MAIN_REMOTE"
      return 0
    fi
    if remote_branch_exists "$MAIN_REMOTE" "$DOCS_BRANCH"; then
      run git fetch --no-tags "$MAIN_REMOTE" \
        "+refs/heads/${DOCS_BRANCH}:refs/remotes/${MAIN_REMOTE}/${DOCS_BRANCH}"
      run git checkout -b "$DOCS_BRANCH" "$MAIN_REMOTE/$DOCS_BRANCH"
    else
      run git checkout -b "$DOCS_BRANCH" "$MAIN_BRANCH"
      run git push -u "$MAIN_REMOTE" "$DOCS_BRANCH"
    fi
  else
    if (( DRY_RUN )); then
      log "(dry-run) git checkout $DOCS_BRANCH"
      log "(dry-run) 跳过工作分支 fetch/一致性校验(需要真实 fetch 后的 ref)"
      log "(dry-run) 后续将按 $SYNC_MODE 对齐 $MAIN_BRANCH 并推送 $DOCS_BRANCH"
      return 0
    fi
    run git checkout "$DOCS_BRANCH"
    if remote_branch_exists "$MAIN_REMOTE" "$DOCS_BRANCH"; then
      run git fetch --no-tags "$MAIN_REMOTE" \
        "+refs/heads/${DOCS_BRANCH}:refs/remotes/${MAIN_REMOTE}/${DOCS_BRANCH}"
      [[ "$(git rev-parse "$DOCS_BRANCH")" == "$(git rev-parse "$MAIN_REMOTE/$DOCS_BRANCH")" ]] \
        || die "本地 $DOCS_BRANCH 与 $MAIN_REMOTE/$DOCS_BRANCH 不一致, 先手动处理再同步"
    else
      run git push -u "$MAIN_REMOTE" "$DOCS_BRANCH"
    fi
  fi

  if [[ "$(git rev-parse "$MAIN_REMOTE/$DOCS_BRANCH")" == "$(git rev-parse "$MAIN_BRANCH")" ]]; then
    log "已一致"
    return 0
  fi

  local backup="${DOCS_BRANCH}-backup"
  run git branch -f "$backup" "$DOCS_BRANCH"
  BACKUP_BRANCH="$backup"
  local base unique
  base="$(git merge-base "$DOCS_BRANCH" "$MAIN_BRANCH")"
  unique="$(git rev-list --count "$base..$DOCS_BRANCH")"
  if [[ "$unique" -eq 0 ]]; then
    log "无独有提交, 快进到 $MAIN_BRANCH"
    run git reset --hard "$MAIN_BRANCH"
    run git push "$MAIN_REMOTE" "$DOCS_BRANCH"
    cleanup_backup
    return 0
  fi

  if [[ "$SYNC_MODE" == "rebase" ]]; then
    log "$DOCS_BRANCH 有 $unique 个独有提交, [rebase] 重放到 $MAIN_BRANCH 之后(逐个保留, 历史重写, 需强推)"
    run git rebase "$MAIN_BRANCH"
    run git push --force-with-lease "$MAIN_REMOTE" "$DOCS_BRANCH"
    run git reset --hard "$MAIN_REMOTE/$DOCS_BRANCH"
  else
    log "$DOCS_BRANCH 有 $unique 个独有提交, [merge] 把 $MAIN_BRANCH 合并进来(原提交 SHA 不变, 不重写历史, 普通推送)"
    if git merge-base --is-ancestor "$MAIN_BRANCH" "$DOCS_BRANCH"; then
      log "$MAIN_BRANCH 已包含在 $DOCS_BRANCH 中, 无需合并"
    else
      run git merge --no-edit -m "merge: 同步 $MAIN_BRANCH 到 $DOCS_BRANCH" "$MAIN_BRANCH"
    fi
    run git push "$MAIN_REMOTE" "$DOCS_BRANCH"
  fi
  cleanup_backup
}

ensure_ignored() {
  local name="$1"
  local cur
  cur="$(git branch --show-current)"
  if [[ "$cur" == "$MAIN_BRANCH" ]]; then
    git check-ignore -q "$name/" 2>/dev/null || \
      warn "$name/ 未被 gitignore 覆盖, 但当前分支是 $MAIN_BRANCH(reset --hard 会抹掉它): 请在 $DOCS_BRANCH 的 .gitignore 里加 $name/"
    return 0
  fi
  local -a paths=()
  local p
  while IFS= read -r p; do
    paths+=("$p")
  done < <(find . -type d -name "$name" -not -path './.git/*' 2>/dev/null)
  if (( ${#paths[@]} == 0 )); then
    paths=("$name")
  fi
  local missing=0
  for p in "${paths[@]}"; do
    if [[ ! -e "$p" ]]; then
      continue
    fi
    if ! git check-ignore -q "$p/" 2>/dev/null; then
      missing=1
    fi
  done
  if (( missing == 0 )); then
    return 0
  fi
  p="${paths[0]}"
  if [[ ! -e "$p" ]]; then
    return 0
  fi
  if (( DRY_RUN )); then
    log "(dry-run) 将在 .gitignore 追加 $name/"
    return 0
  fi
  if [[ -f .gitignore ]] && grep -qxF "${name}/" .gitignore; then
    return 0
  fi
  if [[ -f .gitignore ]] && [[ -s .gitignore ]] && [[ -n "$(tail -c 1 .gitignore)" ]]; then
    printf '\n' >> .gitignore
  fi
  printf '%s/\n' "$name" >> .gitignore
  warn "$name/ 未被 gitignore 覆盖, 已在 $cur 的 .gitignore 追加 $name/(未提交)"
}

finalize_codegraph() {
  if [[ "$CODEGRAPH_INDEX" == "off" ]]; then
    return 0
  fi
  local d
  for d in "${IGNORE_DIRS[@]}"; do
    ensure_ignored "$d"
  done
  if ! command -v codegraph >/dev/null 2>&1; then
    if [[ "$CODEGRAPH_INDEX" == "on" ]]; then
      die "CODEGRAPH_INDEX=on 但 PATH 上没有 codegraph"
    fi
    return 0
  fi
  run_soft codegraph status
  if [[ -d .codegraph ]]; then
    run_soft codegraph sync
  else
    run_soft codegraph init -y
  fi
  if (( DRY_RUN )); then
    return 0
  fi
  for d in "${IGNORE_DIRS[@]}"; do
    ensure_ignored "$d"
  done
}

main() {
  parse_args "$@"
  cd_to_git_root
  [[ -n "$(git branch --show-current)" ]] || die "detached HEAD, 先切到分支"
  validate_config
  if (( DRY_RUN )); then
    stash_workdir
    sync_main
    sync_work
    restore_stash
    finalize_codegraph
    return 0
  fi
  trap restore_on_failure EXIT
  stash_workdir
  sync_main
  sync_work
  trap - EXIT
  restore_stash
  finalize_codegraph
}

main "$@"
