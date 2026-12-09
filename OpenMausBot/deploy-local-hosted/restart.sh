#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
ensure_env
compose up -d --force-recreate --remove-orphans
if wait_health 120; then
  ok "已重启：$PUBLIC_URL"
else
  warn "健康检查超时，请运行 ./logs.sh 查看。"
fi
