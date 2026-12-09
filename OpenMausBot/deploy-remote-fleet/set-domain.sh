#!/usr/bin/env bash
# 把整个 fleet 换到另一个域名（保留所有工作区、数据与登录态）。
# 用法：sudo ./set-domain.sh <new-domain>
#
# 会做：改写 .env / 注册表里每个工作区的 host / 实例 env 的 OMB_PUBLIC_URL /
#       每个工作区的 Caddy 站点 → 按新证书模式 reload Caddy → 重建运行中的工作区
#       → 健康检查。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

[[ $# -eq 1 ]] || die "用法：sudo ./set-domain.sh <new-domain>（例如 buytoken.chat）"
new="$1"
new="$(printf '%s' "$new" | tr 'A-Z' 'a-z')"
[[ "$new" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]] \
  || die "不是合法域名：$new（不要带 http://、端口或星号）"
registry_exists || die "还没有 fleet 注册表：先运行 sudo ./deploy.sh"
container_running "$CADDY_CONTAINER" || die "Caddy 容器未运行：先运行 sudo ./deploy.sh"
old="$(registry domain)"
if [[ "$old" == "$new" ]]; then
  say "fleet 已经是 $new，无需修改。"
  exit 0
fi

say "== 1/4 改写配置：$old → $new =="
env_set FLEET_DOMAIN "$new"
registry set-domain "$new" >/dev/null
ok ".env 与注册表已更新（$(registry domain)）"

say ""
say "== 2/4 改写实例 env 与站点 =="
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  host="$(workspace_field "$slug" host)"
  status="$(workspace_field "$slug" status)"
  envfile="$FLEET_INSTANCES/$slug.env"
  if [[ -f "$envfile" ]]; then
    sed -i "s|^OMB_PUBLIC_URL=.*|OMB_PUBLIC_URL=https://$host|" "$envfile"
    chmod 0600 "$envfile"
  fi
  write_site "$slug" "$status"
  ok "$slug → https://$host（$status）"
done < <(workspace_slugs)

say ""
say "== 3/4 按新证书模式 reload Caddy =="
caddy_up
ok "Caddy 已运行（$([[ "$(env_get FLEET_LOCAL_CERTS 1)" == 1 ]] && echo 本地 CA || echo 公共证书)）"

say ""
say "== 4/4 重建运行中的工作区并复查 =="
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  host="$(workspace_field "$slug" host)"
  status="$(workspace_field "$slug" status)"
  [[ "$status" == "running" ]] || { say "  $slug 状态是 $status，跳过重建。"; continue; }
  # 先等新域名的证书签发完成：否则工作区启动时的 Reach 自检会因为握手失败报 ✗。
  if wait_https "$host" 120; then
    say "  $host 证书就绪"
  else
    warn "$host 暂未应答（证书可能还在签发），继续重建容器"
  fi
  say "  重建 omb-$slug（$host）…"
  workspace_up "$slug"
  if wait_health "$slug" 240; then
    ok "$slug 容器健康"
  else
    warn "$slug 未健康：docker logs --tail 60 omb-$slug"
    continue
  fi
  if wait_https "$host" 120; then
    ok "https://$host 正常"
  else
    warn "https://$host 未应答；docker logs $CADDY_CONTAINER --tail 40"
  fi
done < <(workspace_slugs)

say ""
say "== 完成 =="
"$DEPLOY_DIR/list.sh" || true
say ""
say "工作区地址：https://<slug>.$new"
say "  请确认 DNS 泛解析 *.$new → $(detect_public_ipv4 || echo '本机公网 IP')"
if local_certs_enabled; then
  say "  本地 CA 模式：客户端仍需信任 $FLEET_CA_FILE（./trust-ca.sh --export ./）"
fi