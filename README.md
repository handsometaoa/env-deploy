# env-deploy

> 个人网站单机生产环境的 Docker Compose 部署模板：Nginx · Redis · MySQL · Elasticsearch · Beszel

[![Docker](https://img.shields.io/badge/Docker-2496ED?style=flat-square&logo=docker&logoColor=white)](https://www.docker.com/)
[![Docker Compose](https://img.shields.io/badge/Docker_Compose-v2-2496ED?style=flat-square&logo=docker&logoColor=white)](https://docs.docker.com/compose/)
[![Nginx](https://img.shields.io/badge/Nginx-stable-009639?style=flat-square&logo=nginx&logoColor=white)](https://nginx.org/)
[![Redis](https://img.shields.io/badge/Redis-7.4-DC382D?style=flat-square&logo=redis&logoColor=white)](https://redis.io/)
[![MySQL](https://img.shields.io/badge/MySQL-8.4_LTS-4479A1?style=flat-square&logo=mysql&logoColor=white)](https://www.mysql.com/)
[![Elasticsearch](https://img.shields.io/badge/Elasticsearch-8.19-005571?style=flat-square&logo=elasticsearch&logoColor=white)](https://www.elastic.co/)
[![Beszel](https://img.shields.io/badge/Beszel-0.21.2-2E7D32?style=flat-square)](https://beszel.dev/)
[![Ubuntu](https://img.shields.io/badge/Ubuntu-22.04_%7C_24.04-E95420?style=flat-square&logo=ubuntu&logoColor=white)](https://ubuntu.com/)

一套面向单台 VPS 的部署配置。每个服务独立成一个 Compose 项目，默认只监听 `127.0.0.1`，只有 Nginx 对公网开放；密码、数据、备份和升级路径都按生产环境的最小要求组织。

## 目录

- [特性](#特性)
- [架构](#架构)
- [服务](#服务)
- [环境要求](#环境要求)
- [快速开始](#快速开始)
- [配置约定](#配置约定)
- [安全模型](#安全模型)
- [日常运维](#日常运维)
- [备份与恢复](#备份与恢复)
- [常见问题](#常见问题)
- [项目结构](#项目结构)
- [文档](#文档)
- [贡献](#贡献)
- [许可证](#许可证)

## 特性

- **单机生产基线**：单节点但按生产标准配置，不依赖 Swarm、Kubernetes 或云托管。
- **最小暴露面**：只有 Nginx 发布 `80/443`；Redis、MySQL、Elasticsearch 全部绑定回环地址。
- **独立生命周期**：每个服务单独启停、单独备份、单独升级，互不牵连。
- **安全默认值**：密码不落仓库、应用独立账号、关闭危险命令和 CORS、提供 TLS 接入路径。
- **可运维**：healthcheck、`restart: unless-stopped`、日志轮转、优雅停止、资源上限。
- **轻量监控**：可选的 Beszel，看 CPU/内存/磁盘/网络和容器指标，不依赖 Prometheus。
- **配置即代码**：Compose、Nginx 模板、MySQL/Redis/ES 配置全部可 review、可回滚。
- **中文文档**：每个服务有独立 README，另有容器网络原理和 Linux 命令速查。

**不包含**：高可用、集群、主从、完整可观测性平台（日志聚合、分布式追踪）、CI/CD。需要这些能力时，应在此基础上另行搭建。

## 架构

```mermaid
flowchart LR
    U[Internet] -->|80 / 443| N[Nginx]
    N -->|web-net| A[Website]
    A -->|redis-net| R[(Redis)]
    A -->|mysql-net| M[(MySQL)]
    A -->|es-net| E[(Elasticsearch)]
```

- Nginx 是唯一公网入口，负责 TLS、静态文件和反向代理。
- 网站容器加入 `web-net`，通过 Docker DNS 用 `web:3000` 这类服务名访问。
- 网站再分别加入 `redis-net`、`mysql-net`、`es-net`，访问对应基础设施。
- 如果网站是静态站，Nginx 可以直接托管文件，不需要网站容器。
- Beszel 是旁路监控，不参与请求链路；通过只读 Docker socket 读取容器指标，面板只绑本机。

## 服务

| 服务 | 版本 | 职责 | 对外暴露 | 网络 | 文档 |
| --- | --- | --- | --- | --- | --- |
| Nginx | `nginx:stable-alpine` | TLS、反向代理、静态文件 | `80`、`443` | `web-net` | [README](nginx/README.md) |
| Redis | `redis:7.4-alpine` | 缓存、会话 | `127.0.0.1:6379` | `redis-net` | [README](redis/README.md) |
| MySQL | `mysql:8.4`（LTS） | 业务数据库 | `127.0.0.1:3306` | `mysql-net` | [README](mysql/README.md) |
| Elasticsearch | `8.19.8` | 全文搜索 | `127.0.0.1:9200` | `es-net` | [README](elasticsearch/README.md) |
| Beszel | `0.21.2` | 资源监控 | `127.0.0.1:8090` | host + bridge | [README](beszel/README.md) |

版本策略：

- Redis 跟随 7.4 系列的小版本补丁。
- MySQL 使用 8.4 LTS；`mysql:8.4` 会跟随 LTS 补丁，需要完全可复现时固定到具体版本。
- Elasticsearch 固定到 `8.19.8`，升级前先确认客户端兼容。
- Nginx 跟随 `stable-alpine`；需要可复现时固定具体版本。
- Beszel Hub/Agent 固定同一版本（当前 `0.21.2`），不要只升级其中一个。

## 环境要求

| 项目 | 要求 |
| --- | --- |
| 系统 | Linux，推荐 Ubuntu 22.04 / 24.04 |
| Docker | Docker Engine + Docker Compose v2（`docker compose`） |
| 内存 | 建议 8 GB；4 GB 需下调各服务内存 |
| 磁盘 | 建议 20 GB 以上（镜像、索引、数据库、备份） |
| 架构 | x86_64；ARM64 需确认各镜像可用 |
| 域名 | 可选；配置 HTTPS 时需要 |

资源默认上限：

| 服务 | `mem_limit` | 关键参数 |
| --- | --- | --- |
| Nginx | 256m | 反向代理和 TLS |
| Redis | 512m | `maxmemory 256mb` |
| MySQL | 1g | `innodb_buffer_pool_size 256M` |
| Elasticsearch | 2g | JVM 堆 `1g` |
| Beszel | 256m + 128m | Hub / Agent |

内存不足时，优先下调 Elasticsearch 堆和 MySQL 缓冲池，或不要把所有服务放在同一台机器上。

## 快速开始

### 1. 获取代码

```bash
git clone https://github.com/handsometaoa/env-deploy.git
cd env-deploy
```

### 2. 初始化宿主机

Elasticsearch 必须先设置：

```bash
sudo sysctl -w vm.max_map_count=262144
echo 'vm.max_map_count=262144' | sudo tee -a /etc/sysctl.conf
sudo sysctl -p
```

Redis 可选优化：

```bash
sudo sysctl -w vm.overcommit_memory=1
echo 'vm.overcommit_memory=1' | sudo tee -a /etc/sysctl.conf
```

### 3. 启动服务

每个服务都需要先准备 `.env`（Nginx 有默认值，可选用）。以 Redis 为例：

```bash
cd redis
cp .env.example .env
openssl rand -hex 32      # 填入 .env 的 REDIS_PASSWORD
chmod 600 .env
./run.sh
docker compose ps
```

其他服务的变量和步骤见各自 README：

| 服务 | 关键变量 | 启动 |
| --- | --- | --- |
| Nginx | `APP_HOST`、`APP_PORT`、`SERVER_NAME`、`CERT_NAME` | `cd nginx && ./run.sh` |
| Redis | `REDIS_PASSWORD` | `cd redis && ./run.sh` |
| MySQL | `MYSQL_ROOT_PASSWORD`、`MYSQL_PASSWORD` | `cd mysql && ./run.sh` |
| Elasticsearch | `ELASTIC_PASSWORD` | `cd elasticsearch && ./run.sh` |
| Beszel | `BESZEL_KEY`、`BESZEL_TOKEN`（第二步） | `cd beszel && ./run.sh`，配置后 `./run.sh agent` |

> 使用 Nginx 时先启动它，它会创建 `web-net`；网站容器再以 external 网络加入。也可以在启动网站前手动执行 `docker network create web-net`。

## 配置约定

| 约定 | 说明 |
| --- | --- |
| **只绑定回环** | 除 Nginx 的 `80/443` 外，所有端口都是 `127.0.0.1:xxxx` |
| **容器用服务名** | `redis:6379`、`mysql:3306`、`elasticsearch:9200`，不写容器 IP |
| **密码进 `.env`** | `.env` 已被 git 忽略；缺少必填变量时 Compose 直接报错 |
| **数据在 `./data`** | 每个服务独立目录，纳入备份 |
| **统一运维能力** | healthcheck、`restart: unless-stopped`、日志轮转、`stop_grace_period` |
| **不做多余提权** | 不使用 `privileged: true`，不发布无关端口 |
| **LF 换行** | `.gitattributes` 强制文本文件使用 LF，避免 `bash\r` |

MySQL 和 Elasticsearch 的初始化变量只在数据目录为空时生效，之后改 `.env` 不会自动修改已初始化的账号密码。详见各服务 README。

## 安全模型

默认只开放一个入口：

```text
Internet
   │  80 / 443
   ▼
Nginx
   │  内部 Docker 网络
   ├── Website
   ├── Redis     127.0.0.1:6379
   ├── MySQL     127.0.0.1:3306
   └── ES        127.0.0.1:9200
```

内置的安全措施：

- Redis：密码认证、禁用 `FLUSHALL` / `FLUSHDB` / `KEYS` / `DEBUG`。
- MySQL：网站使用独立账号，关闭 X Protocol 和 `local_infile`。
- Elasticsearch：开启认证、关闭 CORS、禁止通配符删除索引。
- Nginx：隐藏版本号、限制请求体大小、TLS 段落和 certbot 流程已就绪。
- Beszel：面板只绑 `127.0.0.1`，Agent 不开放 TCP 端口，Docker socket 只读挂载。
- 所有服务：日志轮转、资源上限、不使用 `privileged` 模式。

调试远程服务时不要开放公网端口，使用 SSH 隧道：

```bash
ssh -L 6379:127.0.0.1:6379 user@服务器   # Redis
ssh -L 3306:127.0.0.1:3306 user@服务器   # MySQL
ssh -L 9200:127.0.0.1:9200 user@服务器   # Elasticsearch
```

云安全组只应开放 `22/80/443`。

## 日常运维

```bash
# 状态
docker compose ps

# 日志
docker compose logs -f --tail 200

# 健康检查
docker inspect --format '{{.State.Health.Status}}' redis

# 重建并应用配置
docker compose up -d --build

# 停止但保留数据
docker compose stop
docker compose down
```

> ⚠️ 不要在生产环境执行 `docker compose down -v`。`-v` 会删除 Compose 管理的命名卷，生产脚本里不应出现。

Nginx 的模板在容器启动时渲染；修改模板或 `.env` 后需要：

```bash
cd nginx
docker compose up -d --force-recreate
```

升级前先备份。各服务的升级注意事项见其 README；跨大版本时不要直接复用旧数据目录。

## 备份与恢复

| 服务 | 推荐方式 |
| --- | --- |
| Redis | `BGSAVE` 后复制 `dump.rdb`，或停止容器后冷备 `data/` |
| MySQL | `mysqldump --single-transaction --routines --triggers --events` |
| Elasticsearch | 快照 API，或停止容器后冷备 `data/` |
| Beszel | 停止 Hub 后打包 `beszel_data/` 和 `.env`（含 KEY/TOKEN） |
| Nginx | 配置在仓库中；TLS 证书在宿主机的 `/etc/letsencrypt` |

原则：

1. 不要直接复制运行中的数据库数据目录。
2. 备份要落到另一块磁盘、另一台机器或对象存储。
3. 定期实际演练一次恢复，而不是只确认备份文件存在。

具体命令见 [MySQL](mysql/README.md)、[Redis](redis/README.md)、[Elasticsearch](elasticsearch/README.md) 的 README。

## 常见问题

**为什么不把所有服务写进一个 compose 文件？**

单机场景下也可以，但拆开后每个服务可以独立重启、备份和升级，误操作 `down` 的影响范围更小；网络也按服务隔离，只有需要通信的容器才加入对应网络。

**这套配置能直接用于生产吗？**

它提供了单机生产的最小基线：安全默认值、持久化、健康检查、备份路径和升级说明。真正上线还需要域名和 TLS、监控告警、定期备份演练、系统补丁和故障预案。单节点本身是单点故障。

**网站不在 Docker 里怎么办？**

用宿主机 `apt install nginx` 反向代理到网站端口即可，不需要本仓库的 Nginx 容器。如果坚持用容器 Nginx，需要 `host.docker.internal` 和 `extra_hosts`，详见 [nginx/README.md](nginx/README.md)。

**为什么端口只绑定 `127.0.0.1`？**

公网暴露的 Redis / MySQL / Elasticsearch 会在很短时间内被扫描和爆破。容器之间通过 Docker 网络通信，不需要走宿主机公网端口；外部调试用 SSH 隧道。原理见 [redis/docs/networking.md](redis/docs/networking.md)。

**内存不够怎么办？**

按服务 README 下调 Elasticsearch 堆、MySQL 缓冲池和 Redis `maxmemory`，或拆分到不同机器。2 GB 机器不建议同时运行全部服务。

**数据目录提示权限错误？**

Redis / MySQL / Elasticsearch 镜像以非 root 用户运行；`run.sh` 会创建数据目录，必要时按各 README 执行 `chown`。不要用 `chmod -R 777` 解决权限问题。

## 项目结构

```text
env-deploy/
├── nginx/                  # TLS、反向代理、静态文件
│   ├── docker-compose.yml
│   ├── templates/default.conf.template
│   ├── .env.example
│   └── run.sh
├── redis/                  # 缓存、会话
│   ├── docker-compose.yml
│   ├── conf/redis.conf
│   ├── docs/networking.md  # 容器网络与 127.0.0.1 原理
│   ├── .env.example
│   └── run.sh
├── mysql/                  # 业务数据库
│   ├── docker-compose.yml
│   ├── Dockerfile
│   ├── conf/my.cnf
│   ├── .env.example
│   └── run.sh
├── elasticsearch/          # 全文搜索
│   ├── docker-compose.yml
│   ├── config/elasticsearch.yml
│   ├── .env.example
│   └── run.sh
├── beszel/                 # 资源监控
│   ├── docker-compose.yml
│   ├── .env.example
│   └── run.sh
├── docs/
│   ├── linux-commands.md    # 常用 Linux 命令速查
│   ├── react-deployment.md  # React 部署指南
│   └── app-automated-deployment.md  # 前后端 CI/CD
├── .gitattributes
└── README.md
```

## 文档

| 文档 | 内容 |
| --- | --- |
| [nginx/README.md](nginx/README.md) | 接入网站容器、HTTPS/certbot、静态站、排错 |
| [redis/README.md](redis/README.md) | 持久化、备份、内存策略、生产命令限制 |
| [mysql/README.md](mysql/README.md) | 初始化账号、备份恢复、字符集、内存调优 |
| [elasticsearch/README.md](elasticsearch/README.md) | 单节点安全配置、磁盘/内存、备份与升级 |
| [beszel/README.md](beszel/README.md) | 资源监控部署、Unix socket 接入、备份与升级 |
| [redis/docs/networking.md](redis/docs/networking.md) | `bind`、`ports`、`127.0.0.1` 与容器网络 |
| [docs/linux-commands.md](docs/linux-commands.md) | 服务器日常命令、Docker 运维、危险命令清单 |
| [docs/react-deployment.md](docs/react-deployment.md) | React SPA/SSR 部署、Nginx 缓存、安全头与排错 |
| [docs/app-automated-deployment.md](docs/app-automated-deployment.md) | 前后端 CI/CD 选型、镜像发布、回滚与数据库迁移 |

## 贡献

欢迎提 Issue 和 PR，但请保持这个仓库的定位：**单机、可读、可维护，不引入不必要的复杂性**。

提交前请确认：

- 不包含真实密码、证书、私钥或 `data/` 数据
- `docker compose config` 能通过
- 文本文件使用 LF（仓库已配置 `.gitattributes`）
- 修改行为时同步更新对应 README
- 新增服务时说明端口、网络、数据目录和备份方式

## 许可证

本仓库是个人部署配置与文档，**当前未声明开源许可证**。如果你希望复用、分发或用于商业项目，请先联系作者。

如果计划正式开源，建议补充 `LICENSE`（如 MIT 或 Apache-2.0），再在 README 中加入对应徽章。

---

如果这套配置对你有帮助，欢迎点一个 Star。
