#!/usr/bin/env bash
# 为某个工作区生成一次性配对链接（在本机服务器上执行）。
# 用法：sudo ./pair.sh <slug> [--ttl 10m] [--chat-only]
#
# 链接由 openmausbot pair 直接打印在你的终端：本脚本不捕获、不落盘、不回显到日志。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

if [[ $# -lt 1 ]]; then
  die "用法：sudo ./pair.sh <slug> [--ttl 10m] [--chat-only]"
fi
slug="$1"
shift
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug"

port="$(workspace_field "$slug" port || true)"
host="$(workspace_field "$slug" host || true)"
status="$(workspace_field "$slug" status || true)"
[[ -n "$port" && -n "$host" ]] || die "注册表里没有工作区 $slug（先 ./list.sh）"
[[ "$status" == "running" ]] || die "工作区 $slug 状态是 $status；先 sudo ./resume.sh $slug"
if ! wait_http "http://127.0.0.1:$port/api/health" 5; then
  die "127.0.0.1:$port 无应答；先 sudo ./status.sh 或 sudo ./logs.sh $slug"
fi

home="$FLEET_HOMES/$slug"
data="$home/.openmausbot"
account="omb-$slug"
id "$account" >/dev/null 2>&1 || die "系统账号 $account 不存在"

say "为 $slug 生成一次性配对链接（只显示在本终端）："
# 不要从 /home/wangwei/... 启动工作区进程：omb-<slug> 未必能访问该目录。
cd "$home"
exec runuser -u "$account" -- env \
  HOME="$home" \
  USER="$account" \
  LOGNAME="$account" \
  PATH="/usr/local/bin:/usr/bin:/bin" \
  "$FLEET_NODE" "$FLEET_SCRIPT" pair \
    --port "$port" \
    --data-dir "$data" \
    --label "$slug" \
    --public-url "https://$host" \
    "$@"
