#!/usr/bin/env python3
"""fleet 注册表读写（/etc/openmausbot/fleet.json，600 root）。

与系统 Caddy 版的 fleet 不同，Docker 版不需要按工作区分配回环端口：
每个工作区是一个独立容器，只在自己的网络命名空间里监听 127.0.0.1:8799，
对外只经 Unix socket（Caddy）进入。因此注册表只记录 slug / host / 状态。

用法（FLEET_REGISTRY 环境变量可覆盖路径）：
  registry.py init DOMAIN            不存在时创建；domain 与现有值不同则报错
  registry.py domain
  registry.py list                   每行一个 slug（排序）
  registry.py get SLUG FIELD
  registry.py put SLUG JSON          新建或替换一个工作区条目
  registry.py set-status SLUG STATUS
  registry.py set-domain DOMAIN       改写域名与所有工作区的 host
  registry.py delete SLUG
"""
import json
import os
import sys
import tempfile

PATH = os.environ.get("FLEET_REGISTRY", "/etc/openmausbot/fleet.json")


def load(required=True):
    if not os.path.exists(PATH):
        if required:
            sys.exit(f"fleet 注册表不存在：{PATH}（先运行 sudo ./deploy.sh）")
        return None
    with open(PATH, encoding="utf-8") as fh:
        return json.load(fh)


def save(data):
    directory = os.path.dirname(PATH) or "."
    os.makedirs(directory, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".fleet-", suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
            fh.write("\n")
        os.chmod(tmp, 0o600)
        os.replace(tmp, PATH)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def workspace(data, slug, required=True):
    entry = (data.get("workspaces") or {}).get(slug)
    if not isinstance(entry, dict):
        if required:
            sys.exit(f'注册表里没有工作区 "{slug}"')
        return None
    return entry


def main(argv):
    if not argv:
        sys.exit(__doc__)
    action, args = argv[0], argv[1:]
    if action == "init":
        domain = args[0].lower()
        data = load(required=False) or {"version": 1, "domain": domain, "workspaces": {}}
        if data.get("domain") and data["domain"] != domain:
            sys.exit(f"注册表已属于 {data['domain']}，与本机的 FLEET_DOMAIN={domain} 不同；"
                     "不自动改写。确认要迁移请先手工处理 " + PATH)
        data["domain"] = domain
        data.setdefault("workspaces", {})
        save(data)
        print(domain)
        return
    data = load()
    if action == "domain":
        print(data.get("domain", ""))
    elif action == "list":
        for slug in sorted((data.get("workspaces") or {})):
            print(slug)
    elif action == "get":
        slug, field = args[0], args[1]
        value = workspace(data, slug).get(field, "")
        print("" if value is None else value)
    elif action == "put":
        slug, raw = args[0], args[1]
        entry = json.loads(raw)
        if not isinstance(entry, dict) or entry.get("slug") != slug:
            sys.exit("put 需要包含 slug 的 JSON 对象")
        data.setdefault("workspaces", {})[slug] = entry
        save(data)
    elif action == "set-domain":
        domain = args[0].lower()
        data["domain"] = domain
        for slug, entry in (data.get("workspaces") or {}).items():
            if isinstance(entry, dict):
                entry["host"] = f"{slug}.{domain}"
                data["workspaces"][slug] = entry
        save(data)
        print(domain)
    elif action == "set-status":
        slug, status = args[0], args[1]
        entry = workspace(data, slug, required=False)
        if entry is None:
            sys.exit(f'注册表里没有工作区 "{slug}"')
        entry["status"] = status
        data["workspaces"][slug] = entry
        save(data)
    elif action == "delete":
        slug = args[0]
        data.setdefault("workspaces", {}).pop(slug, None)
        save(data)
    else:
        sys.exit(f"未知操作：{action}")


if __name__ == "__main__":
    main(sys.argv[1:])