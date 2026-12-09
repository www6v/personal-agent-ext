#!/usr/bin/env bash
# 停止容器，保留数据卷。下次 ./start.sh 即可恢复。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
compose stop
ok "已停止（数据保留在卷 $DATA_VOLUME）。"
