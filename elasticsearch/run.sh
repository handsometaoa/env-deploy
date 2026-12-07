#!/usr/bin/env bash
# 部署 / 更新 Elasticsearch（Docker Compose v2）
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "缺少 .env：请先执行 cp .env.example .env 并设置 ELASTIC_PASSWORD" >&2
  exit 1
fi

# ES 官方镜像以 uid 1000 运行；Ubuntu 默认用户通常也是 1000
mkdir -p data
if [ ! -w data ]; then
  echo "data 目录不可写：请执行 sudo chown -R 1000:1000 data" >&2
  exit 1
fi

docker compose up -d
docker compose ps
