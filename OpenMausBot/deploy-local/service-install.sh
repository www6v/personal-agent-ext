#!/usr/bin/env bash
# 安装为 systemd 用户服务：登录后自动启动，docker 守护进程启动后即可用。
# 卸载：./service-uninstall.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker

DOCKER_BIN="$(command -v docker)"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT="$UNIT_DIR/omb-local.service"
mkdir -p "$UNIT_DIR"

sed -e "s|@DEPLOY_DIR@|$DEPLOY_DIR|g" -e "s|@DOCKER_BIN@|$DOCKER_BIN|g" \
  "$DEPLOY_DIR/systemd/omb-local.service.in" > "$UNIT"

systemctl --user daemon-reload
systemctl --user enable --now omb-local.service
ok "已安装并启动：$UNIT"

if ! loginctl show-user "$USER" -p Linger 2>/dev/null | grep -q 'Linger=yes'; then
  warn "当前用户没有开启 linger：未登录时服务不会运行。"
  say "  开启方式（需要管理员）：sudo loginctl enable-linger $USER"
fi
say "查看状态：systemctl --user status omb-local"
