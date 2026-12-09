#!/usr/bin/env bash
# 重启容器并等待健康检查。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
compose restart
wait_health 120 && ok "已重启：$LOCAL_URL" || { warn "健康检查超时，见 ./logs.sh"; exit 1; }
