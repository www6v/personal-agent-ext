#!/usr/bin/env bash
# 卸载 Docker 版 fleet：删除容器、网络、Caddy 卷、站点与注册表。
# 默认保留工作区数据（/var/lib/openmausbot），必须加 --yes。
# 用法：sudo ./uninstall.sh --yes [--purge-data] [--purge-image] [--keep-caddy-data]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

has_yes=0
purge_data=0
purge_image=0
keep_caddy_data=0
for arg in "$@"; do
  case "$arg" in
    --yes) has_yes=1 ;;
    --purge-data) purge_data=1 ;;
    --purge-image) purge_image=1 ;;
    --keep-caddy-data) keep_caddy_data=1 ;;
    -h|--help) sed -n '2,4p' "$0"; exit 0 ;;
    *) die "未知参数：$arg" ;;
  esac
done
if (( has_yes == 0 )); then
  warn "卸载会删除所有容器、站点与注册表。确认后请加 --yes。"
  die "已拒绝：sudo ./uninstall.sh --yes"
fi

say "== 删除工作区容器 =="
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  if container_exists "omb-$slug"; then
    docker rm -f "omb-$slug" >/dev/null && ok "omb-$slug"
  fi
done < <(workspace_slugs)

if container_exists "$CADDY_CONTAINER"; then
  docker rm -f "$CADDY_CONTAINER" >/dev/null && ok "$CADDY_CONTAINER"
fi
docker network inspect "$FLEET_NETWORK" >/dev/null 2>&1 && docker network rm "$FLEET_NETWORK" >/dev/null && ok "网络 $FLEET_NETWORK"

if (( keep_caddy_data == 0 )); then
  docker volume rm "$CADDY_DATA_VOL" "$CADDY_CONFIG_VOL" >/dev/null 2>&1 && ok "Caddy 卷已删除"
else
  warn "保留了 Caddy 卷（证书数据）：$CADDY_DATA_VOL $CADDY_CONFIG_VOL"
fi

rm -f /usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt
update-ca-certificates --fresh >/dev/null 2>&1 || true
rm -rf "$FLEET_ETC" && ok "配置、注册表与站点已删除（$FLEET_ETC）"

if (( purge_data == 1 )); then
  rm -rf "$FLEET_DATA_ROOT" && ok "工作区数据已删除（$FLEET_DATA_ROOT，不可恢复）"
else
  warn "保留工作区数据：$FLEET_DATA_ROOT（彻底删除：sudo ./uninstall.sh --yes --purge-data）"
fi

if (( purge_image == 1 )); then
  docker image rm "$FLEET_IMAGE" >/dev/null 2>&1 && ok "镜像已删除：$FLEET_IMAGE" || warn "镜像删除失败（可能被其他容器使用）"
fi

ok "卸载完成。"