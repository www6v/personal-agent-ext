#!/usr/bin/env bash
# 启动已部署的容器（不重新构建）。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
compose up -d --remove-orphans
say "等待服务器应答…"
wait_health 120 && ok "已启动：$LOCAL_URL" || { warn "健康检查超时，见 ./logs.sh"; exit 1; }
