#!/usr/bin/env bash
# 信任 / 撤销 / 导出 Caddy 本地 CA（只在 FLEET_LOCAL_CERTS=1 时有意义）。
# 用法：sudo ./trust-ca.sh            # 信任系统 + 让工作区容器加载 NODE_EXTRA_CA_CERTS
#       sudo ./trust-ca.sh --remove   # 撤销系统信任（工作区里的 CA 副本保留）
#       sudo ./trust-ca.sh --export DIR   # 把 root.crt 复制到 DIR（给客户端手动导入）
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

remove=0
export_dir=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --remove) remove=1; shift ;;
    --export) export_dir="${2:?--export 需要目录}"; shift 2 ;;
    -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done

if (( remove == 1 )); then
  rm -f /usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt
  update-ca-certificates --fresh >/dev/null 2>&1 || warn "update-ca-certificates 失败"
  ok "已撤销系统信任（$FLEET_CA_FILE 与工作区里的副本保留）。"
  exit 0
fi

if ! local_certs_enabled; then
  die "当前 .env 是公共证书模式（FLEET_LOCAL_CERTS=0），没有本地 CA 可信任。"
fi
container_running "$CADDY_CONTAINER" || die "Caddy 容器未运行：先运行 sudo ./deploy.sh"
if ! extract_caddy_ca; then
  die "还没找到 Caddy 本地 CA（$FLEET_CA_FILE）；先在浏览器访问一次站点，或 sudo ./status.sh 看 Caddy 日志。"
fi
install_system_ca || warn "update-ca-certificates 失败"
ok "Caddy 本地 CA 已加入系统信任库：$FLEET_CA_FILE"
fp="$(openssl x509 -in "$FLEET_CA_FILE" -noout -fingerprint -sha256 2>/dev/null | sed 's/^.*=//' || true)"
[[ -n "$fp" ]] && say "  SHA256 $fp"

if [[ -n "$export_dir" ]]; then
  install -d -m 0755 "$export_dir"
  install -m 0644 "$FLEET_CA_FILE" "$export_dir/openmausbot-fleet-local-ca.crt"
  ok "已导出：$export_dir/openmausbot-fleet-local-ca.crt"
fi

say ""
say "让运行中的工作区重新加载 NODE_EXTRA_CA_CERTS …"
restart_running_workspaces
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  [[ "$(workspace_field "$slug" status)" == "running" ]] || continue
  if wait_health "$slug" 90; then ok "$slug 健康"; else warn "$slug 未恢复：./logs.sh $slug"; fi
done < <(workspace_slugs)