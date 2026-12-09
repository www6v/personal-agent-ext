#!/usr/bin/env bash
# 把 Caddy 的本地根 CA 加入系统信任库（curl/Node/系统浏览器可用）。
# 用法：sudo ./trust-ca.sh           安装
#       sudo ./trust-ca.sh --remove  撤销
#       sudo ./trust-ca.sh --quiet   安装且少输出
#
# 注意：Firefox/Chrome 有自己的证书库；必要时在浏览器里单独导入同一文件。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

DEST=/usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt
MODE=install
QUIET=0
for arg in "$@"; do
  case "$arg" in
    --remove) MODE=remove ;;
    --quiet)  QUIET=1 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) die "未知参数：$arg" ;;
  esac
done

if [[ "$MODE" == remove ]]; then
  if [[ -f "$DEST" ]]; then
    rm -f "$DEST"
    update-ca-certificates --fresh >/dev/null 2>&1 || update-ca-certificates >/dev/null 2>&1 || warn "update-ca-certificates 失败"
    ok "已从系统信任库移除 Caddy 本地 CA。"
  else
    say "系统信任库里没有 $DEST，无需撤销。"
  fi
  exit 0
fi

[[ -f "$CADDY_CA" ]] || die "找不到 Caddy 本地 CA：$CADDY_CA（先创建至少一个工作区并等待证书签发）"
install -m 0644 "$CADDY_CA" "$DEST"
update-ca-certificates >/dev/null 2>&1 || die "update-ca-certificates 失败"
if install_node_ca_bundle; then
  restart_running_workspaces
  (( QUIET == 0 )) && say "  工作区 Node 也已配置 NODE_EXTRA_CA_CERTS（已重启运行中的工作区）。"
else
  warn "未能给工作区 Node 配置 CA（未找到 $CADDY_CA）。"
fi
if (( QUIET == 0 )); then
  ok "已信任 Caddy 本地 CA。"
  say "  源文件  $CADDY_CA"
  say "  副本    $DEST"
  if command -v openssl >/dev/null 2>&1; then
    say "  SHA256  $(openssl x509 -in "$CADDY_CA" -noout -fingerprint -sha256 | sed 's/^.*=//')"
  fi
  say ""
  say "Chrome/Chromium 通常使用系统信任库；Firefox 可能需要在设置里单独导入 $CADDY_CA。"
fi
