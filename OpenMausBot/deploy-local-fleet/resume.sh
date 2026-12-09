#!/usr/bin/env bash
# 恢复被 suspend 的工作区。
# 用法：sudo ./resume.sh <slug>
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
[[ $# -eq 1 ]] || die "用法：sudo ./resume.sh <slug>"
exec "$DEPLOY_DIR/fleet.sh" resume "$1"
