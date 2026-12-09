#!/usr/bin/env bash
# deploy-remote-fleet 各脚本共用：路径、.env 读取、root 提权、Docker 与 fleet 辅助函数。
# 不 source 值：.env 的值里可能有空格（FLEET_ENGINES）或特殊字符；只按 KEY=VALUE 读取。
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

env_set() {
  local key="$1" value="$2" tmp
  [[ -f "$ENV_FILE" ]] || return 0
  tmp="$(mktemp)"
  awk -v k="$key" -v v="$value" '
    BEGIN { done = 0 }
    {
      line = $0
      sub(/^[[:space:]]+/, "", line)
      if (!done && index(line, k "=") == 1) { print k "=" v; done = 1; next }
      print
    }
    END { if (!done) print k "=" v }
  ' "$ENV_FILE" > "$tmp"
  cat "$tmp" > "$ENV_FILE"
  rm -f "$tmp"
}

# ---- 配置（.env） ---------------------------------------------------------
FLEET_DOMAIN="$(env_get FLEET_DOMAIN '')"
FLEET_LOCAL_CERTS="$(env_get FLEET_LOCAL_CERTS 1)"
FLEET_TRUST_CA="$(env_get FLEET_TRUST_CA 1)"
FLEET_HTTP_PORT="$(env_get FLEET_HTTP_PORT 80)"
FLEET_HTTPS_PORT="$(env_get FLEET_HTTPS_PORT 443)"
FLEET_CADDY_IMAGE="$(env_get FLEET_CADDY_IMAGE 'caddy:2-alpine')"
FLEET_IMAGE="$(env_get FLEET_IMAGE 'ghcr.io/milind-soni/openmausbot:latest')"
FLEET_BUILD_FROM_SOURCE="$(env_get FLEET_BUILD_FROM_SOURCE 0)"
FLEET_BUILD_MODE="$(env_get FLEET_BUILD_MODE '')"
FLEET_PACKAGE_VERSION="$(env_get FLEET_PACKAGE_VERSION 0.1.199)"
FLEET_APT_MIRROR="$(env_get FLEET_APT_MIRROR mirrors.tencent.com)"
FLEET_ACME_EMAIL="$(env_get FLEET_ACME_EMAIL '')"
FLEET_NPM_REGISTRY="$(env_get FLEET_NPM_REGISTRY https://registry.npmmirror.com)"
FLEET_SOURCE_DIR="$(env_get FLEET_SOURCE_DIR '/home/wei/OpenMausBot')"
FLEET_ENGINES="$(env_get FLEET_ENGINES '')"
FLEET_SHM_SIZE="$(env_get FLEET_SHM_SIZE 512m)"
FLEET_WORKSPACE="$(env_get FLEET_WORKSPACE demo)"
FLEET_ADMIN="$(env_get FLEET_ADMIN '')"
FLEET_MEMBERS="$(env_get FLEET_MEMBERS '')"
FLEET_CAP="$(env_get FLEET_CAP '')"
FLEET_MEMORY="$(env_get FLEET_MEMORY '')"
FLEET_BRAND_FILE="$(env_get FLEET_BRAND_FILE '')"
FLEET_CREATE_WORKSPACE="$(env_get FLEET_CREATE_WORKSPACE 1)"
FLEET_SIGNIN_SMTP_URL="$(env_get FLEET_SIGNIN_SMTP_URL '')"
FLEET_SIGNIN_SMTP_FROM="$(env_get FLEET_SIGNIN_SMTP_FROM '')"
FLEET_LICENSE_KEY="$(env_get FLEET_LICENSE_KEY '')"

# ---- 路径与名字 -----------------------------------------------------------
FLEET_ETC=/etc/openmausbot
FLEET_REGISTRY="$FLEET_ETC/fleet.json"
FLEET_INSTANCES="$FLEET_ETC/instances"
FLEET_CADDY_DIR="$FLEET_ETC/caddy"
FLEET_CADDY_SITES="$FLEET_CADDY_DIR/sites"
FLEET_CA_FILE="$FLEET_ETC/caddy-local-ca.crt"
FLEET_DATA_ROOT=/var/lib/openmausbot
FLEET_EDGE_ROOT="$FLEET_DATA_ROOT/edge"
FLEET_NETWORK=omb-fleet
CADDY_CONTAINER=omb-fleet-caddy
CADDY_DATA_VOL=omb-fleet-caddy-data
CADDY_CONFIG_VOL=omb-fleet-caddy-config
OMB_INTERNAL_PORT=8799
OMB_WEBHOOK_INTERNAL_PORT=8800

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
    ok "已从 .env.example 生成 .env（请确认 FLEET_DOMAIN / FLEET_ADMIN）。"
  fi
}

# 需要 root 的脚本：非 root 时自动 sudo 重新执行；没有终端时直接报错。
require_root() {
  [[ "${EUID:-$(id -u)}" -eq 0 ]] && return 0
  if [[ "${OMB_FLEET_ELEVATED:-}" == 1 ]]; then
    die "提权后仍不是 root，已停止。"
  fi
  if [[ -t 0 ]]; then
    say "需要 root 权限，正在用 sudo 重新执行…"
    exec sudo env OMB_FLEET_ELEVATED=1 \
      PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      bash "$0" "$@"
  fi
  die "需要 root：请运行 sudo $0 $*"
}

# ---- 域名 ----------------------------------------------------------------
detect_public_ipv4() {
  local url ip
  for url in https://api.ipify.org https://ifconfig.me/ip https://ipinfo.io/ip; do
    ip="$(curl -4 -fsS --max-time 6 "$url" 2>/dev/null || true)"
    ip="$(printf '%s' "$ip" | tr -d '[:space:]')"
    if [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
      printf '%s' "$ip"
      return 0
    fi
  done
  return 1
}

# 没有配置 FLEET_DOMAIN 时，默认用 sslip.io：<公网 IP 点号换横线>.sslip.io。
# *.111-229-26-170.sslip.io 会自动解析到 111.229.26.170，无需自己配置 DNS。
resolve_domain() {
  [[ -n "$FLEET_DOMAIN" ]] && return 0
  local ip=""
  ip="$(detect_public_ipv4 || true)"
  if [[ -n "$ip" ]]; then
    FLEET_DOMAIN="${ip//./-}.sslip.io"
  else
    FLEET_DOMAIN=lvh.me
    warn "未能探测公网 IPv4，FLEET_DOMAIN 退回 lvh.me（只对本机浏览器可用）；请在 .env 里设置真实域名。"
  fi
}
resolve_domain

local_certs_enabled() { [[ "$FLEET_LOCAL_CERTS" == "1" || "$FLEET_LOCAL_CERTS" == "true" ]]; }

print_domain_hint() {
  case "$FLEET_DOMAIN" in
    lvh.me) say "  本机域名：*.lvh.me 解析到 127.0.0.1（只在本机可用）" ;;
    *.sslip.io)
      say "  域名：*.$FLEET_DOMAIN 自动解析到本机公网 IP（sslip.io 泛解析，无需自己配置 DNS）"
      say "  其他设备直接访问 https://<slug>.$FLEET_DOMAIN 即可" ;;
    *)
      say "  请确保 DNS：*.$FLEET_DOMAIN 指向本机公网 IP" ;;
  esac
}

# ---- Docker 辅助 ----------------------------------------------------------
docker_ready() {
  command -v docker >/dev/null 2>&1 || return 1
  docker info >/dev/null 2>&1 || return 1
}

container_exists() { docker inspect "$1" >/dev/null 2>&1; }

container_running() {
  [[ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" == true ]]
}

# 镜像里工作区进程的用户（maus）的 uid:gid；bind mount 的宿主目录要归它。
image_uid_gid() {
  local out
  out="$(docker run --rm --entrypoint sh "$FLEET_IMAGE" -c 'id -u maus; id -g maus' 2>/dev/null | tr '\n' ':' || true)"
  if [[ "$out" =~ ^([0-9]+):([0-9]+):$ ]]; then
    printf '%s:%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  else
    printf '1000:1000'
  fi
}

# ---- 注册表 ---------------------------------------------------------------
registry() { FLEET_REGISTRY="$FLEET_REGISTRY" python3 "$DEPLOY_DIR/lib/registry.py" "$@"; }
registry_exists() { [[ -f "$FLEET_REGISTRY" ]]; }
workspace_field() { registry get "$1" "$2" 2>/dev/null || true; }
workspace_slugs() { registry list 2>/dev/null || true; }

# ---- 目录 ----------------------------------------------------------------
ensure_dirs() {
  install -d -m 0755 "$FLEET_ETC" "$FLEET_CADDY_DIR" "$FLEET_CADDY_SITES" \
    "$FLEET_DATA_ROOT" "$FLEET_EDGE_ROOT"
  install -d -m 0700 "$FLEET_INSTANCES"
}

# ---- Caddy --------------------------------------------------------------
write_caddyfile() {
  local extra=""
  if local_certs_enabled; then
    extra=$'\n\tlocal_certs'
  elif [[ -n "$FLEET_ACME_EMAIL" ]]; then
    extra=$'\n\temail '"$FLEET_ACME_EMAIL"
  fi
  cat > "$FLEET_CADDY_DIR/Caddyfile" <<EOF
# 由 deploy-remote-fleet 生成：共享边缘 Caddy，按 Host 反代到各工作区的 Unix socket。
{
	admin localhost:2019${extra}
}

import sites/*.caddy
EOF
  chmod 0644 "$FLEET_CADDY_DIR/Caddyfile"
}

caddy_up() {
  docker_ready || die "Docker 守护进程不可用"
  docker network inspect "$FLEET_NETWORK" >/dev/null 2>&1 || docker network create "$FLEET_NETWORK" >/dev/null
  ensure_dirs
  write_caddyfile
  if ! compgen -G "$FLEET_CADDY_SITES/*.caddy" >/dev/null; then
    printf '# fleet workspace site files (managed by deploy-remote-fleet)\n' > "$FLEET_CADDY_SITES/00-placeholder.caddy"
  fi
  # 已经在跑、端口映射也没变：只 reload，不动容器（避免每次部署把所有人的 HTTPS 断一下）。
  if container_running "$CADDY_CONTAINER" \
     && docker port "$CADDY_CONTAINER" 80/tcp 2>/dev/null | grep -q ":${FLEET_HTTP_PORT}$" \
     && docker port "$CADDY_CONTAINER" 443/tcp 2>/dev/null | grep -q ":${FLEET_HTTPS_PORT}$"; then
    caddy_reload
    return 0
  fi
  if container_exists "$CADDY_CONTAINER"; then
    docker rm -f "$CADDY_CONTAINER" >/dev/null 2>&1 || true
  fi
  docker run -d --name "$CADDY_CONTAINER" --restart unless-stopped \
    --network "$FLEET_NETWORK" \
    -p "${FLEET_HTTP_PORT}:80" -p "${FLEET_HTTPS_PORT}:443" \
    -v "$FLEET_CADDY_DIR:/etc/caddy:ro" \
    -v "$FLEET_EDGE_ROOT:/sockets:ro" \
    -v "$CADDY_DATA_VOL:/data" \
    -v "$CADDY_CONFIG_VOL:/config" \
    --label omb.fleet=1 --label omb.fleet.role=edge \
    "$FLEET_CADDY_IMAGE" >/dev/null
  sleep 1
  container_running "$CADDY_CONTAINER" || die "Caddy 容器没有启动：docker logs $CADDY_CONTAINER"
}

caddy_reload() {
  container_running "$CADDY_CONTAINER" || die "Caddy 容器未运行（先 ./deploy.sh）"
  if ! docker exec "$CADDY_CONTAINER" caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
    docker exec "$CADDY_CONTAINER" caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile || true
    die "Caddyfile 校验失败（$FLEET_CADDY_DIR/Caddyfile 或 sites/*.caddy）"
  fi
  if ! docker exec "$CADDY_CONTAINER" caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
    docker logs --tail 20 "$CADDY_CONTAINER" 2>&1 || true
    die "Caddy reload 失败：docker logs $CADDY_CONTAINER"
  fi
}

# 写一个工作区的站点：running 走 Unix socket，其余状态给 503。
write_site() {
  local slug="$1" status="$2" host file message
  host="$(workspace_field "$slug" host)"
  [[ -n "$host" ]] || die "注册表里缺少 $slug 的 host"
  file="$FLEET_CADDY_SITES/$slug.caddy"
  if [[ "$status" == "running" ]]; then
    cat > "$file" <<EOF
# 由 deploy-remote-fleet 生成：$slug
$host {
	encode zstd gzip
	handle /hooks/* {
		reverse_proxy unix//sockets/$slug/hooks.sock
	}
	handle {
		reverse_proxy unix//sockets/$slug/http.sock {
			flush_interval -1
			header_up -Accept-Encoding
		}
	}
}
EOF
  else
    message="This workspace is not available."
    [[ "$status" == "suspended" ]] && message="This workspace is suspended."
    cat > "$file" <<EOF
# 由 deploy-remote-fleet 生成：$slug（$status）
$host {
	respond "$message" 503
}
EOF
  fi
  chmod 0644 "$file"
}

# ---- 工作区容器 ----------------------------------------------------------
# 每个工作区一个容器：只监听自己容器内的 127.0.0.1:8799（健康检查与 pair 用），
# 对外只经 /run/openmausbot 里的 Unix socket 由共享 Caddy 反代。
workspace_up() {
  local slug="$1" host mem uidgid duid envfile data dir args=()
  host="$(workspace_field "$slug" host)"
  [[ -n "$host" ]] || die "注册表里没有工作区 $slug"
  envfile="$FLEET_INSTANCES/$slug.env"
  [[ -f "$envfile" ]] || die "缺少实例环境文件 $envfile"
  docker_ready || die "Docker 守护进程不可用"
  docker network inspect "$FLEET_NETWORK" >/dev/null 2>&1 || docker network create "$FLEET_NETWORK" >/dev/null
  data="$FLEET_DATA_ROOT/$slug"
  dir="$FLEET_EDGE_ROOT/$slug"
  uidgid="$(image_uid_gid)"
  duid="${uidgid%%:*}"
  if [[ ! -d "$data" ]]; then
    install -d -m 0700 "$data"
  fi
  # 数据目录必须归镜像里的 maus；只有属主不对时才递归修正（避免每次启动都遍历大目录）。
  if [[ "$(stat -c %u "$data" 2>/dev/null || echo 0)" != "$duid" ]]; then
    chown -R "$uidgid" "$data"
  fi
  install -d -m 0755 "$dir"
  chown "$uidgid" "$dir" 2>/dev/null || true
  if container_exists "omb-$slug"; then
    # 先正常停止：服务在 SIGTERM 时会释放数据目录租约（openmausbot-server.lease）。
    if container_running "omb-$slug"; then
      docker stop -t 30 "omb-$slug" >/dev/null 2>&1 || true
    fi
    docker rm -f "omb-$slug" >/dev/null 2>&1 || true
  fi
  # 上一次若是被 SIGKILL（docker rm -f、宿主掉电、OOM），租约文件会挡住下一次启动
  # （DataDirLeaseError）。这个数据目录只挂给这一个容器，容器已删，留着的一定是残租约。
  rm -f "$data/.openmausbot/openmausbot-server.lease"
  args=(run -d --name "omb-$slug" --restart unless-stopped --init
    --shm-size "$FLEET_SHM_SIZE" --network "$FLEET_NETWORK"
    --label omb.fleet=1 --label "omb.fleet.slug=$slug" --label omb.fleet.role=workspace
    --env-file "$envfile"
    -e OMB_BIND_ADDRESS=127.0.0.1
    -e OMB_TUNNEL_SOCKET=/run/openmausbot/http.sock
    -e OMB_WEBHOOK_SOCKET=/run/openmausbot/hooks.sock
    -e "OMB_PUBLIC_URL=https://$host"
    -e "OMB_WEBHOOK_PUBLIC_URL=https://$host"
    -e "OMB_SERVER_NAME=$slug"
    -v "$data:/data"
    -v "$dir:/run/openmausbot")
  mem="$(workspace_field "$slug" memory || true)"
  if [[ -n "$mem" ]]; then
    args+=(--memory "$mem" --memory-swap "$mem")
  fi
  if [[ -f "$FLEET_CA_FILE" ]]; then
    args+=(-v "$FLEET_CA_FILE:/etc/openmausbot/caddy-local-ca.crt:ro"
           -e NODE_EXTRA_CA_CERTS=/etc/openmausbot/caddy-local-ca.crt)
  fi
  docker "${args[@]}" "$FLEET_IMAGE" >/dev/null
}

health_ok() {
  docker exec "omb-$1" curl -fsS --max-time 3 "http://127.0.0.1:$OMB_INTERNAL_PORT/api/health" >/dev/null 2>&1
}

wait_health() {
  local slug="$1" timeout="${2:-180}" start now
  start="$(date +%s)"
  while :; do
    health_ok "$slug" && return 0
    container_running "omb-$slug" || return 1
    now="$(date +%s)"
    (( now - start >= timeout )) && return 1
    sleep 2
  done
}

https_code() {
  local host="$1"
  curl --noproxy '*' -ksS --max-time 8 --resolve "$host:$FLEET_HTTPS_PORT:127.0.0.1" \
    -o /dev/null -w '%{http_code}' "https://$host:$FLEET_HTTPS_PORT/api/health" 2>/dev/null || true
}

wait_https() {
  local host="$1" timeout="${2:-60}" start now code
  start="$(date +%s)"
  while :; do
    code="$(https_code "$host")"
    [[ "$code" == "200" ]] && return 0
    now="$(date +%s)"
    (( now - start >= timeout )) && return 1
    sleep 2
  done
}

# Caddy 本地 CA：从 caddy 容器里取出根证书（内部 CA 在第一次签发证书时生成）。
extract_caddy_ca() {
  container_running "$CADDY_CONTAINER" || return 1
  if docker cp "$CADDY_CONTAINER:/data/caddy/pki/authorities/local/root.crt" "$FLEET_CA_FILE.tmp" >/dev/null 2>&1; then
    mv "$FLEET_CA_FILE.tmp" "$FLEET_CA_FILE"
    chmod 0644 "$FLEET_CA_FILE"
    return 0
  fi
  rm -f "$FLEET_CA_FILE.tmp"
  return 1
}

install_system_ca() {
  [[ -f "$FLEET_CA_FILE" ]] || return 1
  install -m 0644 "$FLEET_CA_FILE" /usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt
  update-ca-certificates >/dev/null 2>&1 || warn "update-ca-certificates 失败"
  return 0
}

workspace_has_ca_env() {
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "omb-$1" 2>/dev/null | grep -q '^NODE_EXTRA_CA_CERTS='
}

restart_running_workspaces() {
  local slug status
  while IFS= read -r slug; do
    [[ -n "$slug" ]] || continue
    status="$(workspace_field "$slug" status)"
    [[ "$status" == "running" ]] || continue
    say "  重建 $slug 以加载 CA/环境…"
    workspace_up "$slug" || warn "重建 $slug 失败；./logs.sh $slug"
  done < <(workspace_slugs)
}

workspace_count() { workspace_slugs | grep -c . || true; }

# ---- 镜像 ----------------------------------------------------------------
# pull（默认）：直接拉 FLEET_IMAGE
# npm：用本目录的 Dockerfile.npm 构建（node + openmausbot npm 包，约 300 MiB）
# source：用 FLEET_SOURCE_DIR 里的项目 Dockerfile 构建（需要足够内存，约 6 GiB）
fleet_build_mode() {
  if [[ -n "$FLEET_BUILD_MODE" ]]; then
    printf '%s' "$FLEET_BUILD_MODE"
  elif [[ "$FLEET_BUILD_FROM_SOURCE" == "1" ]]; then
    printf 'source'
  else
    printf 'pull'
  fi
}

build_image() {
  local mode args
  mode="$(fleet_build_mode)"
  case "$mode" in
    pull)
      docker pull "$FLEET_IMAGE"
      ;;
    npm)
      args=(-f "$DEPLOY_DIR/Dockerfile.npm" -t "$FLEET_IMAGE" --build-arg "OMB_VERSION=$FLEET_PACKAGE_VERSION")
      [[ -n "$FLEET_APT_MIRROR" ]] && args+=(--build-arg "APT_MIRROR=$FLEET_APT_MIRROR")
      [[ -n "$FLEET_NPM_REGISTRY" ]] && args+=(--build-arg "NPM_REGISTRY=$FLEET_NPM_REGISTRY")
      [[ -n "$FLEET_ENGINES" ]] && args+=(--build-arg "OMB_ENGINES=$FLEET_ENGINES")
      docker build "${args[@]}" "$DEPLOY_DIR"
      ;;
    source)
      [[ -f "$FLEET_SOURCE_DIR/Dockerfile" ]] || die "找不到源码：$FLEET_SOURCE_DIR"
      args=(build -t "$FLEET_IMAGE" -f "$FLEET_SOURCE_DIR/Dockerfile")
      [[ -n "$FLEET_ENGINES" ]] && args+=(--build-arg "ENGINES=$FLEET_ENGINES")
      docker "${args[@]}" "$FLEET_SOURCE_DIR"
      ;;
    *)
      die "未知的 FLEET_BUILD_MODE：$mode（可选 pull / npm / source）"
      ;;
  esac
}
