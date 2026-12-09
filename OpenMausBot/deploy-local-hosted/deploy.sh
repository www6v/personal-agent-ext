#!/usr/bin/env bash
# 一键部署：生成证书 → 构建（可选）→ 启动 → 等待健康检查 → 打印状态。
# 用法：./deploy.sh [--no-build] [--timeout 秒数]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

BUILD=1
TIMEOUT=300
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-build) BUILD=0; shift ;;
    --timeout)  TIMEOUT="$2"; shift 2 ;;
    -h|--help)  sed -n '2,4p' "$0"; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done

need_docker
ensure_env
"$DEPLOY_DIR/gen-certs.sh"
mkdir -p "$DATA_DIR" "$DEPLOY_DIR/caddy/data" "$DEPLOY_DIR/caddy/config" "$DEPLOY_DIR/backups"

# 构建容器访问不到宿主机回环代理（127.0.0.1），带着它会令 npm 卡死。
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
  run_build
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
  compose logs --tail=100 omb || true
  die "启动失败，请检查上面的日志（也可运行 ./logs.sh）。"
fi

print_access
