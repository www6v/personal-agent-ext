#!/usr/bin/env bash
# 卸载 fleet。默认只停服务并移除 systemd/Caddy 配置，保留账号、数据和 /etc/openmausbot。
# 用法：sudo ./uninstall.sh --yes
#       sudo ./uninstall.sh --yes --purge           # 连注册表、实例 env、审计日志一起删
#       sudo ./uninstall.sh --yes --purge-data      # 删除所有工作区账号与 /var/lib/openmausbot
#       sudo ./uninstall.sh --yes --purge-package   # npm 卸载 openmausbot
#       sudo ./uninstall.sh --yes --purge-node      # 删除 /opt/openmausbot/node
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

YES=0
PURGE=0
PURGE_DATA=0
PURGE_PACKAGE=0
PURGE_NODE=0
for arg in "$@"; do
  case "$arg" in
    --yes) YES=1 ;;
    --purge) PURGE=1 ;;
    --purge-data) PURGE_DATA=1 ;;
    --purge-package) PURGE_PACKAGE=1 ;;
    --purge-node) PURGE_NODE=1 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) die "未知参数：$arg" ;;
  esac
done

slugs=()
while IFS= read -r slug; do [[ -n "$slug" ]] && slugs+=("$slug"); done < <(workspace_slugs)

say "将执行："
say "  停止并禁用 ${#slugs[@]} 个工作区单元"
say "  删除 /etc/caddy/omb.d/*.caddy 站点文件，恢复部署前的 Caddyfile 备份"
say "  删除 openmausbot@.service、openmausbot-fence.service、openmausbot-fleet.service、fence.nft"
if (( PURGE )); then say "  --purge：删除 /etc/openmausbot 与审计日志"; fi
if (( PURGE_DATA )); then say "  --purge-data：删除工作区账号与 /var/lib/openmausbot（不可恢复）"; fi
if (( PURGE_PACKAGE )); then say "  --purge-package：npm 卸载 openmausbot"; fi
if (( PURGE_NODE )); then say "  --purge-node：删除 $FLEET_NODE_DIR"; fi
if (( YES == 0 )); then
  say ""
  die "未加 --yes，未做任何改动。确认后运行：sudo ./uninstall.sh --yes"
fi

for slug in "${slugs[@]}"; do
  say "停止 openmausbot@$slug.service"
  systemctl disable --now "openmausbot@$slug.service" >/dev/null 2>&1 || true
  rm -f "$CADDY_OMB_DIR/$slug.caddy"
done

for unit in openmausbot-fence.service openmausbot-fleet.service; do
  systemctl disable --now "$unit" >/dev/null 2>&1 || true
done

rm -f /etc/systemd/system/openmausbot@.service \
      /etc/systemd/system/openmausbot-fence.service \
      /etc/systemd/system/openmausbot-fleet.service
rm -f /etc/systemd/system/openmausbot@.service.d/10-local-ca.conf
rmdir /etc/systemd/system/openmausbot@.service.d 2>/dev/null || true
rm -f "$FLEET_ETC/fence.nft"
rm -f "$CADDY_OMB_DIR/00-placeholder.caddy"
rmdir "$CADDY_OMB_DIR" 2>/dev/null || true

# Caddyfile：恢复 deploy.sh 留下的备份，并确保不再引用已删除的 omb.d。
latest_backup="$(ls -1t "$CADDYFILE".omb-bak-* 2>/dev/null | head -n1 || true)"
if [[ -n "$latest_backup" ]]; then
  cp -a "$latest_backup" "$CADDYFILE"
  say "已恢复 Caddyfile：$latest_backup"
fi
python3 - "$CADDYFILE" <<'PYSTRIP' || true
import sys
path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as fh:
        lines = fh.readlines()
except FileNotFoundError:
    raise SystemExit(0)
kept = [line for line in lines if line.strip() != "import /etc/caddy/omb.d/*.caddy"]
with open(path, "w", encoding="utf-8") as fh:
    fh.writelines(kept)
PYSTRIP
if [[ ! -f "$CADDYFILE" ]] || ! caddy validate --config "$CADDYFILE" --adapter caddyfile >/dev/null 2>&1; then
  [[ -f "$CADDYFILE" ]] && cp -a "$CADDYFILE" "$CADDYFILE.omb-uninstall-$(date +%s)"
  cat > "$CADDYFILE" <<'CADDYFALLBACK'
# Restored by openmausbot fleet uninstall.
{
	# no fleet sites remain
}

:80 {
	root * /usr/share/caddy
	file_server
}
CADDYFALLBACK
  warn "原 Caddyfile 不再有效；已写入最小 HTTP 站点。旧文件已另存为 .omb-uninstall-*。"
fi
systemctl daemon-reload
systemctl reset-failed 2>/dev/null || true
if caddy validate --config "$CADDYFILE" --adapter caddyfile >/dev/null 2>&1; then
  systemctl reload caddy >/dev/null 2>&1 || systemctl restart caddy >/dev/null 2>&1 || warn "Caddy 重载失败"
  ok "Caddy 已重载。"
else
  warn "Caddyfile 校验失败，未重载 Caddy：$CADDYFILE"
fi

if (( PURGE_DATA )); then
  for slug in "${slugs[@]}"; do
    account="omb-$slug"
    say "删除 $account 与 $FLEET_HOMES/$slug"
    systemctl stop "openmausbot@$slug.service" >/dev/null 2>&1 || true
    rm -rf "${FLEET_HOMES:?}/$slug"
    if id "$account" >/dev/null 2>&1; then
      userdel -f "$account" 2>/dev/null || warn "userdel $account 失败（可能有残留进程）"
    fi
  done
  rmdir "$FLEET_HOMES" 2>/dev/null || true
  ok "工作区数据已删除。"
fi

if (( PURGE )); then
  rm -rf "$FLEET_ETC"
  rm -f /var/log/openmausbot/fleet.jsonl
  rmdir /var/log/openmausbot 2>/dev/null || true
  rmdir /run/openmausbot 2>/dev/null || true
  ok "fleet 注册表与实例配置已删除。"
fi

if (( PURGE_PACKAGE )); then
  NPM_JS="$FLEET_NODE_DIR/lib/node_modules/npm/bin/npm-cli.js"
  if [[ -f "$NPM_JS" && -x "$FLEET_NODE" ]]; then
    HOME=/root "$FLEET_NODE" "$NPM_JS" uninstall -g --prefix /usr/local openmausbot >/dev/null 2>&1 || warn "npm 卸载失败"
    ok "openmausbot 包已卸载。"
  else
    warn "找不到 Node/npm，跳过包卸载。"
  fi
fi

if (( PURGE_NODE )); then
  for name in node npm npx; do
    link="/usr/local/bin/$name"
    if [[ -L "$link" ]]; then
      target="$(readlink -f "$link" || true)"
      case "$target" in
        "$FLEET_NODE_DIR"/*) rm -f "$link" ;;
      esac
    fi
  done
  rm -rf "$FLEET_NODE_DIR"
  rmdir /opt/openmausbot 2>/dev/null || true
  ok "fleet 专用 Node 已删除。"
fi

say ""
ok "卸载流程完成。"
say "  保留：Caddy 本体、Caddy 站点证书数据、/var/lib/openmausbot（除非 --purge-data）"
say "  保留：$FLEET_ETC（除非 --purge）"
