#!/usr/bin/env bash
# 以 root 运行 openmausbot fleet 子命令（参数原样传递）。
# 用法：sudo ./fleet.sh list
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"
[[ -x "$FLEET_NODE" ]] || die "找不到 Node：$FLEET_NODE（先运行 sudo ./deploy.sh）"
[[ -f "$FLEET_SCRIPT" ]] || die "找不到 openmausbot CLI：$FLEET_SCRIPT（先运行 sudo ./deploy.sh）"
# fleet upgrade 会调用 PATH 里的 npm；固定到 /usr/local/bin 的 fleet Node。
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
exec "$FLEET_NODE" "$FLEET_SCRIPT" fleet "$@"
