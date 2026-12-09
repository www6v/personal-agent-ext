#!/usr/bin/env bash
# 新建一个工作区：独立容器、独立数据目录、独立子域名，共用一套 Docker Caddy。
# 用法：sudo ./create.sh <slug> <admin-email> [选项]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

usage() {
  cat >&2 <<'USAGE'
用法：sudo ./create.sh <slug> <admin-email> [选项]

  slug        小写字母开头，只含 a-z 0-9 -，长度 2–31
  admin       管理员邮箱（第一个登录者；可再用 --admin 追加）

选项
  --admin EMAIL              追加管理员（可重复）
  --member EMAIL             初始成员（可重复；成员只能聊天与审批）
  --cap USD                  每月额度（写入 config.json 的 budgets.monthlyUsd）
  --memory 2G                容器内存上限（docker --memory）
  --brand FILE               品牌 JSON，复制到数据目录 brand.json
  --anthropic-key-file FILE  工作区专用 Anthropic key（写进首次生成的 config.json）
  --license-key KEY          写入实例 env 的 OMB_LICENSE_KEY（自托管 OSS 不需要）

示例：
  sudo ./create.sh acme boss@acme.com
  sudo ./create.sh acme boss@acme.com --member ops@acme.com --cap 20 --memory 2G
USAGE
}

# 首次启动前写入数据目录里的 config.json（与 openmausbot fleet create 生成的种子一致）。
write_seed_config() {
  local admins_csv="$1" members_csv="$2" cap="$3" keyfile="$4" out="$5"
  python3 - "$admins_csv" "$members_csv" "$cap" "$keyfile" "$out" <<'PY'
import json, os, sys
admins_csv, members_csv, cap, keyfile, out = sys.argv[1:6]

def emails(value):
    return [entry.strip().lower() for entry in value.replace(",", " ").split() if entry.strip()]

cfg = {"signIn": {"admins": emails(admins_csv), "members": emails(members_csv)}}
if cap.strip():
    try:
        amount = float(cap)
    except ValueError:
        sys.exit(f"--cap 需要数字：{cap}")
    if amount < 0:
        sys.exit("--cap 不能为负")
    cfg["budgets"] = {"monthlyUsd": amount}
if keyfile.strip():
    if not os.path.isfile(keyfile):
        sys.exit(f"找不到 Anthropic key 文件：{keyfile}")
    text = open(keyfile, encoding="utf-8").read()
    key = text.strip()
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("ANTHROPIC_API_KEY="):
            key = line.split("=", 1)[1].strip().strip('"').strip("'")
            break
    if not key:
        sys.exit(f"从 {keyfile} 读不到 Anthropic key")
    cfg["anthropic"] = {"key": key}
if not cfg["signIn"]["admins"]:
    sys.exit("至少需要一个管理员邮箱")
with open(out, "w", encoding="utf-8") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
os.chmod(out, 0o600)
PY
}

[[ $# -ge 2 ]] || { usage; exit 2; }
slug="$1"
admin="$2"
shift 2
[[ "$slug" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "slug 不合法：$slug（需匹配 ^[a-z][a-z0-9-]{1,30}$）"
[[ "$admin" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || die "管理员邮箱不合法：$admin"

admins=("$admin")
members=()
cap=""
memory=""
brand=""
keyfile=""
license="$FLEET_LICENSE_KEY"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --admin)  admins+=("$2"); shift 2 ;;
    --member) members+=("$2"); shift 2 ;;
    --cap)    cap="$2"; shift 2 ;;
    --memory) memory="$2"; shift 2 ;;
    --brand)  brand="$2"; shift 2 ;;
    --anthropic-key-file) keyfile="$2"; shift 2 ;;
    --license-key) license="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done
[[ -z "$memory" || "$memory" =~ ^[0-9]+[MGmg]$ ]] || die "--memory 只接受 512M / 2G 这样的值"
[[ -z "$brand" || -f "$brand" ]] || die "找不到品牌文件：$brand"

docker_ready || die "Docker 守护进程不可用"
registry_exists || die "还没有 fleet 注册表：先运行 sudo ./deploy.sh"
container_running "$CADDY_CONTAINER" || die "Caddy 容器未运行：先运行 sudo ./deploy.sh"
if [[ -n "$(workspace_field "$slug" slug || true)" ]]; then
  die "工作区 $slug 已在注册表里（./list.sh）"
fi
if container_exists "omb-$slug"; then
  die "已有同名容器 omb-$slug（docker ps -a）；先清理再重试"
fi

host="$slug.$FLEET_DOMAIN"
data="$FLEET_DATA_ROOT/$slug"
datadir="$data/.openmausbot"
if [[ -f "$datadir/config.json" ]]; then
  die "数据目录已存在：$datadir（保留数据请手工处理；彻底重来用 ./delete.sh $slug --yes）"
fi

uidgid="$(image_uid_gid)"
ensure_dirs

say "== 1/5 预留 $host =="
registry put "$slug" "$(python3 - "$slug" "$host" "$memory" <<'PY'
import datetime, json, sys
slug, host, memory = sys.argv[1:4]
print(json.dumps({
    "slug": slug,
    "host": host,
    "status": "provisioning",
    "createdAt": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
    "memory": memory,
}))
PY
)"

say ""
say "== 2/5 准备数据目录与登录名单 =="
install -d -m 0700 "$datadir"
write_seed_config "${admins[*]}" "${members[*]}" "$cap" "$keyfile" "$datadir/config.json"
if [[ -n "$brand" ]]; then
  install -m 0600 "$brand" "$datadir/brand.json"
  ok "品牌文件已复制：$datadir/brand.json"
fi
chown -R "$uidgid" "$data"
chmod 0700 "$data"
ok "数据目录：$data（属主 $uidgid，映射到容器 /data）"

say ""
say "== 3/5 写入实例环境 =="
envfile="$FLEET_INSTANCES/$slug.env"
{
  echo "OMB_DATA_DIR=/data/.openmausbot"
  echo "OMB_PORT=$OMB_INTERNAL_PORT"
  echo "OMB_WEBHOOK_PORT=$OMB_WEBHOOK_INTERNAL_PORT"
  echo "OMB_PUBLIC_URL=https://$host"
  if [[ -n "$license" ]]; then
    echo "OMB_LICENSE_KEY=$license"
  fi
  if [[ -n "$FLEET_SIGNIN_SMTP_URL" ]]; then
    case "$FLEET_SIGNIN_SMTP_URL" in *[[:space:]]*) die "FLEET_SIGNIN_SMTP_URL 不能包含空白" ;; esac
    echo "OMB_SIGNIN_SMTP_URL=$FLEET_SIGNIN_SMTP_URL"
    if [[ -n "$FLEET_SIGNIN_SMTP_FROM" ]]; then
      echo "OMB_SIGNIN_SMTP_FROM=$FLEET_SIGNIN_SMTP_FROM"
    fi
  fi
} > "$envfile"
chmod 0600 "$envfile"
ok "实例环境：$envfile"

say ""
say "== 4/5 启动容器 omb-$slug =="
workspace_up "$slug"
say "  等待 $slug 的 /api/health …"
if ! wait_health "$slug" 240; then
  registry set-status "$slug" error
  warn "工作区没有在 240 秒内健康起来。最近日志："
  docker logs --tail 60 "omb-$slug" 2>&1 || true
  die "创建失败；修好后可重试：sudo ./resume.sh $slug（或 ./delete.sh $slug --yes 重来）"
fi
ok "容器健康：omb-$slug"

say ""
say "== 5/5 发布站点 =="
write_site "$slug" running
caddy_reload
registry set-status "$slug" running
if wait_https "$host" 60; then
  ok "https://$host 正常"
else
  warn "https://$host 暂未应答（证书可能还在签发）；稍后用 ./status.sh 复查"
fi

say ""
ok "工作区 $slug 已创建。"
say "  地址      https://$host"
say "  管理员    ${admins[*]}"
[[ ${#members[@]} -gt 0 ]] && say "  成员      ${members[*]}"
say "  数据      $data"
say "  容器      omb-$slug"
say ""
say "首次登录：sudo ./pair.sh $slug   （一次性配对链接只打印在终端）"
if [[ -z "$FLEET_SIGNIN_SMTP_URL" ]]; then
  warn "未配置 SMTP：邮箱验证码不会发出，目前只能用配对链接登录。"
fi