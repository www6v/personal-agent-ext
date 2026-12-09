#!/usr/bin/env bash
# 部署前检查（不需要 root）：Docker、端口、DNS、磁盘、依赖、已有 fleet。
# 用法：./preflight.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

BLOCKERS=0
WARNINGS=0
block() { printf '\033[31m✗\033[0m %s\n' "$*"; BLOCKERS=$((BLOCKERS + 1)); }
warnp() { printf '\033[33m!\033[0m %s\n' "$*"; WARNINGS=$((WARNINGS + 1)); }
okp()   { printf '\033[32m✓\033[0m %s\n' "$*"; }

say "== 主机 =="
say "  用户            $(id -un) (uid=$(id -u))"
say "  内核            $(uname -srm)"
if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  say "  发行版          ${PRETTY_NAME:-$ID $VERSION_ID}"
fi
case "$(uname -m)" in
  x86_64|aarch64) okp "架构 $(uname -m)" ;;
  *) block "不支持的架构：$(uname -m)（官方镜像只有 amd64/arm64）" ;;
esac

say ""
say "== Docker =="
if command -v docker >/dev/null 2>&1; then
  okp "docker $(docker --version 2>/dev/null | sed 's/^Docker version //;s/,.*//')"
  if docker info >/dev/null 2>&1; then
    okp "Docker 守护进程可用"
  else
    block "Docker 守护进程不可用（未启动，或当前用户不在 docker 组；部署脚本用 sudo 运行）"
  fi
  if docker network inspect omb-fleet >/dev/null 2>&1; then
    warnp "已存在 Docker 网络 omb-fleet（可能已经部署过 fleet）"
  fi
  if docker inspect omb-fleet-caddy >/dev/null 2>&1; then
    warnp "已存在 Caddy 容器 omb-fleet-caddy（可能已经部署过 fleet）"
  fi
else
  block "未安装 docker"
fi

say ""
say "== 依赖 =="
for cmd in curl python3 openssl ss; do
  if command -v "$cmd" >/dev/null 2>&1; then okp "$cmd"; else warnp "缺少 $cmd"; fi
done

say ""
say "== 权限 =="
if [[ "$(id -u)" -eq 0 ]]; then
  okp "当前是 root"
elif sudo -n true 2>/dev/null; then
  okp "sudo 免密可用"
else
  warnp "sudo 需要密码；运行 ./deploy.sh 时终端会提示输入"
fi

say ""
say "== 端口 =="
port_busy() { ss -ltnH 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]$1$"; }
for port in "$FLEET_HTTP_PORT" "$FLEET_HTTPS_PORT"; do
  if port_busy "$port"; then
    if docker inspect omb-fleet-caddy >/dev/null 2>&1; then
      warnp "端口 $port 已被占用（若已是 omb-fleet-caddy 则正常）"
    else
      block "端口 $port 已被占用（Caddy 需要它）"
    fi
  else
    okp "端口 $port 空闲"
  fi
done

say ""
say "== DNS =="
public_ip="$(detect_public_ipv4 || true)"
say "  公网 IPv4       ${public_ip:-（探测失败）}"
resolve4() { getent ahostsv4 "$1" 2>/dev/null | awk 'NR==1{print $1}'; }
root_ip="$(resolve4 "$FLEET_DOMAIN" || true)"
ws_ip="$(resolve4 "${FLEET_WORKSPACE:-demo}.$FLEET_DOMAIN" || true)"
say "  $FLEET_DOMAIN -> ${root_ip:-（无 A 记录）}"
say "  ${FLEET_WORKSPACE:-demo}.$FLEET_DOMAIN -> ${ws_ip:-（无 A 记录）}"
case "$FLEET_DOMAIN" in
  lvh.me)
    if [[ "$ws_ip" == "127.0.0.1" ]]; then okp "lvh.me 解析到 127.0.0.1（仅本机可用）"; else warnp "lvh.me 未解析到 127.0.0.1"; fi
    ;;
  *.sslip.io)
    if [[ -z "$ws_ip" ]]; then
      block "sslip.io 解析失败（检查 DNS）"
    elif [[ -n "$public_ip" && "$ws_ip" != "$public_ip" ]]; then
      warnp "工作区子域解析到 $ws_ip，与本机公网 IP $public_ip 不一致"
    else
      okp "sslip.io 泛解析指向本机（$ws_ip），无需自己配置 DNS"
    fi
    ;;
  *)
    if [[ -z "$root_ip" || -z "$ws_ip" ]]; then
      block "缺少 DNS：请先加泛解析 *.$FLEET_DOMAIN -> 本机公网 IP"
    elif [[ "$root_ip" != "$ws_ip" ]]; then
      warnp "根域与工作区子域解析不一致；请确认泛解析"
    else
      okp "泛解析一致（$ws_ip）"
    fi
    ;;
esac
if local_certs_enabled; then
  say "  证书模式        本地 CA（FLEET_LOCAL_CERTS=1；首次访问需信任 CA）"
else
  say "  证书模式        公共证书（需要 80/443 从公网可达）"
fi
print_domain_hint

say ""
say "== 磁盘 =="
avail_gb="$(df -Pm / | awk 'NR==2{printf "%d", $4/1024}')"
say "  / 可用 ${avail_gb} GiB"
if (( avail_gb < 10 )); then
  warnp "磁盘不足 10 GiB：镜像约 3–5 GiB，工作区数据另算"
else
  okp "磁盘充足"
fi

say ""
say "== 镜像 =="
mode="$(fleet_build_mode)"
if docker image inspect "$FLEET_IMAGE" >/dev/null 2>&1; then
  okp "本机已有 $FLEET_IMAGE"
else
  case "$mode" in
    npm) okp "将用 Dockerfile.npm 构建：openmausbot@$FLEET_PACKAGE_VERSION（apt 镜像 ${FLEET_APT_MIRROR:-默认}；引擎：${FLEET_ENGINES:-无}）" ;;
    source) okp "将从源码构建：$FLEET_SOURCE_DIR（需要约 6 GiB 内存；引擎：${FLEET_ENGINES:-无}）" ;;
    *) warnp "将拉取 $FLEET_IMAGE（拉不动时可在 .env 设 FLEET_BUILD_MODE=npm 用 npm 包构建）" ;;
  esac
fi

say ""
say "== 将创建 =="
say "  Docker 网络       $FLEET_NETWORK"
say "  边缘容器          $CADDY_CONTAINER（$FLEET_CADDY_IMAGE，$FLEET_HTTPS_PORT→443）"
say "  注册表            $FLEET_REGISTRY"
say "  实例环境          $FLEET_INSTANCES/<slug>.env"
say "  Caddy 站点        $FLEET_CADDY_SITES/<slug>.caddy"
say "  工作区数据        $FLEET_DATA_ROOT/<slug> → 容器 /data"
say "  工作区 socket     $FLEET_EDGE_ROOT/<slug> → 容器 /run/openmausbot"
say "  工作区容器        omb-<slug>"

say ""
if (( BLOCKERS > 0 )); then
  die "预检发现 $BLOCKERS 个阻断项、$WARNINGS 个警告。请先处理阻断项。"
fi
ok "预检通过（$WARNINGS 个警告）。下一步：sudo ./deploy.sh"