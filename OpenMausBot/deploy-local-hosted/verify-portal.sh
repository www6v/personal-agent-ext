#!/usr/bin/env bash
# 端到端自检 handoff v1：/connect → callback code → consume → check。
# 输出只含状态，不回显 code / grant / 密码。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
command -v python3 >/dev/null 2>&1 || die "需要 python3。"

PASSWORD="$(env_get PORTAL_PASSWORD '')"
EMAIL="$(env_get PORTAL_DEFAULT_EMAIL admin@example.test)"
[[ -n "$PASSWORD" ]] || die ".env 中 PORTAL_PASSWORD 为空。"

PUBLIC_URL="$PUBLIC_URL" PASSWORD="$PASSWORD" EMAIL="$EMAIL" WORKSPACE="$WORKSPACE" python3 - <<'PY'
import hashlib, http.client, json, os, secrets, ssl, sys, urllib.parse

base = os.environ["PUBLIC_URL"].rstrip("/")
u = urllib.parse.urlsplit(base)
ctx = ssl._create_unverified_context()

def call(method, path, body=None, ctype="application/json"):
    conn = http.client.HTTPSConnection(u.hostname, u.port or 443, context=ctx, timeout=10)
    headers = {"Content-Type": ctype}
    payload = body
    if isinstance(body, dict):
        payload = json.dumps(body).encode()
    elif isinstance(body, str):
        payload = body.encode()
    conn.request(method, path, body=payload, headers=headers)
    r = conn.getresponse()
    data = r.read()
    conn.close()
    return r.status, dict(r.getheaders()), data

def fail(msg):
    print("✗ " + msg)
    sys.exit(1)

state = secrets.token_urlsafe(32)
verifier = secrets.token_urlsafe(32)
challenge = hashlib.sha256(verifier.encode()).digest()
import base64
challenge = base64.urlsafe_b64encode(challenge).decode().rstrip("=")

form = urllib.parse.urlencode({
    "workspace": os.environ["WORKSPACE"],
    "state": state,
    "challenge": challenge,
    "password": os.environ["PASSWORD"],
    "email": os.environ["EMAIL"],
    "role": "admin",
})
status, headers, _ = call("POST", "/connect", form, "application/x-www-form-urlencoded")
if status != 302:
    fail(f"/connect POST 期望 302，实际 {status}")
loc = headers.get("Location", "")
q = urllib.parse.parse_qs(urllib.parse.urlsplit(loc).query)
code = (q.get("code") or [""])[0]
if not code or q.get("state", [""])[0] != state:
    fail("回调 Location 缺少 state/code")

status, _, data = call("POST", "/api/handoff/consume", {
    "workspace": os.environ["WORKSPACE"],
    "code": code,
    "verifier": verifier,
    "contractVersion": 1,
})
if status != 200:
    fail(f"consume 期望 200，实际 {status}")
grant = json.loads(data).get("grant", "")
if len(grant) != 43:
    fail("consume 返回的 grant 不是 43 字符")
print("✓ consume：200，grant 43 字符（已隐藏）")

status, _, data = call("POST", "/api/handoff/check", {
    "workspace": os.environ["WORKSPACE"],
    "grant": grant,
    "contractVersion": 1,
})
if status != 200:
    fail(f"check 期望 200，实际 {status}")
print("✓ check：200")
PY
ok "portal handoff v1 自检通过。"
