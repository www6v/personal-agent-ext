#!/usr/bin/env bash
# 删容器与网络；--purge 同时删除 data、certs、caddy 状态与 backups（不可恢复）。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
PURGE=0
[[ "${1:-}" == "--purge" ]] && PURGE=1

compose down --remove-orphans
ok "容器与网络已删除。"

if (( PURGE )); then
  warn "这会永久删除：$DATA_DIR、$CERT_DIR、caddy/data、caddy/config、backups"
  read -r -p "输入 DELETE 确认： " answer
  [[ "$answer" == "DELETE" ]] || die "已取消（未删除任何数据）。"
  rm -rf "$DATA_DIR" "$CERT_DIR" "$DEPLOY_DIR/caddy/data" "$DEPLOY_DIR/caddy/config" "$DEPLOY_DIR/backups"
  ok "数据与证书已删除。.env 保留，可手动删除。"
else
  say "数据保留在 $DATA_DIR；证书保留在 $CERT_DIR。"
fi
