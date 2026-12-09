#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
need_docker
service="${1:-omb}"
lines="${2:-100}"
case "$service" in
  -h|--help) echo "用法：./logs.sh [omb|portal|caddy|data-init] [行数]"; exit 0 ;;
esac
compose logs -f --tail="$lines" "$service"
