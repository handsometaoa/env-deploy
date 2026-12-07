# env-deploy

个人网站单机生产环境的 Docker Compose 部署配置。

每个服务是一个独立的 Compose 项目，可以单独启停、单独备份、单独升级。除 Nginx 的 `80/443` 外，所有服务默认只监听 `127.0.0.1`，公网无法直连；容器之间通过固定命名的 Docker 网络访问。

## 服务一览

| 服务 | 目录 | 镜像 | 端口 | 网络名 | 用途 |
| --- | --- | --- | --- | --- | --- |
| Nginx | [`nginx/`](nginx/README.md) | `nginx:stable-alpine` | `80` / `443`（公网） | `web-net` | TLS、反向代理 |
| Redis | [`redis/`](redis/README.md) | `redis:7.4-alpine` | `127.0.0.1:6379` | `redis-net` | 缓存、会话 |
| MySQL | [`mysql/`](mysql/README.md) | `mysql:8.4`（自定义镜像） | `127.0.0.1:3306` | `mysql-net` | 业务数据库 |
| Elasticsearch | [`elasticsearch/`](elasticsearch/README.md) | `docker.elastic.co/...:8.19.8` | `127.0.0.1:9200` | `es-net` | 全文搜索 |

## 目录结构

```text
env-deploy/
├── nginx/
│   ├── docker-compose.yml
│   ├── templates/default.conf.template
│   ├── .env.example
│   ├── run.sh
│   └── README.md
├── redis/
│   ├── docker-compose.yml
│   ├── conf/redis.conf
│   ├── docs/networking.md    # 容器网络与 127.0.0.1 原理
│   ├── .env.example
│   ├── run.sh
│   └── README.md
├── mysql/
│   ├── docker-compose.yml
│   ├── Dockerfile
│   ├── conf/my.cnf
│   ├── .env.example
│   ├── run.sh
│   └── README.md
├── elasticsearch/
│   ├── docker-compose.yml
│   ├── config/elasticsearch.yml
│   ├── .env.example
│   ├── run.sh
│   └── README.md
└── .gitattributes
```

## 共同约定

- **单机、单节点**：不使用集群、主从或 Sentinel。
- **只绑定回环地址**：除 Nginx 的 `80/443` 外，所有 `ports` 都是 `127.0.0.1:xxxx`，公网不可达；云安全组只开放 22/80/443。
- **容器间用服务名**：应用容器接入对应网络后，用 `redis:6379`、`mysql:3306`、`elasticsearch:9200`，不要写 IP。
- **密码放 `.env`**：`.env` 已被 git 忽略；缺失时 Compose 会直接报错，不会以无密码状态启动。
- **数据持久化**：各服务数据在自身目录的 `data/` 下，需要纳入备份。
- **统一运维能力**：`restart: unless-stopped`、healthcheck、日志轮转、`stop_grace_period`。
- **不做多余提权**：没有 `privileged: true`，不发布无关端口。
- **LF 换行**：`.gitattributes` 强制文本文件使用 LF，避免 Windows 上传到 Linux 后 `run.sh` 出现 `bash\r`。

## 快速开始

要求 Docker Compose v2（`docker compose`，不是旧的 `docker-compose`）。

以 Redis 为例，其他服务同理：

```bash
cd redis
cp .env.example .env

# 按该服务 README 的说明生成并填写密码
openssl rand -hex 32

chmod 600 .env
./run.sh
docker compose ps
```

各服务需要填写的变量：

| 服务 | `.env` 变量 |
| --- | --- |
| Nginx | `APP_HOST`、`APP_PORT`、`SERVER_NAME`、`CERT_NAME` |
| Redis | `REDIS_PASSWORD` |
| MySQL | `MYSQL_ROOT_PASSWORD`、`MYSQL_PASSWORD`（以及可选的 `MYSQL_DATABASE`、`MYSQL_USER`） |
| Elasticsearch | `ELASTIC_PASSWORD` |

详细说明见各目录下的 `README.md`。

## 服务器部署建议

### 目录

推荐放在 `/opt` 下，例如：

```text
/opt/env-deploy/
├── redis/
├── mysql/
└── elasticsearch/
```

**直接在服务器上 `git clone` / `git pull`**，不要在 Windows 上编辑后再上传，否则容易带进 CRLF 换行。

### 宿主机初始化

Elasticsearch 必须先设置：

```bash
sudo sysctl -w vm.max_map_count=262144
echo 'vm.max_map_count=262144' | sudo tee -a /etc/sysctl.conf
sudo sysctl -p
```

可选（Redis / 数据库性能与稳定性）：

```bash
# Redis：允许内存过量分配，避免 BGSAVE fork 失败
sudo sysctl -w vm.overcommit_memory=1
echo 'vm.overcommit_memory=1' | sudo tee -a /etc/sysctl.conf

# 关闭透明大页，降低 fork 延迟
echo never | sudo tee /sys/kernel/mm/transparent_hugepage/enabled
```

### 资源规划

各服务的默认上限：

| 服务 | `mem_limit` | 关键内存参数 | 说明 |
| --- | --- | --- | --- |
| Nginx | 256m | — | 反代和 TLS，内存需求很小 |
| Redis | 512m | `maxmemory 256mb` | 纯缓存场景 |
| MySQL | 1g | `innodb_buffer_pool_size 256M` | 小数据量够用 |
| Elasticsearch | 2g | 堆 `1g` | 需要 `vm.max_map_count` |

全部同时运行时，建议服务器至少 **4 GB 内存**；低于 4 GB 时优先下调 Elasticsearch 堆和 MySQL 缓冲池，或不要在同一台机器上跑全部服务。8 GB 会更从容。

### 启动顺序

服务之间没有依赖，可以按任意顺序启动。Nginx 会创建 `web-net`，网站容器需要加入它，所以先启动 Nginx（或提前 `docker network create web-net`），再启动其他服务和网站应用：

```bash
cd /opt/env-deploy/nginx && ./run.sh
cd /opt/env-deploy/redis && ./run.sh
cd /opt/env-deploy/mysql && ./run.sh
cd /opt/env-deploy/elasticsearch && ./run.sh
```

## 应用连接速查

| 应用运行位置 | Redis | MySQL | Elasticsearch |
| --- | --- | --- | --- |
| 宿主机 | `127.0.0.1:6379` | `127.0.0.1:3306` | `http://127.0.0.1:9200` |
| Docker 容器（接入对应网络） | `redis:6379` | `mysql:3306` | `http://elasticsearch:9200` |

凭据分别来自各服务的 `.env`。Elasticsearch 和 MySQL 的应用账号建议单独创建，不要使用 `elastic` / `root`。

公网入口统一走 Nginx：`http://服务器IP` 或 `https://域名`。不要把 `6379` / `3306` / `9200` 发布到公网。

容器网络、`127.0.0.1`、`bind` 与 `ports` 的完整解释见 [redis/docs/networking.md](redis/docs/networking.md)。

## 通用运维

```bash
# 查看日志
docker compose logs -f --tail 200

# 查看健康状态
docker inspect --format '{{.State.Health.Status}}' <容器名>

# 停止但保留数据
docker compose stop
docker compose down

# 更新配置后重建
./run.sh
```

### 关于 `docker compose down -v`

**不要在生产环境使用 `docker compose down -v`。** `-v` 会删除 Compose 管理的命名卷；本项目虽然主要使用 bind mount（`./data`），但该命令仍然是危险操作，生产脚本中不要出现。

### 备份

- Redis：`BGSAVE` 后复制 `dump.rdb`，或冷备 `data/`
- MySQL：`mysqldump --single-transaction`，不要复制运行中的 `data/`
- Elasticsearch：快照 API，或停止容器后冷备 `data/`
- Nginx：配置在仓库中；TLS 证书在宿主机的 `/etc/letsencrypt`，需要单独备份

具体命令见各服务 README。

### 从外网访问（调试）

不要开放 `6379` / `3306` / `9200` 到公网，使用 SSH 隧道：

```bash
# Redis
ssh -L 6379:127.0.0.1:6379 user@服务器

# MySQL
ssh -L 3306:127.0.0.1:3306 user@服务器

# Elasticsearch
ssh -L 9200:127.0.0.1:9200 user@服务器
```

然后本地连 `127.0.0.1:对应端口`。

## 安全清单

- [ ] `.env` 不提交、不发给别人，权限 `600`
- [ ] 只有 Nginx 暴露 `80/443`，其他服务保持 `127.0.0.1`
- [ ] 密码用 `openssl rand -hex 24` 或更强的方式生成
- [ ] 不改 `ports` 为 `"6379:6379"` / `"3306:3306"` / `"9200:9200"`
- [ ] 云安全组只开放 22/80/443
- [ ] MySQL 网站账号不用 `root`；Elasticsearch 不用 `elastic`
- [ ] 不启用 Elasticsearch 的 CORS，不让浏览器直连
- [ ] 定期备份，并实际演练一次恢复
- [ ] 不用 `docker compose down -v`
- [ ] 宿主机设置 `vm.max_map_count`（Elasticsearch）

## 版本与升级

| 服务 | 当前版本 | 升级注意 |
| --- | --- | --- |
| Nginx | `nginx:stable-alpine` | stable 分支跟随安全补丁；需要可复现时固定具体版本 |
| Redis | 7.4 系列 | 小版本可直接升级；跨大版本先备份并阅读官方说明 |
| MySQL | 8.4 LTS | 小版本可直接升级；跨大版本（9.x）前备份并确认客户端兼容 |
| Elasticsearch | 8.19.8 | 8.x 小版本可直接升级；ES 8 不能直接读取 7.x 数据目录 |

升级前一律先备份。数据库类服务不支持降级数据目录。

## 许可

个人部署配置，按需使用。
