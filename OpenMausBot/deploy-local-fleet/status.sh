#!/usr/bin/env bash
# 总览：工作区、服务状态、回环与 HTTPS 健康检查、Caddy、隔离规则、证书。
# 用法：sudo ./status.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

http_code() { local code; code="$(curl --noproxy '*' -ksS --max-time 8 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || true)"; printf '%s' "${code:-000}"; }

say "== 工作区 =="
if ! registry_exists; then
  warn "还没有 fleet 注册表：$FLEET_REGISTRY（先 sudo ./deploy.sh）"
else
  fleet_cli list || true
fi

say ""
say "== 健康 =="
printf '%-16s %-6s %-10s %-10s %-8s\n' "SLUG" "PORT" "LOOPBACK" "HTTPS" "UNIT"
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  port="$(workspace_field "$slug" port || true)"
  host="$(workspace_field "$slug" host || true)"
  lb="$(http_code "http://127.0.0.1:$port/api/health")"
  web="$(http_code "https://$host/api/health")"
  unit="$(systemctl is-active "openmausbot@$slug.service" 2>/dev/null || true)"
  printf '%-16s %-6s %-10s %-10s %-8s\n' "$slug" "$port" "$lb" "$web" "$unit"
done < <(workspace_slugs)

say ""
say "== Claude 端点 =="
claude_rows=0
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  envfile="$FLEET_INSTANCES/$slug.env"
  [[ -f "$envfile" ]] || continue
  base="$(sed -n 's/^ANTHROPIC_BASE_URL=//p' "$envfile" | tail -n1)"
  [[ -n "$base" ]] || continue
  claude_rows=$((claude_rows + 1))
  reach="?"
  if command -v curl >/dev/null 2>&1; then
    code="$(runuser -u "omb-$slug" -- curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "$base/" 2>/dev/null || true)"
    [[ -n "$code" && "$code" != 000 ]] && reach="可达 (HTTP $code)" || reach="不可达"
  fi
  printf '  %-12s %-32s %s\n' "$slug" "$base" "$reach"
done < <(workspace_slugs)
(( claude_rows > 0 )) || say "  （未配置：sudo ./use-local-claude.sh <slug>）"

say ""
say "== 组件 =="
say "  caddy              $(systemctl is-active caddy 2>/dev/null || true) $([[ -f "$CADDYFILE" ]] && grep -q 'local_certs' "$CADDYFILE" && echo '(local_certs)' || true)"
say "  openmausbot-fence  $(systemctl is-active openmausbot-fence.service 2>/dev/null || true)"
say "  openmausbot-fleet  $(systemctl is-active openmausbot-fleet.service 2>/dev/null || true)"
if command -v nft >/dev/null 2>&1; then
  rules="$(nft list table inet openmausbot 2>/dev/null | grep -cE 'tcp dport' || true)"
  say "  隔离规则          ${rules:-0} 条（nft）"
fi
if [[ -f "$(node_ca_bundle)" ]]; then
  say "  Node CA          已配置（NODE_EXTRA_CA_CERTS）"
else
  say "  Node CA          未配置（./trust-ca.sh 可修复）"
fi
if [[ -f "$CADDY_CA" ]]; then
  fp="$(openssl x509 -in "$CADDY_CA" -noout -fingerprint -sha256 2>/dev/null | sed 's/^.*=//' || true)"
  say "  本地 CA           $CADDY_CA"
  [[ -n "$fp" ]] && say "  CA SHA256         $fp"
  if [[ -f /usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt ]]; then
    say "  系统信任          已安装（./trust-ca.sh --remove 可撤销）"
  else
    say "  系统信任          未安装（./trust-ca.sh）"
  fi
else
  say "  本地 CA           尚未生成（还没有站点证书）"
fi
say "  Node              $FLEET_NODE ($("$FLEET_NODE" -v 2>/dev/null || echo missing))"
say "  磁盘              $(df -Ph / | awk 'NR==2{print $4" 可用 ("$5" 已用)"}')"
