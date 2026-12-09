#!/usr/bin/env bash
# deploy-local-fleet 各脚本共用：路径、.env 读取、root 提权、fleet CLI 定位。
# 不 source .env：值里可能有空格（ENGINES）或特殊字符；只按 KEY=VALUE 读取。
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

FLEET_DOMAIN="$(env_get FLEET_DOMAIN lvh.me)"
FLEET_LOCAL_CERTS="$(env_get FLEET_LOCAL_CERTS 1)"
FLEET_TRUST_CA="$(env_get FLEET_TRUST_CA 1)"
FLEET_NODE_VERSION="$(env_get FLEET_NODE_VERSION 24.21.0)"
FLEET_NODE_DIR="$(env_get FLEET_NODE_DIR /opt/openmausbot/node)"
FLEET_NODE_BIN="$(env_get FLEET_NODE_BIN '')"
FLEET_NODE_SOURCE="$(env_get FLEET_NODE_SOURCE '')"
FLEET_PACKAGE_VERSION="$(env_get FLEET_PACKAGE_VERSION 0.1.199)"
FLEET_ENGINES="$(env_get FLEET_ENGINES '@anthropic-ai/claude-code @openai/codex')"
FLEET_ENGINES_REQUIRED="$(env_get FLEET_ENGINES_REQUIRED 0)"
FLEET_WORKSPACE="$(env_get FLEET_WORKSPACE demo)"
FLEET_ADMIN="$(env_get FLEET_ADMIN '')"
FLEET_MEMBERS="$(env_get FLEET_MEMBERS '')"
FLEET_CAP="$(env_get FLEET_CAP '')"
FLEET_MEMORY="$(env_get FLEET_MEMORY '')"
FLEET_BRAND_FILE="$(env_get FLEET_BRAND_FILE '')"
FLEET_CREATE_WORKSPACE="$(env_get FLEET_CREATE_WORKSPACE 1)"
FLEET_OPERATOR="$(env_get FLEET_OPERATOR '')"

FLEET_ETC=/etc/openmausbot
FLEET_REGISTRY="$FLEET_ETC/fleet.json"
FLEET_INSTANCES="$FLEET_ETC/instances"
FLEET_HOMES=/var/lib/openmausbot
FLEET_NODE="${FLEET_NODE_BIN:-$FLEET_NODE_DIR/bin/node}"
FLEET_SCRIPT="${FLEET_SCRIPT:-/usr/local/lib/node_modules/openmausbot/cli.js}"
CADDYFILE=/etc/caddy/Caddyfile
CADDY_OMB_DIR=/etc/caddy/omb.d
CADDY_CA=/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt

say()  { printf '%s\n' "$*"; }
ok()   { printf '\033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[33m!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

ensure_env() {
  if [[ ! -f "$ENV_FILE" ]]; then
    cp "$DEPLOY_DIR/.env.example" "$ENV_FILE"
    chmod 600 "$ENV_FILE"
    if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then
      chown "$SUDO_USER:$SUDO_USER" "$ENV_FILE" 2>/dev/null || true
    fi
    ok "已从 .env.example 生成 .env（请填写 FLEET_DOMAIN / FLEET_ADMIN）。"
  fi
}

# 需要 root 的脚本：非 root 时自动用 sudo 重新执行；没有终端时直接报错。
require_root() {
  [[ "${EUID:-$(id -u)}" -eq 0 ]] && return 0
  if [[ "${OMB_FLEET_ELEVATED:-}" == 1 ]]; then
    die "提权后仍不是 root，已停止。"
  fi
  if [[ -t 0 ]]; then
    say "需要 root 权限，正在用 sudo 重新执行…"
    # 不保留用户 PATH：root 下固定用系统路径，避免 /home 里的 node/npm
    # 抢在 /usr/local/bin 前面（fleet upgrade 依赖后者）。
    exec sudo env OMB_FLEET_ELEVATED=1 \
      PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      bash "$0" "$@"
  fi
  die "需要 root：请运行 sudo $0 $*"
}

node_major() {
  local bin="$1" v
  [[ -x "$bin" ]] || return 1
  v="$("$bin" -v 2>/dev/null)" || return 1
  v="${v#v}"; printf '%s' "${v%%.*}"
}

node_outside_protected_homes() {
  case "$1" in
    /home/*|/root/*|/run/user/*) return 1 ;;
  esac
  return 0
}

# 查找本机可复制的 Node 24 发行版（优先与 FLEET_NODE_VERSION 相同）。
find_local_node_source() {
  local exact="" any="" candidate major
  shopt -s nullglob
  for candidate in \
    "${FLEET_NODE_SOURCE}" \
    /home/*/node/node-v24*/bin/node \
    /home/*/.nvm/versions/node/v24*/bin/node \
    /opt/node*/bin/node \
    /usr/local/node*/bin/node
  do
    [[ -n "$candidate" && -x "$candidate" ]] || continue
    major="$(node_major "$candidate" || true)"
    [[ "$major" == "24" ]] || continue
    if [[ "$candidate" == *"node-v${FLEET_NODE_VERSION}-"* ]]; then exact="$candidate"; fi
    [[ -z "$any" ]] && any="$candidate"
  done
  shopt -u nullglob
  printf '%s' "${exact:-$any}"
}

fleet_cli() {
  [[ -x "$FLEET_NODE" ]] || die "找不到 Node：$FLEET_NODE（先运行 ./deploy.sh）"
  [[ -f "$FLEET_SCRIPT" ]] || die "找不到 openmausbot CLI：$FLEET_SCRIPT（先运行 ./deploy.sh）"
  "$FLEET_NODE" "$FLEET_SCRIPT" fleet "$@"
}

registry_exists() { [[ -f "$FLEET_REGISTRY" ]]; }

workspace_field() {
  local slug="$1" field="$2"
  [[ -f "$FLEET_REGISTRY" ]] || return 1
  python3 - "$FLEET_REGISTRY" "$slug" "$field" <<'PY'
import json, sys
path, slug, field = sys.argv[1:4]
try:
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
except Exception:
    raise SystemExit(1)
workspace = (data.get("workspaces") or {}).get(slug)
if not isinstance(workspace, dict):
    raise SystemExit(1)
value = workspace.get(field, "")
print(value if value is not None else "")
PY
}

workspace_slugs() {
  [[ -f "$FLEET_REGISTRY" ]] || return 0
  python3 - "$FLEET_REGISTRY" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    data = json.load(fh)
for slug in sorted((data.get("workspaces") or {})):
    print(slug)
PY
}

wait_http() {
  local url="$1" timeout="${2:-60}" start now
  start="$(date +%s)"
  while :; do
    if curl --noproxy '*' -fsS --max-time 3 "$url" >/dev/null 2>&1; then return 0; fi
    now="$(date +%s)"
    (( now - start >= timeout )) && return 1
    sleep 1
  done
}

wait_https() {
  local url="$1" timeout="${2:-60}" start now
  start="$(date +%s)"
  while :; do
    if curl --noproxy '*' -kfsS --max-time 3 "$url" >/dev/null 2>&1; then return 0; fi
    now="$(date +%s)"
    (( now - start >= timeout )) && return 1
    sleep 1
  done
}

caddy_local_certs_enabled() { [[ "$FLEET_LOCAL_CERTS" == "1" || "$FLEET_LOCAL_CERTS" == "true" ]]; }

# 工作区进程用的 Node 只认内置 CA 库，不读系统信任库。把 Caddy 本地 CA 单独
# 交给它，否则工作区访问自己的 https://<slug>.<domain> 会报
# UNABLE_TO_GET_ISSUER_CERT_LOCALLY（启动日志里的 Reach ✗）。
node_ca_bundle() { printf '%s' /etc/openmausbot/caddy-local-ca.crt; }

install_node_ca_bundle() {
  local ca bundle unit_dir
  ca="$CADDY_CA"
  bundle="$(node_ca_bundle)"
  [[ -f "$ca" ]] || return 1
  unit_dir=/etc/systemd/system/openmausbot@.service.d
  install -d -m 0755 "$FLEET_ETC" "$unit_dir"
  install -m 0644 "$ca" "$bundle"
  cat > "$unit_dir/10-local-ca.conf" <<EOF
[Service]
Environment=NODE_EXTRA_CA_CERTS=$bundle
EOF
  chmod 0644 "$unit_dir/10-local-ca.conf"
  systemctl daemon-reload
}

restart_running_workspaces() {
  local slug status
  while IFS= read -r slug; do
    [[ -n "$slug" ]] || continue
    status="$(workspace_field "$slug" status 2>/dev/null || true)"
    [[ "$status" == "running" ]] || continue
    say "  重启 $slug 以加载 Node CA 配置…"
    systemctl restart "openmausbot@$slug.service" || warn "重启 $slug 失败；journalctl -u openmausbot@$slug -n 50"
  done < <(workspace_slugs)
}

print_domain_hint() {
  if [[ "$FLEET_DOMAIN" == "lvh.me" ]]; then
    say "  本机域名：*.lvh.me 解析到 127.0.0.1（只在本机可用；其他设备需自己的 hosts 或真实 DNS）"
  fi
}
