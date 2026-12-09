#!/usr/bin/env bash
# 备份数据卷到 ./backups/omb-data-<时间>.tar.gz。
# 先停服务器（避免复制运行中的 SQLite），备份后自动恢复运行。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker

BACKUP_DIR="$DEPLOY_DIR/backups"
mkdir -p "$BACKUP_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$BACKUP_DIR/omb-data-$STAMP.tar.gz"

WAS_RUNNING=0
if compose ps --status running --services 2>/dev/null | grep -qx omb; then
  WAS_RUNNING=1
  say "暂停服务器以取得一致的备份…"
  compose stop omb >/dev/null
fi

cleanup() {
  if (( WAS_RUNNING )); then
    say "恢复运行…"
    compose start omb >/dev/null || true
  fi
}
trap cleanup EXIT

say "打包数据卷 $DATA_VOLUME …"
# 用已部署的镜像自身来打包，避免再拉一个 alpine；root 身份保证能读卷、写宿主目录。
IMAGE="$(compose images omb --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | head -n1 || true)"
[[ -n "$IMAGE" ]] || IMAGE="$(env_get OMB_LOCAL_IMAGE omb-local:latest)"
docker run --rm --user 0:0 \
  -v "$DATA_VOLUME":/data:ro \
  -v "$BACKUP_DIR":/backup \
  --entrypoint /bin/sh "$IMAGE" \
  -c "tar -czf /backup/$(basename "$OUT") -C /data ."

ok "备份完成：$OUT（$(du -h "$OUT" | cut -f1)）"
