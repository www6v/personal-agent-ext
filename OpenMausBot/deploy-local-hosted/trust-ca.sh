#!/usr/bin/env bash
# 把本地 CA 装进系统信任库（Debian/Ubuntu）。仅影响本机。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
CA="$CERT_DIR/ca.crt"
[[ -s "$CA" ]] || die "找不到 $CA，请先运行 ./gen-certs.sh。"
command -v update-ca-certificates >/dev/null 2>&1 || die "只支持 Debian/Ubuntu 的 update-ca-certificates；其他发行版请手动导入 $CA。"
sudo install -m 0644 "$CA" /usr/local/share/ca-certificates/omb-local-hosted-ca.crt
sudo update-ca-certificates
ok "已信任本地 CA。Chrome/Firefox 可能仍需在浏览器设置里单独导入 $CA。"
