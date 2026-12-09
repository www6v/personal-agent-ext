#!/usr/bin/env bash
# 在服务器容器里生成一次配对链接/二维码。参数透传给 openmausbot pair（例如 --phone）。
# 输出里的链接粘贴到桌面端「＋ → 连接另一台电脑」，或手机扫码。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
TTY_FLAG=()
[[ -t 0 && -t 1 ]] || TTY_FLAG=(-T)
compose exec "${TTY_FLAG[@]}" omb openmausbot pair "$@"
