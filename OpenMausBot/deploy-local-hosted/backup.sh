#!/usr/bin/env bash
# 停止写入 → 打包 ./data → 恢复运行。归档含密钥，按敏感文件保管。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
BACKUP_DIR="$DEPLOY_DIR/backups"
mkdir -p "$BACKUP_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$BACKUP_DIR/omb-hosted-data-$STAMP.tar.gz"

WAS_RUNNING=0
if compose ps --status running --services 2>/dev/null | grep -qx omb; then
  WAS_RUNNING=1
  say "暂停服务以取得一致备份…"
  compose stop >/dev/null
fi
cleanup() { if (( WAS_RUNNING )); then say "恢复运行…"; compose start >/dev/null || true; fi; }
trap cleanup EXIT

say "打包 $DATA_DIR …"
docker run --rm --user 0:0 \
  -v "$DATA_DIR":/data:ro \
  -v "$BACKUP_DIR":/backup \
  --entrypoint /bin/sh "${OMB_HOSTED_IMAGE:-omb-hosted:latest}" \
  -c "tar -czf /backup/$(basename "$OUT") -C /data ."
ok "备份完成：$OUT（$(du -h "$OUT" | cut -f1)）"
