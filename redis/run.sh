#!/usr/bin/env bash
# 部署 / 更新 Redis（Docker Compose v2）
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "缺少 .env：请先执行 cp .env.example .env 并设置 REDIS_PASSWORD" >&2
  exit 1
fi

docker compose up -d
docker compose ps
