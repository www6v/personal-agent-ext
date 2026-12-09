#!/usr/bin/env bash
# 打印容器状态、健康检查、端口与数据卷占用。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
say "== 容器 =="
compose ps
say ""
say "== 健康检查 =="
if body="$(curl -fsS --max-time 3 "$LOCAL_URL/api/health" 2>/dev/null)"; then
  ok "HTTP 200：$body"
else
  warn "无法访问 $LOCAL_URL/api/health"
fi
say ""
say "== 访问地址 =="
say "  本机：$LOCAL_URL"
say "  公开：$PUBLIC_URL"
say "  端口：${BIND_ADDRESS}:${HTTP_PORT} -> 容器 80（Caddy）-> 服务器 8799"
say ""
say "== 数据卷 =="
docker volume inspect "$DATA_VOLUME" --format '{{.Name}}  {{.Mountpoint}}' 2>/dev/null || warn "数据卷 $DATA_VOLUME 不存在"
