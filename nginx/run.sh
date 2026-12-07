#!/usr/bin/env bash
# 部署 / 更新 Nginx（Docker Compose v2）
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "提示：未找到 .env，使用默认 APP_HOST=web APP_PORT=3000 SERVER_NAME=_"
fi

mkdir -p certbot/www

# 模板在容器启动时渲染，--force-recreate 保证模板改动一定生效
docker compose up -d --force-recreate
docker compose ps
