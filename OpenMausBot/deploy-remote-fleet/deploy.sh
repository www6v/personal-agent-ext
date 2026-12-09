#!/usr/bin/env bash
# 一键部署 Docker 版 fleet：
#   检查 Docker → 准备镜像 → 共享边缘 Caddy → fleet 注册表 → 首个工作区 → 健康检查与本地 CA。
# 用法：sudo ./deploy.sh [--pull] [--no-workspace] [--no-trust-ca]   （--pull：强制刷新镜像）
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# ensure_env 可能刚创建 .env；重新读取一次配置。
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

FORCE_PULL=0
CREATE_WORKSPACE=1
TRUST_CA="$FLEET_TRUST_CA"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pull) FORCE_PULL=1; shift ;;
    --skip-engines) shift ;;
    --no-workspace) CREATE_WORKSPACE=0; shift ;;
    --no-trust-ca)  TRUST_CA=0; shift ;;
    -h|--help) sed -n '2,4p' "$0"; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done

say "== 1/6 检查主机与 Docker =="
for cmd in docker curl python3 openssl ss; do
  command -v "$cmd" >/dev/null 2>&1 || die "缺少 $cmd（先安装）"
done
docker_ready || die "Docker 守护进程不可用：systemctl status docker"
case "$(uname -m)" in
  x86_64|aarch64) ok "架构 $(uname -m)" ;;
  *) die "不支持的架构：$(uname -m)" ;;
esac
ok "Docker server $(docker version --format '{{.Server.Version}}' 2>/dev/null || true)"

say ""
say "== 2/6 准备镜像 =="
mode="$(fleet_build_mode)"
if (( FORCE_PULL == 0 )) && docker image inspect "$FLEET_IMAGE" >/dev/null 2>&1; then
  ok "本机已有镜像：$FLEET_IMAGE（--pull 强制刷新；升级用 ./upgrade.sh）"
else
  say "  镜像来源：$mode（$FLEET_IMAGE）"
  build_image
fi
docker image inspect "$FLEET_IMAGE" >/dev/null 2>&1 || die "镜像不可用：$FLEET_IMAGE"
ok "镜像：$FLEET_IMAGE（工作区用户 $(image_uid_gid)）"
if ! docker image inspect "$FLEET_CADDY_IMAGE" >/dev/null 2>&1; then
  say "  拉取边缘 Caddy：$FLEET_CADDY_IMAGE"
  docker pull "$FLEET_CADDY_IMAGE"
fi

say ""
say "== 3/6 目录、域名与边缘 Caddy =="
if [[ -z "$(env_get FLEET_DOMAIN '')" ]]; then
  env_set FLEET_DOMAIN "$FLEET_DOMAIN"
  ok "FLEET_DOMAIN 自动设为 $FLEET_DOMAIN（已写回 .env；换成自己的域名后重跑本脚本即可）"
fi
ensure_dirs
caddy_up
ok "Caddy 已运行：$CADDY_CONTAINER（$([[ "$(env_get FLEET_LOCAL_CERTS 1)" == 1 ]] && echo 本地 CA || echo 公共证书)；HTTP $FLEET_HTTP_PORT → 80，HTTPS $FLEET_HTTPS_PORT → 443）"

say ""
say "== 4/6 初始化 fleet 注册表 =="
registry init "$FLEET_DOMAIN" >/dev/null
ok "注册表：$FLEET_REGISTRY（domain=$(registry domain)）"

say ""
say "== 5/6 创建工作区 =="
if (( CREATE_WORKSPACE == 0 )); then
  say "已按 --no-workspace 跳过。"
elif [[ "$FLEET_CREATE_WORKSPACE" != "1" ]]; then
  say "FLEET_CREATE_WORKSPACE=$FLEET_CREATE_WORKSPACE，跳过。"
elif [[ -z "$FLEET_ADMIN" ]]; then
  warn "FLEET_ADMIN 为空，跳过创建工作区。"
  say "  之后运行：sudo ./create.sh <slug> <admin-email>"
elif [[ -n "$(workspace_field "$FLEET_WORKSPACE" slug || true)" ]]; then
  ok "工作区 $FLEET_WORKSPACE 已存在，跳过创建。"
else
  cargs=("$FLEET_WORKSPACE")
  IFS=',' read -r -a admin_list <<< "$FLEET_ADMIN"
  cargs+=("$(printf '%s' "${admin_list[0]}" | tr -d '[:space:]')")
  for ((i = 1; i < ${#admin_list[@]}; i++)); do
    extra="$(printf '%s' "${admin_list[$i]}" | tr -d '[:space:]')"
    [[ -n "$extra" ]] && cargs+=(--admin "$extra")
  done
  IFS=',' read -r -a member_list <<< "$FLEET_MEMBERS"
  for member in "${member_list[@]}"; do
    member="$(printf '%s' "$member" | tr -d '[:space:]')"
    [[ -n "$member" ]] && cargs+=(--member "$member")
  done
  [[ -n "$FLEET_CAP" ]] && cargs+=(--cap "$FLEET_CAP")
  [[ -n "$FLEET_MEMORY" ]] && cargs+=(--memory "$FLEET_MEMORY")
  [[ -n "$FLEET_BRAND_FILE" ]] && cargs+=(--brand "$FLEET_BRAND_FILE")
  "$DEPLOY_DIR/create.sh" "${cargs[@]}"
fi

say ""
say "== 6/6 健康检查 =="
verified=0
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  host="$(workspace_field "$slug" host)"
  status="$(workspace_field "$slug" status)"
  [[ "$status" == "running" ]] || { warn "$slug 状态是 $status，跳过健康检查"; continue; }
  if wait_health "$slug" 90; then
    ok "$slug 容器健康"
  else
    warn "$slug /api/health 超时；docker logs --tail 40 omb-$slug"
    continue
  fi
  if wait_https "$host" 90; then
    ok "https://$host 正常"
    verified=$((verified + 1))
  else
    warn "https://$host 未应答；docker logs $CADDY_CONTAINER"
  fi
done < <(workspace_slugs)

if local_certs_enabled; then
  say ""
  say "== Caddy 本地 CA =="
  if extract_caddy_ca; then
    if (( TRUST_CA == 1 )); then
      if install_system_ca; then ok "Caddy 本地 CA 已加入系统信任库。"; fi
    fi
    ok "本地 CA：$FLEET_CA_FILE"
    need_restart=0
    while IFS= read -r slug; do
      [[ -n "$slug" ]] || continue
      [[ "$(workspace_field "$slug" status)" == "running" ]] || continue
      workspace_has_ca_env "$slug" || need_restart=1
    done < <(workspace_slugs)
    if (( need_restart == 1 )); then
      restart_running_workspaces
      say "  重建后复查健康状态…"
      while IFS= read -r slug; do
        [[ -n "$slug" ]] || continue
        host="$(workspace_field "$slug" host)"
        [[ "$(workspace_field "$slug" status)" == "running" ]] || continue
        if wait_health "$slug" 90; then
          ok "$slug 容器健康（已加载 NODE_EXTRA_CA_CERTS）"
        else
          warn "$slug 未恢复：docker logs --tail 60 omb-$slug"
        fi
        if wait_https "$host" 60; then
          ok "https://$host 仍正常"
        else
          warn "https://$host 未应答"
        fi
      done < <(workspace_slugs)
    else
      say "  各工作区已加载本地 CA，无需重建。"
    fi
  else
    warn "还没找到 Caddy 本地 CA；站点出证书后运行 sudo ./trust-ca.sh"
  fi
fi

say ""
say "== 部署完成 =="
say "  注册表        $FLEET_REGISTRY"
say "  数据根目录    $FLEET_DATA_ROOT/<slug>（容器 /data）"
say "  socket 目录   $FLEET_EDGE_ROOT/<slug>（容器 /run/openmausbot）"
say "  镜像          $FLEET_IMAGE"
say "  Caddy         $CADDY_CONTAINER（$FLEET_CADDY_DIR）"
say ""
"$DEPLOY_DIR/list.sh" || true
say ""
say "工作区地址：https://<slug>.$FLEET_DOMAIN"
print_domain_hint
if local_certs_enabled; then
  say ""
  say "本地 CA（浏览器首次访问需要信任一次）：$FLEET_CA_FILE"
  say "  在客户端安装它，或用 ./trust-ca.sh --export ./ 导出后手动导入。"
fi
say ""
say "首次登录（二选一）："
say "  1) 在服务器上生成一次性配对链接：sudo ./pair.sh <slug>"
say "  2) 管理员邮箱 + 邮件验证码：需要在 .env 配置 FLEET_SIGNIN_SMTP_URL（或让服务器能访问 OpenMausBot 账号服务）"
if [[ -z "$FLEET_SIGNIN_SMTP_URL" ]]; then
  warn "未配置 SMTP：现在只有配对登录可用；邮箱验证码不会发出。"
fi
say ""
say "常用命令：./status.sh   ./list.sh   ./logs.sh <slug>   ./create.sh"
count="$(workspace_count)"
if (( count > 0 && verified == 0 )); then
  warn "有 $count 个工作区，但没有一个通过 HTTPS 健康检查；先运行 ./status.sh 查看原因。"
fi