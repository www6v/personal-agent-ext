#!/usr/bin/env bash
# 移除 systemd 用户服务（不动容器和数据）。之后可用 ./stop.sh 停容器。
set -euo pipefail
UNIT="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/omb-local.service"
systemctl --user disable --now omb-local.service 2>/dev/null || true
rm -f "$UNIT"
systemctl --user daemon-reload
ok "已移除 systemd 用户服务。"
