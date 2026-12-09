#!/usr/bin/env bash
# 查看日志：./logs.sh [omb|caddy] [行数]；默认跟随 omb 最近 100 行。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
SERVICE="${1:-omb}"
LINES="${2:-100}"
compose logs -f --tail="$LINES" "$SERVICE"
