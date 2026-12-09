#!/usr/bin/env bash
# 拉取新基础镜像 → 重建 omb → 重启。建议在 .env 固定 OMB_BASE_IMAGE 版本以便回滚。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
ensure_env
BASE="$(env_get OMB_BASE_IMAGE ghcr.io/milind-soni/openmausbot:latest)"
say "拉取基础镜像 $BASE …"
docker pull "$BASE"
say "重建镜像…"
compose build --pull omb
compose up -d --remove-orphans
if wait_health 180; then
  ok "升级完成：$PUBLIC_URL"
  say "edition: $(edition_json)"
else
  die "升级后健康检查失败，请查看 ./logs.sh。"
fi
