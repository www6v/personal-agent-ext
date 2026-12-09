# 在官方 OpenMausBot 镜像上叠加引擎 CLI；企业层已经打包在官方镜像的
# dist-server/enterprise/ 里，这里不改动它。
ARG BASE_IMAGE=ghcr.io/milind-soni/openmausbot:latest
FROM ${BASE_IMAGE}
USER root
ARG ENGINES="@anthropic-ai/claude-code @openai/codex"
RUN if [ -n "$ENGINES" ]; then \
      HOME=/tmp/omb-build-home npm install -g --no-audit --no-fund $ENGINES \
      && rm -rf /tmp/omb-build-home /tmp/node-compile-cache; \
    fi
USER maus
