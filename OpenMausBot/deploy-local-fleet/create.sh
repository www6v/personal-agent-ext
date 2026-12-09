#!/usr/bin/env bash
# 新建一个工作区。
# 用法：sudo ./create.sh <slug> <admin-email> [fleet create 的额外参数]
#   例如：sudo ./create.sh acme boss@acme.com --member ops@acme.com --cap 20
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

if [[ $# -lt 2 ]]; then
  cat >&2 <<'USAGE'
用法：sudo ./create.sh <slug> <admin-email> [额外参数]

  slug        小写字母开头，只含 a-z 0-9 -，长度 2–31
  admin       管理员邮箱（第一个登录者）
  额外参数    --member EMAIL  --cap N  --memory 2G
              --brand <brand.json>  --chat-only  --anthropic-key-file <file>

示例：
  sudo ./create.sh acme boss@acme.com
  sudo ./create.sh acme boss@acme.com --member ops@acme.com --cap 20
USAGE
  exit 2
fi

slug="$1"
admin="$2"
shift 2
if [[ ! "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]]; then
  die "slug 不合法：$slug（需匹配 ^[a-z][a-z0-9-]{1,30}$）"
fi
if [[ ! "$admin" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
  die "管理员邮箱不合法：$admin"
fi

exec "$DEPLOY_DIR/fleet.sh" create "$slug" --admin "$admin" "$@"
