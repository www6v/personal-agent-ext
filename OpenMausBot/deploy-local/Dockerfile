# 在官方 OpenMausBot 自托管镜像之上叠加引擎 CLI。
# 基础镜像把 Node 24、Chrome、agent-browser、bot box（bubblewrap + socat）都已装好，
# 这里只补 agent CLI，改动量小、重建快。
ARG BASE_IMAGE=ghcr.io/milind-soni/openmausbot:latest
FROM ${BASE_IMAGE}
USER root
# 空格分隔的 npm 包；只写包名会装最新版，写 @版本 可固定版本。
ARG ENGINES="@anthropic-ai/claude-code @openai/codex"
RUN if [ -n "$ENGINES" ]; then \
      HOME=/tmp/omb-build-home npm install -g --no-audit --no-fund $ENGINES \
      && rm -rf /tmp/omb-build-home /tmp/node-compile-cache; \
    fi
USER maus
