#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
compose stop
ok "已停止（数据保留在 $DATA_DIR）。"
