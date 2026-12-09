#!/usr/bin/env bash
# 一键部署单机多工作区 fleet：
#   安装 Caddy/nftables/Node → 全局安装 openmausbot → 配置 Caddy → fleet init
#   → 创建首个工作区 → 健康检查。
# 用法：sudo ./deploy.sh [--skip-engines] [--no-workspace] [--no-trust-ca]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
require_root "$@"
ensure_env
# ensure_env 可能刚创建 .env；重新读取一次配置。
# shellcheck disable=SC1090
source "$DEPLOY_DIR/lib/common.sh"

SKIP_ENGINES=0
CREATE_WORKSPACE=1
TRUST_CA="$FLEET_TRUST_CA"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-engines) SKIP_ENGINES=1; shift ;;
    --no-workspace) CREATE_WORKSPACE=0; shift ;;
    --no-trust-ca)  TRUST_CA=0; shift ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done

say "== 1/7 安装系统依赖 =="
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y --no-install-recommends \
  caddy nftables ca-certificates curl xz-utils tar python3 jq iproute2
ok "Caddy $(caddy version 2>/dev/null | head -n1)，nftables 已就绪。"

say ""
say "== 2/7 准备 fleet 专用 Node 24 =="
install_node_from_dist() {
  local src="$1"
  [[ -x "$src/bin/node" ]] || die "Node 发行版缺少 bin/node：$src"
  [[ -d "$src/lib/node_modules/npm" ]] || die "Node 发行版缺少 npm：$src"
  say "  复制 $src → $FLEET_NODE_DIR"
  rm -rf "$FLEET_NODE_DIR"
  install -d -m 0755 "$FLEET_NODE_DIR/bin" "$FLEET_NODE_DIR/lib/node_modules" "$FLEET_NODE_DIR/etc"
  install -m 0755 "$src/bin/node" "$FLEET_NODE_DIR/bin/node"
  cp -a "$src/lib/node_modules/npm" "$FLEET_NODE_DIR/lib/node_modules/"
  ln -sfn ../lib/node_modules/npm/bin/npm-cli.js "$FLEET_NODE_DIR/bin/npm"
  ln -sfn ../lib/node_modules/npm/bin/npx-cli.js "$FLEET_NODE_DIR/bin/npx"
  [[ -d "$src/include" ]] && cp -a "$src/include" "$FLEET_NODE_DIR/include"
  # 让后续 `npm install -g`（包括 fleet upgrade）都落到 /usr/local，
  # 与 fleet 单元里的 /usr/local/lib/node_modules/openmausbot/cli.js 保持一致。
  printf 'prefix=/usr/local\n' > "$FLEET_NODE_DIR/etc/npmrc"
  chown -R root:root "$FLEET_NODE_DIR"
}

download_node() {
  local arch tmp url base
  case "$(uname -m)" in
    x86_64)  arch=x64 ;;
    aarch64) arch=arm64 ;;
    *) die "不支持的架构：$(uname -m)" ;;
  esac
  base="node-v${FLEET_NODE_VERSION}-linux-${arch}"
  url="https://nodejs.org/dist/v${FLEET_NODE_VERSION}/${base}.tar.xz"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  say "  下载 $url"
  curl -fL --retry 3 --connect-timeout 20 "$url" -o "$tmp/$base.tar.xz"
  curl -fL --retry 3 --connect-timeout 20 "https://nodejs.org/dist/v${FLEET_NODE_VERSION}/SHASUMS256.txt" -o "$tmp/SHASUMS256.txt"
  ( cd "$tmp" && grep " ${base}.tar.xz$" SHASUMS256.txt | sha256sum -c - )
  tar -xJf "$tmp/$base.tar.xz" -C "$tmp"
  install_node_from_dist "$tmp/$base"
  rm -rf "$tmp"
  trap - EXIT
}

if [[ -n "$FLEET_NODE_BIN" ]]; then
  [[ -x "$FLEET_NODE_BIN" ]] || die "FLEET_NODE_BIN 不可执行：$FLEET_NODE_BIN"
  [[ "$(node_major "$FLEET_NODE_BIN" || true)" == "24" ]] || die "FLEET_NODE_BIN 必须是 Node 24：$FLEET_NODE_BIN"
  FLEET_NODE="$FLEET_NODE_BIN"
  ok "使用指定的 Node：$FLEET_NODE ($("$FLEET_NODE" -v))"
else
  if [[ -x "$FLEET_NODE_DIR/bin/node" && "$(node_major "$FLEET_NODE_DIR/bin/node" || true)" == "24" ]]; then
    ok "复用已安装的 Node：$FLEET_NODE_DIR ($("$FLEET_NODE_DIR/bin/node" -v))"
  else
    local_source="$(find_local_node_source || true)"
    if [[ -n "$local_source" ]]; then
      ok "发现本机 Node 24：$local_source"
      install_node_from_dist "$(cd "$(dirname "$local_source")/.." && pwd)"
    else
      download_node
    fi
    [[ -x "$FLEET_NODE_DIR/bin/node" ]] || die "Node 安装失败"
    ok "Node 已安装：$FLEET_NODE_DIR ($("$FLEET_NODE_DIR/bin/node" -v))"
  fi
  FLEET_NODE="$FLEET_NODE_DIR/bin/node"
fi

# 单元里的 PATH=/usr/local/bin:...；引擎 CLI 的 shebang 是 /usr/bin/env node。
if [[ ! -e /usr/local/bin/node || -L /usr/local/bin/node ]]; then
  ln -sfn "$FLEET_NODE" /usr/local/bin/node
else
  backup="/usr/local/bin/node.omb-bak-$(date +%s)"
  mv /usr/local/bin/node "$backup"
  warn "已备份原有 /usr/local/bin/node → $backup"
  ln -sfn "$FLEET_NODE" /usr/local/bin/node
fi
if [[ -x "$(dirname "$FLEET_NODE")/npm" ]]; then
  for name in npm npx; do
    link="/usr/local/bin/$name"
    if [[ -e "$link" && ! -L "$link" ]]; then
      mv "$link" "$link.omb-bak-$(date +%s)"
    fi
    ln -sfn "$(dirname "$FLEET_NODE")/$name" "$link"
  done
fi
ok "PATH 中的 node/npm 已指向 $(node -v) / $(npm -v)"

say ""
say "== 3/7 安装 openmausbot@${FLEET_PACKAGE_VERSION} =="
NPM_JS="$FLEET_NODE_DIR/lib/node_modules/npm/bin/npm-cli.js"
if [[ ! -f "$NPM_JS" ]]; then
  NPM_JS="$(dirname "$FLEET_NODE")/../lib/node_modules/npm/bin/npm-cli.js"
fi
[[ -f "$NPM_JS" ]] || die "找不到 npm-cli.js"
pkg="openmausbot"
[[ -n "$FLEET_PACKAGE_VERSION" && "$FLEET_PACKAGE_VERSION" != "latest" ]] && pkg="openmausbot@${FLEET_PACKAGE_VERSION}"
HOME=/root npm_config_prefix=/usr/local \
  "$FLEET_NODE" "$NPM_JS" install -g --prefix /usr/local --no-audit --no-fund "$pkg"
if [[ ! -f "$FLEET_SCRIPT" ]]; then
  candidate="/usr/local/lib/node_modules/openmausbot/cli.js"
  [[ -f "$candidate" ]] || die "openmausbot 已安装但找不到 CLI（$candidate）"
  FLEET_SCRIPT="$candidate"
fi
ok "openmausbot CLI：$FLEET_SCRIPT"

if (( SKIP_ENGINES == 0 )) && [[ -n "${FLEET_ENGINES// /}" ]]; then
  say ""
  say "== 3b/7 安装引擎 CLI（可能几分钟）=="
  # shellcheck disable=SC2086
  if HOME=/root npm_config_prefix=/usr/local \
       "$FLEET_NODE" "$NPM_JS" install -g --prefix /usr/local --no-audit --no-fund $FLEET_ENGINES; then
    ok "引擎已安装到 /usr/local/bin"
  else
    if [[ "$FLEET_ENGINES_REQUIRED" == "1" ]]; then
      die "引擎安装失败（FLEET_ENGINES_REQUIRED=1）"
    fi
    warn "引擎安装失败；工作区仍可启动，但机器人暂时不能调用引擎。"
    warn "可在网络恢复后重跑：sudo ./deploy.sh，或手动 npm install -g --prefix /usr/local $FLEET_ENGINES"
  fi
else
  say "跳过引擎安装。"
fi

say ""
say "== 4/7 配置系统 Caddy =="
mkdir -p "$CADDY_OMB_DIR" /var/lib/caddy
if [[ ! -f "$CADDY_OMB_DIR/00-placeholder.caddy" ]]; then
  printf '# fleet workspace site files (managed by openmausbot fleet)\n' > "$CADDY_OMB_DIR/00-placeholder.caddy"
  chmod 644 "$CADDY_OMB_DIR/00-placeholder.caddy"
fi
if [[ -f "$CADDYFILE" ]]; then
  cp -a "$CADDYFILE" "$CADDYFILE.omb-bak-$(date +%s)"
fi
python3 - "$CADDYFILE" "$FLEET_LOCAL_CERTS" <<'PY'
import sys
path, local = sys.argv[1], sys.argv[2] in ("1", "true", "yes")
try:
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
except FileNotFoundError:
    text = ""
original = text
if local and "local_certs" not in text:
    lines = text.splitlines()
    index = next((i for i, line in enumerate(lines) if line.strip() and not line.lstrip().startswith("#")), None)
    if index is not None and lines[index].strip() == "{":
        lines.insert(index + 1, "\tlocal_certs")
        text = "\n".join(lines) + "\n"
    else:
        text = "{\n\tlocal_certs\n}\n\n" + text
import_line = "import /etc/caddy/omb.d/*.caddy"
if import_line not in text.splitlines():
    text = text.rstrip() + "\n\n" + import_line + "\n"
if text != original:
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)
PY
chmod 644 "$CADDYFILE"
caddy validate --config "$CADDYFILE" --adapter caddyfile >/dev/null || die "Caddyfile 校验失败：$CADDYFILE"
systemctl enable caddy >/dev/null 2>&1
systemctl restart caddy
sleep 1
systemctl is-active --quiet caddy || die "Caddy 没有启动：journalctl -u caddy -n 50"
ok "Caddy 已运行（$([[ "$(caddy_local_certs_enabled && echo 1 || echo 0)" == 1 ]] && echo 本地 CA || echo 公共证书)）。"

say ""
say "== 5/7 初始化 fleet 注册表与模板单元 =="
init_args=(init --domain "$FLEET_DOMAIN" --yes)
if [[ -n "$FLEET_OPERATOR" ]]; then init_args+=(--operator "$FLEET_OPERATOR"); fi
fleet_cli "${init_args[@]}"
ok "fleet 已初始化：$FLEET_REGISTRY"
systemctl is-active --quiet openmausbot-fence.service || warn "openmausbot-fence.service 未运行"

say ""
say "== 6/7 创建工作区 =="
if (( CREATE_WORKSPACE == 0 )); then
  say "已按 --no-workspace 跳过。"
elif [[ "$FLEET_CREATE_WORKSPACE" != "1" ]]; then
  say "FLEET_CREATE_WORKSPACE=$FLEET_CREATE_WORKSPACE，跳过。"
elif [[ -z "$FLEET_ADMIN" ]]; then
  warn "FLEET_ADMIN 为空，跳过创建工作区。"
  say "  之后运行：sudo ./create.sh <slug> <admin-email>"
else
  if [[ -n "$(workspace_field "$FLEET_WORKSPACE" slug 2>/dev/null || true)" ]]; then
    ok "工作区 $FLEET_WORKSPACE 已存在，跳过创建。"
  else
    create_args=(create "$FLEET_WORKSPACE")
    # FLEET_ADMIN 支持逗号/空格分隔的多个管理员。
    for admin in ${FLEET_ADMIN//,/ }; do
      [[ -n "$admin" ]] && create_args+=(--admin "$admin")
    done
    for member in ${FLEET_MEMBERS//,/ }; do
      [[ -n "$member" ]] && create_args+=(--member "$member")
    done
    [[ -n "$FLEET_CAP" ]] && create_args+=(--cap "$FLEET_CAP")
    [[ -n "$FLEET_MEMORY" ]] && create_args+=(--memory "$FLEET_MEMORY")
    [[ -n "$FLEET_BRAND_FILE" ]] && create_args+=(--brand "$FLEET_BRAND_FILE")
    fleet_cli "${create_args[@]}"
    ok "工作区 $FLEET_WORKSPACE 已创建。"
  fi

  # 可选：每个工作区用自己的 SMTP 发登录码。
  smtp_url="$(env_get FLEET_SIGNIN_SMTP_URL '')"
  smtp_from="$(env_get FLEET_SIGNIN_SMTP_FROM '')"
  if [[ -n "$smtp_url" ]]; then
    envfile="$FLEET_INSTANCES/$FLEET_WORKSPACE.env"
    [[ -f "$envfile" ]] || die "找不到 $envfile"
    case "$smtp_url" in *[[:space:]]*) die "FLEET_SIGNIN_SMTP_URL 不能包含空白" ;; esac
    grep -q '^OMB_SIGNIN_SMTP_URL=' "$envfile" || printf 'OMB_SIGNIN_SMTP_URL=%s\n' "$smtp_url" >> "$envfile"
    if [[ -n "$smtp_from" ]]; then
      grep -q '^OMB_SIGNIN_SMTP_FROM=' "$envfile" || printf 'OMB_SIGNIN_SMTP_FROM=%s\n' "$smtp_from" >> "$envfile"
    fi
    chmod 600 "$envfile"
    systemctl restart "openmausbot@${FLEET_WORKSPACE}.service"
    ok "已为 $FLEET_WORKSPACE 配置 SMTP 登录码投递。"
  fi
fi

say ""
say "== 7/7 健康检查 =="
verified=0
while IFS= read -r slug; do
  [[ -n "$slug" ]] || continue
  port="$(workspace_field "$slug" port || true)"
  host="$(workspace_field "$slug" host || true)"
  status="$(workspace_field "$slug" status || true)"
  [[ "$status" == "running" ]] || { warn "$slug 状态是 $status，跳过健康检查"; continue; }
  say "  等待 $slug（127.0.0.1:$port）…"
  if wait_http "http://127.0.0.1:$port/api/health" 90; then
    ok "$slug /api/health 正常"
  else
    warn "$slug /api/health 超时；最近日志："
    journalctl -u "openmausbot@$slug.service" -n 30 --no-pager || true
    continue
  fi
  say "  等待 https://$host …"
  if wait_https "https://$host/api/health" 90; then
    ok "https://$host 正常"
    verified=$((verified + 1))
  else
    warn "https://$host 未应答；检查 Caddy：journalctl -u caddy -n 30"
  fi
done < <(workspace_slugs)

if caddy_local_certs_enabled; then
  if [[ -f "$CADDY_CA" ]]; then
    if (( TRUST_CA == 1 )); then
      install -m 0644 "$CADDY_CA" /usr/local/share/ca-certificates/openmausbot-fleet-local-ca.crt
      update-ca-certificates >/dev/null 2>&1 || warn "update-ca-certificates 失败"
      ok "Caddy 本地 CA 已加入系统信任库。"
    fi
    if install_node_ca_bundle; then
      ok "工作区 Node 已配置 NODE_EXTRA_CA_CERTS（$(node_ca_bundle)）。"
      restart_running_workspaces
      say "  重启后复查健康状态…"
      while IFS= read -r slug; do
        [[ -n "$slug" ]] || continue
        port="$(workspace_field "$slug" port || true)"
        host="$(workspace_field "$slug" host || true)"
        status="$(workspace_field "$slug" status || true)"
        [[ "$status" == "running" ]] || continue
        if wait_http "http://127.0.0.1:$port/api/health" 60; then
          ok "$slug 重启后 /api/health 正常"
        else
          warn "$slug 重启后 /api/health 未恢复；journalctl -u openmausbot@$slug -n 50"
        fi
        if wait_https "https://$host/api/health" 60; then
          ok "https://$host 仍正常"
        else
          warn "https://$host 未应答；检查 journalctl -u caddy -n 30"
        fi
      done < <(workspace_slugs)
    else
      warn "无法配置 Node CA（未找到 $CADDY_CA）。"
    fi
  else
    warn "还没找到 Caddy 本地 CA（$CADDY_CA）；出证书后运行 ./trust-ca.sh"
  fi
fi

say ""
say "== 部署完成 =="
say "  fleet 注册表    $FLEET_REGISTRY"
say "  工作区 home     $FLEET_HOMES/<slug>"
say "  Node            $FLEET_NODE"
say "  openmausbot     $FLEET_SCRIPT"
say "  Caddy 本地 CA   $CADDY_CA"
say ""
fleet_cli list || true
say ""
say "工作区地址：https://<slug>.$FLEET_DOMAIN"
print_domain_hint
say ""
say "首次登录（二选一）："
say "  1) 在服务器上生成一次性配对链接：sudo ./pair.sh <slug>"
say "     （链接只打印在你的终端，不会写进日志）"
say "  2) 管理员邮箱 + 邮件验证码：需要在 .env 配置 FLEET_SIGNIN_SMTP_URL，"
say "     或让服务器能访问 OpenMausBot 账号服务。"
if [[ -z "$(env_get FLEET_SIGNIN_SMTP_URL '')" ]]; then
  warn "未配置 SMTP：现在只有配对登录可用；邮箱验证码不会发出。"
fi
say ""
say "常用命令：./status.sh   ./list.sh   ./logs.sh <slug>   ./create.sh"
workspace_count="$(workspace_slugs | wc -l)"
if (( workspace_count > 0 && verified == 0 )); then
  warn "有 $workspace_count 个工作区，但没有一个通过 HTTPS 健康检查；先运行 ./status.sh 查看原因。"
fi
