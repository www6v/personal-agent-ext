#!/usr/bin/env python3
"""把镜像从 registry 拉成 docker-archive，交给 docker load。

用途：某些网络里 Docker 守护进程解析到不可用的 IPv6，导致 `docker pull`
反复重置连接。本脚本用 curl 走 $HTTPS_PROXY（没有代理时强制 IPv4），
拉取 manifest/config/layers 后组装成 `docker load` 能直接吃的归档。

用法：pull-image.py <image-ref> <out.tar> [platform]
  image-ref 形如 ghcr.io/milind-soni/openmausbot:latest
  platform  默认 linux/amd64
"""
import gzip, hashlib, json, os, shutil, subprocess, sys, tarfile, tempfile, time

def die(msg: str) -> "None":
    sys.stderr.write(f"pull-image: {msg}\n")
    raise SystemExit(1)

def curl(url: str, headers=(), out=None, timeout=1800):
    cmd = ["curl", "-fsSL", "--retry", "5", "--retry-delay", "2", "--max-time", str(timeout)]
    proxy = os.environ.get("HTTPS_PROXY") or os.environ.get("https_proxy")
    if proxy:
        cmd += ["-x", proxy]
    else:
        cmd += ["-4"]                      # 无代理时至少别落到坏掉的 IPv6
    for h in headers:
        cmd += ["-H", h]
    if out:
        cmd += ["-o", out]
    r = subprocess.run(cmd + [url], capture_output=not out)
    if r.returncode != 0:
        err = (r.stderr or b"").decode("utf-8", "replace")
        die(f"curl 失败（{url.split('?')[0]}）：{err.strip()[:300]}")
    return r.stdout

def main():
    if len(sys.argv) < 3:
        die("用法：pull-image.py <image-ref> <out.tar> [os/arch]")
    ref, out_tar = sys.argv[1], sys.argv[2]
    platform = sys.argv[3] if len(sys.argv) > 3 else "linux/amd64"
    os_name, arch = platform.split("/") if "/" in platform else ("linux", platform)

    first, _, rest = ref.partition("/")
    if "/" in ref and ("." in first or ":" in first or first == "localhost"):
        registry, repo_tag = first, rest    # 显式 registry 前缀
    else:                                   # 没有 registry 前缀 → Docker Hub
        registry, repo_tag = "docker.io", ref
    repo, _, tag = repo_tag.rpartition(":")
    if not repo:
        die(f"镜像地址不完整：{ref}")
    if registry in ("docker.io", "index.docker.io"):
        api = "registry-1.docker.io"
        if "/" not in repo:
            repo = "library/" + repo
        token = json.loads(curl(
            f"https://auth.docker.io/token?service=registry.docker.io"
            f"&scope=repository:{repo}:pull"
        ))["token"]
    else:
        api = registry
        token = json.loads(curl(
            f"https://{api}/token?scope=repository:{repo}:pull&service={api}"
        ))["token"]

    print(f"→ {registry}/{repo}:{tag} ({platform})", flush=True)
    auth = f"Authorization: Bearer {token}"
    accept = ", ".join([
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.v2+json",
    ])

    raw = curl(f"https://{api}/v2/{repo}/manifests/{tag}", [auth, "Accept: " + accept])
    doc = json.loads(raw)
    if doc.get("manifests"):                       # manifest index → 选出平台
        chosen = None
        for m in doc["manifests"]:
            p = m.get("platform") or {}
            if p.get("os") == os_name and p.get("architecture") == arch:
                chosen = m
                break
        if not chosen:
            die(f"{ref} 没有 {platform} 的镜像")
        raw = curl(f"https://{api}/v2/{repo}/manifests/{chosen['digest']}",
                   [auth, "Accept: " + accept])
        doc = json.loads(raw)

    cfg_digest = doc["config"]["digest"]
    layers = [l["digest"] for l in doc["layers"]]
    total = doc["config"].get("size", 0) + sum(l["size"] for l in doc["layers"])
    print(f"  {len(layers)} 层，约 {total / 1e6:.0f} MB", flush=True)

    work = tempfile.mkdtemp(prefix="omb-pull-")
    try:
        blobs = os.path.join(work, "blobs")
        os.makedirs(blobs)
        done = 0

        def blob(digest: str) -> str:
            nonlocal done
            path = os.path.join(blobs, digest.split(":")[1])
            if os.path.exists(path) and os.path.getsize(path) > 0:
                return path
            curl(f"https://{api}/v2/{repo}/blobs/{digest}", [auth], out=path)
            done += 1
            print(f"  [{done}/{len(layers) + 1}] {digest[:19]} "
                  f"{os.path.getsize(path) / 1e6:.1f} MB", flush=True)
            return path

        cfg_path = blob(cfg_digest)
        layer_paths = []
        for d in layers:
            layer_paths.append((d.split(":")[1], blob(d)))

        # docker-archive：manifest.json + config + <layer>/layer.tar
        # layer 保持 gzip 压缩，docker load 会自行解压并校验 diff_id。
        stage = os.path.join(work, "stage")
        os.makedirs(stage)
        shutil.copyfile(cfg_path, os.path.join(stage, f"{cfg_digest.split(':')[1]}.json"))
        entries = []
        for hexd, path in layer_paths:
            d = os.path.join(stage, hexd)
            os.makedirs(d, exist_ok=True)
            os.link(path, os.path.join(d, "layer.tar"))
            entries.append(f"{hexd}/layer.tar")
        manifest = [{
            "Config": f"{cfg_digest.split(':')[1]}.json",
            "RepoTags": [ref],
            "Layers": entries,
        }]
        with open(os.path.join(stage, "manifest.json"), "w") as fh:
            json.dump(manifest, fh)

        print("  打包 docker-archive …", flush=True)
        os.makedirs(os.path.dirname(os.path.abspath(out_tar)), exist_ok=True)
        with tarfile.open(out_tar, "w") as tar:
            for name in ["manifest.json"] + [m["Config"] for m in manifest] + entries:
                tar.add(os.path.join(stage, name), arcname=name)
        print(f"  归档完成：{out_tar} ({os.path.getsize(out_tar) / 1e6:.0f} MB)", flush=True)
    finally:
        shutil.rmtree(work, ignore_errors=True)

if __name__ == "__main__":
    main()
