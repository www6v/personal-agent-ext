#!/usr/bin/env bash
# 一键部署：构建（可选）→ 启动 → 等待健康检查 → 打印访问信息。
# 用法：./deploy.sh [--no-build] [--pull] [--timeout 秒数]
#   --pull  构建前强制检查 registry 上的新基础镜像（受限网络先跑 ./pull-image.sh）
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

BUILD=1
PULL=0
TIMEOUT=300
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-build) BUILD=0; shift ;;
    --pull)     PULL=1; shift ;;
    --timeout)  TIMEOUT="$2"; shift 2 ;;
    -h|--help)  sed -n '2,4p' "$0"; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done

need_docker
ensure_env

# 受限网络：镜像不存在且配置了代理时，先用 pull-image.sh 取下来，
# 之后的构建与启动就完全走本地镜像，不再直连 registry。
ensure_image() {
  local image="$1"
  docker image inspect "$image" >/dev/null 2>&1 && return 0
  if [[ -n "${HTTPS_PROXY:-}${https_proxy:-}" ]]; then
    say "本地缺少 $image，经代理拉取…"
    "$DEPLOY_DIR/pull-image.sh" "$image"
  else
    warn "本地缺少 $image；若 Docker 直连 registry 失败，请设置 HTTPS_PROXY 后运行："
    say "    ./pull-image.sh $image"
  fi
}
ensure_image "$(env_get OMB_BASE_IMAGE ghcr.io/milind-soni/openmausbot:latest)"
ensure_image "$(env_get CADDY_IMAGE caddy:2)"

# 构建容器访问不到宿主机的回环代理（127.0.0.1），带着它会令 npm 卡死。
# 检测到这类代理时，仅对构建过程去掉代理变量；容器直连 npm registry。
run_build() {
  local -a drop=()
  local v val
  for v in HTTPS_PROXY https_proxy HTTP_PROXY http_proxy ALL_PROXY all_proxy; do
    val="${!v:-}"
    case "$val" in
      *127.0.0.1*|*localhost*|*"[::1]"*) drop+=(-u "$v") ;;
    esac
  done
  if (( ${#drop[@]} > 0 )); then
    say "检测到回环代理（构建容器不可达），构建时忽略代理环境变量。"
  fi
  env "${drop[@]}" docker compose --project-directory "$DEPLOY_DIR" \
    -f "$DEPLOY_DIR/docker-compose.yml" build "$@"
}

if (( BUILD )); then
  say "构建镜像（首次会安装引擎 CLI，可能需要几分钟）…"
  if (( PULL )); then run_build --pull; else run_build; fi
else
  say "跳过构建，直接启动。"
fi

say "启动容器…"
compose up -d --remove-orphans

say "等待服务器应答（最长 ${TIMEOUT}s）…"
if wait_health "$TIMEOUT"; then
  ok "服务健康。"
else
  warn "健康检查超时。下面是最近日志："
  compose logs --tail=80 omb || true
  die "启动失败，请检查上面的日志（也可运行 ./logs.sh）。"
fi

print_access
