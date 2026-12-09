#!/usr/bin/env bash
# 受限网络下的镜像拉取：经 $HTTPS_PROXY 用 curl 取镜像，组装后 docker load。
# 适用于 Docker 守护进程直连 registry 反复失败（常见于 IPv6 不可用）的机器。
#
#   ./pull-image.sh                 # 拉取 .env 里的 OMB_BASE_IMAGE
#   ./pull-image.sh caddy:2         # 拉取指定镜像（Docker Hub 或 ghcr）
#   ./pull-image.sh --force caddy:2 # 已存在也重新拉
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker

FORCE=0
[[ "${1:-}" == "--force" ]] && { FORCE=1; shift; }
ensure_env
IMAGE="${1:-$(env_get OMB_BASE_IMAGE ghcr.io/milind-soni/openmausbot:latest)}"
PLATFORM="$(env_get OMB_PULL_PLATFORM linux/amd64)"
ARCHIVE="$DEPLOY_DIR/.pull/$(printf '%s' "$IMAGE" | tr '/:@' '___').tar"

if (( ! FORCE )) && docker image inspect "$IMAGE" >/dev/null 2>&1; then
  ok "镜像已存在：$IMAGE（--force 可重新拉取）"
  exit 0
fi

if [[ -n "${HTTPS_PROXY:-}" ]]; then
  say "使用代理：$HTTPS_PROXY"
else
  warn "未设置 HTTPS_PROXY，将强制走 IPv4 直连 registry。"
fi

mkdir -p "$DEPLOY_DIR/.pull"
python3 "$DEPLOY_DIR/lib/pull-image.py" "$IMAGE" "$ARCHIVE" "$PLATFORM"
say "导入 Docker …"
docker load -i "$ARCHIVE"
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "导入后仍找不到 $IMAGE，请检查输出。"
ok "已导入：$IMAGE"
say "现在可以运行 ./deploy.sh（它会直接用本地镜像，不再访问 registry）。"
