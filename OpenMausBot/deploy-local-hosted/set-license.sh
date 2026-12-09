#!/usr/bin/env bash
# 安全写入/更新 OMB_LICENSE_KEY（不回显），并强制重建全部服务。
# 用法：
#   ./set-license.sh                 # 交互粘贴
#   ./set-license.sh /path/to/key     # 从文件读取
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
ensure_env

KEY=""
if (( $# > 0 )); then
  [[ -r "$1" ]] || die "读不到文件：$1"
  KEY="$(tr -d '\r\n' < "$1")"
else
  say "粘贴 OMB_LICENSE_KEY（omb1.…，输入不回显）："
  IFS= read -rs KEY
  say ""
fi
[[ -n "$KEY" ]] || die "key 为空，未修改。"
case "$KEY" in
  omb1.*.*) ;;
  *) die "格式不对：应为 omb1.<claims>.<signature>" ;;
esac

KEY="$KEY" ENV_FILE="$ENV_FILE" python3 - <<'PY'
import os, pathlib, re
env = pathlib.Path(os.environ["ENV_FILE"])
key = os.environ["KEY"]
lines = env.read_text(encoding="utf-8").splitlines()
out, done = [], False
for line in lines:
    if re.match(r"^\s*OMB_LICENSE_KEY\s*=", line):
        out.append("OMB_LICENSE_KEY=" + key)
        done = True
    else:
        out.append(line)
if not done:
    out.append("OMB_LICENSE_KEY=" + key)
env.write_text("\n".join(out) + "\n", encoding="utf-8")
PY
chmod 600 "$ENV_FILE"
ok "已写入 .env（key 未回显）。重建服务以让许可证生效…"

compose up -d --force-recreate --remove-orphans
if wait_health 180; then
  say "edition: $(edition_json)"
  code="$(hosted_health_code)"
  if [[ "$code" == "200" ]]; then
    ok "hosted 登录已就绪（/api/health/hosted = 200）。"
  else
    warn "hosted 仍未就绪（/api/health/hosted = $code）。"
    say "这通常意味着 key 未通过官方公钥验证、已过期、或缺少 admin entitlement。"
    say "日志：./logs.sh omb 200"
  fi
else
  die "服务未通过健康检查，请查看 ./logs.sh。"
fi
