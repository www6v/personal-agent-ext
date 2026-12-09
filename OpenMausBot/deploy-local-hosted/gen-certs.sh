#!/usr/bin/env bash
# 生成本地 CA 和 localhost 证书；已存在则跳过。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

mkdir -p "$CERT_DIR"
if [[ -s "$CERT_DIR/ca.crt" && -s "$CERT_DIR/portal.crt" && -s "$CERT_DIR/portal.key" ]]; then
  say "证书已存在：$CERT_DIR"
  exit 0
fi
command -v openssl >/dev/null 2>&1 || die "未找到 openssl。"

cd "$CERT_DIR"
umask 077
openssl genrsa -out ca.key 2048 >/dev/null 2>&1
openssl req -x509 -new -nodes -key ca.key -sha256 -days 3650 -out ca.crt \
  -subj "/CN=OMB Local Hosted Dev CA" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" >/dev/null 2>&1

openssl genrsa -out portal.key 2048 >/dev/null 2>&1
openssl req -new -key portal.key -out portal.csr -subj "/CN=localhost" >/dev/null 2>&1
cat > portal.ext <<'EXT'
subjectAltName=DNS:localhost,IP:127.0.0.1
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
EXT
openssl x509 -req -in portal.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out portal.crt -days 825 -sha256 -extfile portal.ext >/dev/null 2>&1
cat portal.crt ca.crt > portal.fullchain.crt
rm -f portal.csr portal.ext ca.srl
chmod 644 ca.crt portal.crt portal.fullchain.crt
chmod 600 ca.key portal.key
ok "已生成证书：$CERT_DIR/portal.fullchain.crt（本地 CA：$CERT_DIR/ca.crt）"
