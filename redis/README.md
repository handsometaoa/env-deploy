# Redis 单机部署（Docker Compose）

个人网站的生产级单节点 Redis：单实例、有密码、只监听本机、AOF + RDB 持久化、带健康检查。

## 目录结构

```
redis/
├── docker-compose.yml   # 服务编排
├── conf/redis.conf      # Redis 配置（密码不在这里）
├── .env.example         # 密码模板，复制为 .env 使用
├── .gitignore           # 忽略 .env 和 data/
├── run.sh               # 部署脚本
└── data/                # 运行时生成，存 AOF/RDB，需备份
```

## 快速开始

```bash
cd redis
cp .env.example .env
# 生成强密码并填入 .env 的 REDIS_PASSWORD
openssl rand -hex 32

./run.sh          # 等价于 docker compose up -d
docker compose ps # STATUS 应显示 healthy
```

要求 Docker Compose v2（`docker compose`，不是旧的 `docker-compose`）。

## 网站应用如何连接

**情况一：应用直接跑在宿主机（或同机非 Docker 进程）**

```
host: 127.0.0.1
port: 6379
password: .env 中的 REDIS_PASSWORD
```

**情况二：应用在另一个 Docker Compose 项目里**

本项目的网络已固定命名为 `redis-net`，应用侧接入即可，无需暴露端口：

```yaml
services:
  web:
    networks:
      - default
      - redis-net

networks:
  redis-net:
    external: true
```

连接地址为 `redis:6379`（服务名即 DNS 名），密码同上。

> 不要为了省事把端口改成 `6379:6379` 或 `0.0.0.0:6379:6379`。公网暴露的 Redis 通常几小时内就会被扫描并尝试入侵；云服务器安全组也不要放行 6379。

> 停止本项目时，如果应用容器仍接入 `redis-net`，`docker compose down` 会提示网络无法删除；先停应用侧，或改用 `docker compose stop`。

网络模型、`bind` / `ports` / `127.0.0.1` 的原理和地址选择，见 [docs/networking.md](docs/networking.md)。

## 关键配置说明

| 配置 | 值 | 原因 |
| --- | --- | --- |
| `--requirepass` | 来自 `.env` | 密码不写进仓库；`.env` 已被 git 忽略 |
| `ports` | `127.0.0.1:6379:6379` | 只有本机能连，公网不可达 |
| `maxmemory` | `256mb` | 防止 Redis 吃光内存被 OOM；按机器内存调整 |
| `maxmemory-policy` | `allkeys-lru` | 纯缓存场景，内存满时淘汰最久未用 key |
| `appendonly` / `appendfsync` | `yes` / `everysec` | 宕机最多丢约 1 秒写入，性能损失小 |
| `save` | `3600 1 300 100 60 10000` | 定期 RDB 快照，便于备份和快速恢复 |
| `logfile ""` | 输出 stdout | 用 `docker logs` 看日志，配合 json-file 轮转（10m × 3） |
| `rename-command` | 禁用 FLUSHALL/FLUSHDB/KEYS/DEBUG | 防误操作；监控需要 KEYS 时改用 SCAN |
| `mem_limit` | `512m` | 大于 `maxmemory`，给 BGSAVE fork 的写时复制留余量 |
| `stop_grace_period` | `30s` | 停止时给 Redis 时间处理 SIGTERM 并落盘 |
| `healthcheck` | `redis-cli ping` | 容器状态能真实反映可用性 |

### 如果 Redis 不只是缓存

如果还用来存会话、队列、排行榜等**不可丢**的数据：

1. `maxmemory-policy` 改为 `noeviction`（写满时返回错误，而不是静默淘汰）。
2. 按数据量上调 `maxmemory` 和 compose 的 `mem_limit`，两者保持约 1:2。
3. `allkeys-lru` 会淘汰会话数据，务必改掉。

## 日常运维

```bash
# 日志
docker logs -f --tail 200 redis

# 健康状态
docker inspect --format '{{.State.Health.Status}}' redis

# 内存 / 命中率 / 持久化状态
docker compose exec redis sh -c 'redis-cli --no-auth-warning -a "$REDIS_PASSWORD" INFO memory | grep -E "used_memory_human|maxmemory_human"'
docker compose exec redis sh -c 'redis-cli --no-auth-warning -a "$REDIS_PASSWORD" INFO stats | grep keyspace'
docker compose exec redis sh -c 'redis-cli --no-auth-warning -a "$REDIS_PASSWORD" INFO persistence | grep -E "aof_enabled|rdb_last_bgsave_status"'
```

### 备份

AOF 保证最新数据，RDB 适合做冷备。不要直接 `cp` 正在写入的 `appendonlydir`，用 `BGSAVE` 生成一致的 RDB 再拷：

```bash
docker compose exec redis sh -c 'redis-cli --no-auth-warning -a "$REDIS_PASSWORD" BGSAVE'
# 等 INFO persistence 里 rdb_bgsave_in_progress:0 后
mkdir -p backup
docker cp redis:/data/dump.rdb "backup/dump-$(date +%F).rdb"
```

把这条命令放进宿主机 cron（每天一次），并把 `backup/` 同步到对象存储或另一台机器。`data/` 目录本身也要纳入整机备份。

### 恢复

```bash
docker compose down
# 停容器后，用备份覆盖 data/dump.rdb
# 如需完全回到 RDB 时点，删除 data/appendonlydir（否则 AOF 会覆盖恢复效果）
docker compose up -d
```

### 升级

```bash
docker compose pull   # 升小版本
docker compose up -d
```

跨大版本（如 7 → 8）前先备份 `data/`，并阅读官方升级说明；Redis 不支持降级数据文件。

## 安全清单

- `.env` 不要提交、不要发给别人；泄露后改密码并 `docker compose up -d` 重建即可。
- 端口保持 `127.0.0.1` 绑定；云安全组只开放 80/443（以及必要的 SSH）。
- `protected-mode` 保持 `yes`，不要为了省事关掉。
- 已禁用 `FLUSHALL`、`FLUSHDB`、`KEYS`、`DEBUG`；不要用 `CONFIG SET requirepass` 之类运行时改密码，改 `.env` 后重建容器。
- 多用户/精细权限场景可改用 Redis 7 的 ACL（`aclfile`），单站单密码用当前方案足够。

## 宿主机优化（Linux 服务器，可选但推荐）

```bash
# 允许内存过量分配，避免 BGSAVE fork 失败
sudo sysctl vm.overcommit_memory=1
echo 'vm.overcommit_memory=1' | sudo tee -a /etc/sysctl.conf

# 关闭透明大页，降低 fork 延迟
echo never | sudo tee /sys/kernel/mm/transparent_hugepage/enabled
```

第二条需要写进开机脚本（如 `/etc/rc.local`）才能持久。

## 常见问题

**容器起不来 / 反复重启**：先看 `docker logs redis`。最常见是 `.env` 缺失或密码为空，compose 会直接报错退出。

**Linux 上 data 目录权限错误**：官方镜像入口脚本会以 root 修正 `/data` 所有权后降权到 `redis` 用户；若你手动预建了目录，可执行 `sudo chown -R 999:999 data`。

**healthcheck 一直 unhealthy**：确认 `.env` 里的密码没有 `$`、`#`、空格等会被 compose 解释的字符，生成密码请用 `openssl rand -hex 32`。

**内存被打满**：`maxmemory` 是 Redis 逻辑上限，`mem_limit` 是容器硬上限。BGSAVE 时会有额外 COW 内存，`mem_limit` 至少留一倍余量；如果业务数据超过 `maxmemory`，优先扩容而不是继续调大淘汰。
