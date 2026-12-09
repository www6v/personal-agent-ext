#!/usr/bin/env bash
# 列出所有工作区（含实际运行状态）。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
exec "$DEPLOY_DIR/fleet.sh" list
