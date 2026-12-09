#!/usr/bin/env bash
# 暂停工作区：停止服务，保留账号与数据；端口仍为该工作区保留。
# 用法：sudo ./suspend.sh <slug>
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
[[ $# -eq 1 ]] || die "用法：sudo ./suspend.sh <slug>"
exec "$DEPLOY_DIR/fleet.sh" suspend "$1"
