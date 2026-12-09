#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
say "这是托管工作区（hosted workspace），配对码/配对链接已关闭。"
say "请用浏览器打开 $PUBLIC_URL/ ，通过本地身份门户登录。"
say "管理员与成员都由 portal 的 /connect 表单签发。"
