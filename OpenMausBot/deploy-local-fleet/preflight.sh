#!/usr/bin/env bash
# 部署前检查（不需要 root）：系统、端口、DNS、磁盘、sudo、Node。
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
  case "${ID:-}" in
    ubuntu|debian) okp "Debian 系，apt 可用" ;;
    *) warnp "未在 Ubuntu/Debian 上验证；脚本使用 apt-get，其他发行版需手工安装 caddy/nftables" ;;
  esac
else
  warnp "没有 /etc/os-release"
fi

if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
  state="$(systemctl is-system-running 2>/dev/null || true)"
  case "$state" in
    running|degraded) okp "systemd 正在运行（$state）" ;;
    *) warnp "systemd 状态：${state:-unknown}" ;;
  esac
else
  block "没有运行 systemd；fleet 需要 systemd 模板单元"
fi

case "$(uname -m)" in
  x86_64)  okp "架构 x86_64" ;;
  aarch64) okp "架构 aarch64" ;;
  *) block "不支持的架构：$(uname -m)（官方 Node 发行版仅 x64/arm64）" ;;
esac

say ""
say "== 依赖 =="
for cmd in curl tar xz python3 ss; do
  if command -v "$cmd" >/dev/null 2>&1; then okp "$cmd"; else warnp "缺少 $cmd（deploy.sh 会安装）"; fi
done
if command -v nft >/dev/null 2>&1 || [[ -x /usr/sbin/nft ]]; then
  okp "nftables 已安装"
else
  warnp "未安装 nftables（deploy.sh 会安装；fleet 用它隔离工作区端口）"
fi
if command -v caddy >/dev/null 2>&1; then
  okp "Caddy 已安装：$(caddy version 2>/dev/null | head -n1)"
else
  warnp "未安装 Caddy（deploy.sh 会安装 Ubuntu 的 caddy 包）"
fi
if command -v useradd >/dev/null 2>&1; then okp "useradd"; else block "缺少 useradd（passwd 包）"; fi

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
for port in 80 443; do
  if port_busy "$port"; then
    block "端口 $port 已被占用（Caddy 需要它）"
  else
    okp "端口 $port 空闲"
  fi
done
first_port=8810
if [[ -f "$FLEET_REGISTRY" ]]; then
  first_port="$(python3 - "$FLEET_REGISTRY" <<'PY' 2>/dev/null || echo 8810
import json, sys
print(json.load(open(sys.argv[1], encoding="utf-8")).get("nextPort", 8810))
PY
)"
fi
if port_busy "$first_port"; then
  block "工作区端口 $first_port 已被占用"
else
  okp "工作区起始端口 $first_port 空闲"
fi

say ""
say "== DNS =="
resolve4() { getent ahostsv4 "$1" 2>/dev/null | awk 'NR==1{print $1}'; }
root_ip="$(resolve4 "$FLEET_DOMAIN" || true)"
ws_ip="$(resolve4 "${FLEET_WORKSPACE:-demo}.$FLEET_DOMAIN" || true)"
say "  $FLEET_DOMAIN -> ${root_ip:-（无 A 记录）}"
say "  ${FLEET_WORKSPACE:-demo}.$FLEET_DOMAIN -> ${ws_ip:-（无 A 记录）}"
if [[ "$FLEET_DOMAIN" == "lvh.me" ]]; then
  if [[ "$ws_ip" == "127.0.0.1" ]]; then
    okp "lvh.me 泛解析到 127.0.0.1（仅本机可用）"
  else
    warnp "lvh.me 未解析到 127.0.0.1；本机浏览器可能打不开"
  fi
else
  if [[ -z "$root_ip" || -z "$ws_ip" ]]; then
    block "缺少 DNS：请先加泛解析 *.${FLEET_DOMAIN} -> 本机公网 IP"
  elif [[ "$root_ip" != "$ws_ip" ]]; then
    warnp "根域与工作区子域解析不一致；请确认泛解析"
  else
    okp "泛解析一致（$ws_ip）"
  fi
fi

say ""
say "== 磁盘 =="
avail_mb="$(df -Pm / | awk 'NR==2{print $4}')"
say "  / 可用 ${avail_mb} MiB"
if (( avail_mb < 2048 )); then block "磁盘不足 2 GiB：Node + npm 包约需 1 GiB"; else okp "磁盘充足"; fi

say ""
say "== Node =="
if [[ -n "$FLEET_NODE_BIN" ]]; then
  major="$(node_major "$FLEET_NODE_BIN" || true)"
  if [[ "$major" == "24" ]]; then okp "FLEET_NODE_BIN=$FLEET_NODE_BIN (v$major)"; else block "FLEET_NODE_BIN 不是 Node 24：$FLEET_NODE_BIN"; fi
elif [[ -x "$FLEET_NODE" ]]; then
  major="$(node_major "$FLEET_NODE" || true)"
  if [[ "$major" == "24" ]]; then okp "$FLEET_NODE (v$major)"; else block "$FLEET_NODE 不是 Node 24"; fi
else
  local_node="$(find_local_node_source || true)"
  if [[ -n "$local_node" ]]; then
    okp "将复制本机 Node 24：$local_node"
  else
    warnp "将下载 Node v$FLEET_NODE_VERSION 到 $FLEET_NODE_DIR"
  fi
fi
if command -v node >/dev/null 2>&1; then
  current_node="$(command -v node)"
  say "  当前 PATH 中的 node：$current_node ($(node -v 2>/dev/null || true))"
  if [[ "$current_node" == /home/* || "$current_node" == /root/* ]]; then
    warnp "该 Node 在 /home 或 /root 下，fleet 单元（ProtectHome=yes）读不到；部署会另装到 $FLEET_NODE_DIR"
  fi
fi

say ""
say "== 将创建 =="
say "  $FLEET_ETC/fleet.json                  工作区注册表"
say "  $FLEET_INSTANCES/<slug>.env            每个工作区的环境"
say "  /etc/systemd/system/openmausbot@.service"
say "  /etc/caddy/omb.d/<slug>.caddy          Caddy 站点"
say "  /var/lib/openmausbot/<slug>             每个工作区的私有 home"
say "  $FLEET_NODE_DIR                         fleet 使用的 Node"
say "  /usr/local/lib/node_modules/openmausbot npm 全局包"
print_domain_hint

say ""
if (( BLOCKERS > 0 )); then
  die "预检发现 $BLOCKERS 个阻断项、$WARNINGS 个警告。请先处理阻断项。"
fi
ok "预检通过（$WARNINGS 个警告）。下一步：sudo ./deploy.sh"
