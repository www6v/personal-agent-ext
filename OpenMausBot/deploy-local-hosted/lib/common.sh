#!/usr/bin/env bash
# deploy-local-hosted 各脚本共用：路径、.env 读取、compose 封装、健康检查。
# 故意不 source .env：值里可能有空格（ENGINES）或特殊字符，让 docker compose 自己解析。
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$DEPLOY_DIR/.env"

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

HTTPS_PORT="$(env_get OMB_HOSTED_HTTPS_PORT 18443)"
BIND_ADDRESS="$(env_get OMB_BIND_ADDRESS 127.0.0.1)"
PUBLIC_URL="https://localhost:${HTTPS_PORT}"
WORKSPACE="$(env_get OMB_ADMIN_WORKSPACE local)"
PROJECT_NAME="$(env_get COMPOSE_PROJECT_NAME omb-hosted)"
DATA_DIR="$DEPLOY_DIR/data"
CERT_DIR="$DEPLOY_DIR/certs"

compose() { docker compose --project-directory "$DEPLOY_DIR" -f "$DEPLOY_DIR/docker-compose.yml" "$@"; }

say()  { printf '%s\n' "$*"; }
ok()   { printf '\033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[33m!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

need_docker() {
  command -v docker >/dev/null 2>&1 || die "未找到 docker。请先安装 Docker Engine 或 Docker Desktop。"
  docker info >/dev/null 2>&1 || die "Docker 守护进程没有运行（或当前用户无权访问）。"
  docker compose version >/dev/null 2>&1 || die "未找到 docker compose 插件（需要 Compose v2）。"
}

ensure_env() {
  if [[ ! -f "$ENV_FILE" ]]; then
    cp "$DEPLOY_DIR/.env.example" "$ENV_FILE"
    chmod 600 "$ENV_FILE"
    ok "已从 .env.example 生成 .env（请至少修改 PORTAL_PASSWORD）。"
  fi
}

# 等待 workspace 的 /api/health 应答。$1=超时秒数（默认 180）。
wait_health() {
  local timeout="${1:-180}" start now body
  start="$(date +%s)"
  while :; do
    if body="$(curl -kfsS --max-time 3 "$PUBLIC_URL/api/health" 2>/dev/null)"; then
      printf '%s' "$body" | grep -q '"app":"openmausbot"' && return 0
    fi
    now="$(date +%s)"
    (( now - start >= timeout )) && return 1
    sleep 2
  done
}

# /api/edition 经代理访问时需要会话；在容器内走 loopback 读取更可靠。
edition_json() {
  local out=""
  out="$(compose exec -T omb curl -fsS --max-time 5 http://127.0.0.1:8799/api/edition 2>/dev/null || true)"
  [[ -n "$out" ]] || out="$(curl -k -s --max-time 5 "$PUBLIC_URL/api/edition" 2>/dev/null || true)"
  printf '%s' "$out"
}

hosted_health_code() {
  curl -k -s -o /dev/null -w '%{http_code}' --max-time 5 "$PUBLIC_URL/api/health/hosted" 2>/dev/null || true
}

print_license_help() {
  say ""
  warn "托管登录未就绪：需要带 admin entitlement 的 OMB_LICENSE_KEY。"
  say "  1) 向版权方获取许可证（购买 Server plan 或按 enterprise/LICENSE 联系）；"
  say "  2) 写入 .env：./set-license.sh   （不会回显 key）"
  say "  3) 重新检查：./status.sh"
  say "  官方构建只信任内置公钥，自签 key 不会生效；不要通过修改 LICENSE_PUBLIC_KEYS 绕过。"
}

print_access() {
  local edition code
  edition="$(edition_json)"
  code="$(hosted_health_code)"
  say ""
  ok "服务已启动：$PUBLIC_URL"
  say "  工作区：$WORKSPACE"
  say "  数据目录：$DATA_DIR"
  say "  登录入口：$PUBLIC_URL/  （会跳转到本地 portal /connect）"
  say "  portal 密码：.env 中的 PORTAL_PASSWORD"
  say "  edition：${edition:-（读取失败）}"
  if [[ "$code" == "200" ]]; then
    ok "hosted 登录已就绪（/api/health/hosted = 200）。"
  else
    warn "hosted 登录未就绪（/api/health/hosted = ${code:-无响应}）。"
    print_license_help
  fi
  say ""
  say "常用命令：./status.sh  ./logs.sh  ./stop.sh  ./start.sh"
}
