#!/usr/bin/env bash
# 管理工作区成员。
# 用法：sudo ./users.sh <slug> add|remove <email> [--chat-only]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

if [[ $# -lt 3 ]]; then
  cat >&2 <<'USAGE'
用法：sudo ./users.sh <slug> add|remove <email> [--chat-only]

  add            允许该邮箱登录（首次登录成为成员）
  remove         移除该邮箱
  --chat-only    只允许聊天，不授予管理/终端能力

示例：sudo ./users.sh acme add ops@acme.com
USAGE
  exit 2
fi
exec "$DEPLOY_DIR/fleet.sh" users "$@"
