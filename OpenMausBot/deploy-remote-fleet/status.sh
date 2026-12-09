#!/usr/bin/env bash
# 总览：工作区、容器、健康检查、HTTPS、Caddy、CA、磁盘。
# 用法：sudo ./status.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

say "== 工作区 =="
if ! registry_exists; then
  warn "还没有 fleet 注册表：$FLEET_REGISTRY（先 sudo ./deploy.sh）"
else
  printf '%-14s %-12s %-10s %-8s %-8s %s\n' "SLUG" "STATUS" "HEALTH" "HTTPS" "MEMORY" "HOST"
  while IFS= read -r slug; do
    [[ -n "$slug" ]] || continue
    host="$(workspace_field "$slug" host)"
    status="$(workspace_field "$slug" status)"
    memory="$(workspace_field "$slug" memory)"
    if health_ok "$slug"; then health="ok"; else health="down"; fi
    code="$(https_code "$host")"
    [[ -z "$code" ]] && code="000"
    printf '%-14s %-12s %-10s %-8s %-8s %s\n' "$slug" "$status" "$health" "$code" "${memory:--}" "$host"
  done < <(workspace_slugs)
fi

say ""
say "== 组件 =="
if container_running "$CADDY_CONTAINER"; then
  say "  边缘 Caddy        running（$CADDY_CONTAINER，$FLEET_HTTPS_PORT→443）"
else
  say "  边缘 Caddy        未运行（$CADDY_CONTAINER）"
fi
say "  证书模式          $(local_certs_enabled && echo '本地 CA（Caddy local_certs）' || echo '公共证书（ACME）')"
say "  网络              $(docker network inspect "$FLEET_NETWORK" >/dev/null 2>&1 && echo "$FLEET_NETWORK" || echo '缺失')"
if local_certs_enabled; then
  if [[ -f "$FLEET_CA_FILE" ]]; then
    fp="$(openssl x509 -in "$FLEET_CA_FILE" -noout -fingerprint -sha256 2>/dev/null | sed 's/^.*=//' || true)"
    say "  本地 CA           $FLEET_CA_FILE"
    [[ -n "$fp" ]] && say "  CA SHA256         $fp"
    if [[ -f /usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt ]]; then
      say "  系统信任          已安装（./trust-ca.sh --remove 可撤销）"
    else
      say "  系统信任          未安装（./trust-ca.sh）"
    fi
  else
    say "  本地 CA           尚未生成（还没有站点证书）"
  fi
else
  say "  本地 CA           未使用（公共证书模式）"
fi
say "  镜像              $FLEET_IMAGE"
say "  数据根目录        $FLEET_DATA_ROOT"
say "  socket 目录       $FLEET_EDGE_ROOT"
say "  磁盘              $(df -Ph / | awk 'NR==2{print $4" 可用 ("$5" 已用)"}')"

if container_running "$CADDY_CONTAINER"; then
  say ""
  say "== Caddy 最近日志 =="
  docker logs --tail 8 "$CADDY_CONTAINER" 2>&1 | tail -n 8 || true
fi