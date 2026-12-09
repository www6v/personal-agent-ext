#!/usr/bin/env bash
# 更新：拉取新的基础镜像 → 重建 → 滚动重启 → 健康检查。
# 数据在卷里，更新不会动它。要固定版本，请在 .env 里设置 OMB_BASE_IMAGE=...:vX.Y.Z。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
ensure_env

say "记录当前镜像…"
OLD_IMAGE="$(compose images omb --format '{{.ID}}' 2>/dev/null || true)"

say "拉取基础镜像并重建…"
compose build --pull

say "重启…"
compose up -d --remove-orphans

if wait_health 300; then
  ok "更新完成：$LOCAL_URL"
  [[ -n "$OLD_IMAGE" ]] && say "  旧镜像 ID：$OLD_IMAGE（如需回滚：把 .env 中的 OMB_BASE_IMAGE 固定回旧版本后重跑本脚本）"
else
  warn "新版本健康检查失败。"
  say "回滚办法：在 .env 里把 OMB_BASE_IMAGE 固定为之前的版本号，再运行 ./deploy.sh"
  exit 1
fi
