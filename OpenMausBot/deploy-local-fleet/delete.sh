#!/usr/bin/env bash
# 删除工作区。默认连同系统账号与全部数据一起删除，必须加 --yes。
# 用法：sudo ./delete.sh <slug> --yes
#       sudo ./delete.sh <slug> --yes --keep-data   # 只退役，保留 home 与账号
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
if [[ $# -lt 1 ]]; then
  die "用法：sudo ./delete.sh <slug> --yes [--keep-data]"
fi
slug="$1"
shift
has_yes=0
for arg in "$@"; do [[ "$arg" == "--yes" ]] && has_yes=1; done
if (( has_yes == 0 )); then
  warn "删除是不可逆的（除非加 --keep-data）。确认后请加 --yes。"
  die "已拒绝：sudo ./delete.sh $slug --yes"
fi
exec "$DEPLOY_DIR/fleet.sh" delete "$slug" "$@"
