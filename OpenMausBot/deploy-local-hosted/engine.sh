#!/usr/bin/env bash
# 在 omb 容器内执行命令，最常用于登录引擎：./engine.sh claude
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
if (( $# == 0 )); then
  say "用法：./engine.sh <命令> [参数…]"
  say "例：./engine.sh claude / ./engine.sh codex login / ./engine.sh openmausbot doctor"
  exit 2
fi
compose exec omb "$@"
