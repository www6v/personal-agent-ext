#!/usr/bin/env bash
# 升级 openmausbot 包，并重启所有运行中的工作区。
# 用法：sudo ./upgrade.sh [--dry-run]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
exec "$DEPLOY_DIR/fleet.sh" upgrade "$@"
