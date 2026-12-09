#!/usr/bin/env bash
# 为某个工作区生成一次性配对链接（在服务器上、于容器内执行）。
# 用法：sudo ./pair.sh <slug> [--ttl 24h] [--phone [ios|android]]
#
# 链接由 openmausbot pair 直接打印在终端：本脚本不捕获、不落盘、不进日志。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

if [[ $# -lt 1 ]]; then
  die "用法：sudo ./pair.sh <slug> [--ttl 24h] [--phone [ios|android]]"
fi
slug="$1"
shift
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"
registry_exists || die "还没有 fleet 注册表（先 ./deploy.sh）"
status="$(workspace_field "$slug" status)"
host="$(workspace_field "$slug" host)"
[[ -n "$host" ]] || die "注册表里没有工作区 $slug（./list.sh）"
[[ "$status" == "running" ]] || die "工作区 $slug 状态是 $status；先 sudo ./resume.sh $slug"
container_running "omb-$slug" || die "容器 omb-$slug 未运行；先 sudo ./resume.sh $slug"
health_ok "$slug" || die "容器内的 /api/health 无应答；先 sudo ./status.sh 或 sudo ./logs.sh $slug"

say "为 $slug 生成一次性配对链接（只显示在本终端）："
exec docker exec -u maus -i "omb-$slug" openmausbot pair \
  --label "$slug" \
  --data-dir /data/.openmausbot \
  --public-url "https://$host" \
  "$@"