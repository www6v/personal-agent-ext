#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker

say "== 容器 =="
compose ps || true

say ""
say "== 端到端 =="
health="$(curl -k -s --max-time 5 "$PUBLIC_URL/api/health" 2>/dev/null || true)"
say "GET /api/health            ${health:-无响应}"
say "GET /api/edition           $(edition_json)"
say "GET /api/health/hosted     HTTP $(hosted_health_code)"
say "GET /healthz (portal)      HTTP $(curl -k -s -o /dev/null -w '%{http_code}' --max-time 5 "$PUBLIC_URL/healthz" 2>/dev/null || true)"

say ""
say "== 配置 =="
say "工作区        $WORKSPACE"
say "公开地址      $PUBLIC_URL"
say "数据目录      $DATA_DIR"
key="$(env_get OMB_LICENSE_KEY '')"
if [[ -n "$key" ]]; then say "许可证        已配置（$(printf '%s' "$key" | wc -c) 字节，不回显）"; else say "许可证        （空）"; fi
if [[ -s "$CERT_DIR/portal.crt" ]]; then
  say "证书到期      $(openssl x509 -enddate -noout -in "$CERT_DIR/portal.crt" 2>/dev/null | cut -d= -f2-)"
fi
say "CA 证书       $CERT_DIR/ca.crt（浏览器/客户端信任它可消除告警）"

if [[ "$(hosted_health_code)" != "200" ]]; then
  print_license_help
fi
