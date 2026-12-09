#!/usr/bin/env bash
# deploy-local 各脚本共用的路径、配置读取与健康检查函数。
# 故意不 source .env：值里可能有空格（例如 ENGINES），让 docker compose 自己解析。
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$DEPLOY_DIR/.env"

# 读取 .env 中某个键的值（去掉首尾引号），没有则返回默认值。
env_get() {
  local key="$1" def="${2-}" line val
  if [[ -f "$ENV_FILE" ]]; then
    line="$(grep -E "^[[:space:]]*${key}=" "$ENV_FILE" | tail -n1 || true)"
    if [[ -n "$line" ]]; then
      val="${line#*=}"
      val="${val%$'\r'}"
      val="${val%\"}"; val="${val#\"}"
      val="${val%\'}"; val="${val#\'}"
      printf '%s' "$val"
      return 0
    fi
  fi
  printf '%s' "$def"
}

HTTP_PORT="$(env_get OMB_HTTP_PORT 8080)"
BIND_ADDRESS="$(env_get OMB_BIND_ADDRESS 127.0.0.1)"
PUBLIC_URL="$(env_get OMB_PUBLIC_URL "http://localhost:${HTTP_PORT}")"
SERVER_NAME="$(env_get OMB_SERVER_NAME omb-local)"
PROJECT_NAME="$(env_get COMPOSE_PROJECT_NAME omb-local)"
DATA_VOLUME="$(env_get OMB_DATA_VOLUME "${PROJECT_NAME}_data")"
LOCAL_URL="http://127.0.0.1:${HTTP_PORT}"

compose() { docker compose --project-directory "$DEPLOY_DIR" -f "$DEPLOY_DIR/docker-compose.yml" "$@"; }

say()  { printf '%s\n' "$*"; }
ok()   { printf '\033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[33m!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

need_docker() {
  command -v docker >/dev/null 2>&1 || die "未找到 docker。请先安装 Docker Engine 或 Docker Desktop。"
  docker info >/dev/null 2>&1 || die "Docker 守护进程没有运行（或当前用户无权访问）。"
  docker compose version >/dev/null 2>&1 || die "未找到 docker compose 插件（需要 Docker Compose v2）。"
}

ensure_env() {
  if [[ ! -f "$ENV_FILE" ]]; then
    cp "$DEPLOY_DIR/.env.example" "$ENV_FILE"
    ok "已从 .env.example 生成 .env（可直接用默认值，也可编辑端口/地址）。"
  fi
}

# 等待 HTTP 入口能回答本服务器的健康检查。$1=超时秒数（默认 180）。
wait_health() {
  local timeout="${1:-180}" start now code
  start="$(date +%s)"
  while :; do
    if code="$(curl -fsS --max-time 3 "$LOCAL_URL/api/health" 2>/dev/null)"; then
      if printf '%s' "$code" | grep -q '"app":"openmausbot"'; then
        return 0
      fi
    fi
    now="$(date +%s)"
    if (( now - start >= timeout )); then
      return 1
    fi
    sleep 2
  done
}

print_access() {
  say ""
  ok "OpenMausBot 已就绪：$LOCAL_URL"
  say "  服务器名：$SERVER_NAME"
  say "  公开地址：$PUBLIC_URL"
  say "  数据卷：  $DATA_VOLUME"
  say ""
  say "接下来："
  say "  1) 生成配对链接：  ./pair.sh"
  say "  2) 登录引擎（可选）：./engine.sh claude   # 或 codex"
  say "  3) 查看状态/日志： ./status.sh  /  ./logs.sh"
}
