#!/usr/bin/env bash
# 部署 / 更新 MySQL（Docker Compose v2）
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "缺少 .env：请先执行 cp .env.example .env 并设置数据库密码" >&2
  exit 1
fi

# MySQL 官方镜像以 uid 999 运行；首次启动会自动修正 data 权限
mkdir -p data
if [ ! -w data ]; then
  echo "data 目录不可写：请执行 sudo chown -R 999:999 data" >&2
  exit 1
fi

# 自定义镜像包含 my.cnf，--build 保证配置改动后重建镜像
docker compose up -d --build
docker compose ps
