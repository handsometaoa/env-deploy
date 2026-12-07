#!/usr/bin/env bash
# 部署 / 更新 Beszel（Docker Compose v2）
#   ./run.sh         只启动 Hub
#   ./run.sh agent   启动 Hub + Agent（需要先填 .env 的 KEY/TOKEN）
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p beszel_data beszel_agent_data beszel_socket

case "${1:-hub}" in
  hub)
    docker compose up -d
    docker compose ps
    ;;
  agent)
    if [ ! -f .env ]; then
      echo "缺少 .env：请先复制 .env.example 为 .env，并填入面板生成的 KEY/TOKEN" >&2
      exit 1
    fi
    if ! grep -qE '^BESZEL_KEY=.+' .env || ! grep -qE '^BESZEL_TOKEN=.+' .env; then
      echo "BESZEL_KEY 或 BESZEL_TOKEN 为空：请先在 Beszel 面板添加系统并复制生成的值" >&2
      exit 1
    fi
    docker compose --profile agent up -d
    docker compose --profile agent ps
    ;;
  *)
    echo "用法：$0 [hub|agent]" >&2
    exit 1
    ;;
esac
