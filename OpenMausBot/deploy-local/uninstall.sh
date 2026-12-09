#!/usr/bin/env bash
# 卸载。默认只删除容器（数据卷保留，之后可重新挂回）。
#   ./uninstall.sh           # 删除容器与网络，保留数据
#   ./uninstall.sh --purge   # 连数据卷一起删除（不可恢复，必须显式确认）
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker

PURGE=0
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --purge) PURGE=1 ;;
    --yes|-y) ASSUME_YES=1 ;;
    *) die "未知参数：$arg" ;;
  esac
done

if (( PURGE )); then
  warn "这会永久删除数据卷 $DATA_VOLUME（聊天、记忆、引擎登录、密钥）。"
  if (( ! ASSUME_YES )); then
    read -r -p "确认删除？输入 DELETE 继续：" ans
    [[ "$ans" == "DELETE" ]] || { say "已取消。"; exit 1; }
  fi
  compose down -v --remove-orphans
  ok "已删除容器和数据卷。"
else
  compose down --remove-orphans
  ok "已删除容器；数据卷 $DATA_VOLUME 仍在（重新部署后自动复用）。"
fi
