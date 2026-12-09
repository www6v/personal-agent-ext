#!/usr/bin/env bash
# 在容器内执行命令，最常用于登录引擎 CLI：
#   ./engine.sh claude            # Claude Code 登录
#   ./engine.sh codex login      # Codex 登录
#   ./engine.sh openmausbot doctor
# 不加参数时列出可用命令。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
if [[ $# -eq 0 ]]; then
  say "用法：./engine.sh <命令> [参数...]"
  say "示例：./engine.sh claude | ./engine.sh codex login | ./engine.sh openmausbot doctor"
  exit 0
fi
TTY_FLAG=()
[[ -t 0 && -t 1 ]] || TTY_FLAG=(-T)
compose exec "${TTY_FLAG[@]}" omb "$@"
