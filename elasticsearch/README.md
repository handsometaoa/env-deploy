# Elasticsearch 单机部署（Docker Compose）

个人网站搜索场景的单节点生产配置：单实例、开启安全认证、只监听本机、固定堆内存、带健康检查和日志轮转。

## 目录结构

```
elasticsearch/
├── docker-compose.yml          # 服务编排
├── config/elasticsearch.yml    # ES 配置（密码不在这里）
├── .env.example                # 密码模板，复制为 .env 使用
├── .gitignore                  # 忽略 .env、data/、logs/、backup/
├── run.sh                      # 部署脚本
└── data/                       # 运行时生成，存索引数据，需备份
```

## 快速开始

**服务器建议至少 2 GB 内存，4 GB 更稳妥。**

```bash
cd elasticsearch
cp .env.example .env
# 生成强密码并填入 .env 的 ELASTIC_PASSWORD
openssl rand -hex 24

./run.sh          # 等价于 docker compose up -d
docker compose ps # STATUS 应显示 healthy
```

首次启动需要初始化安全配置和索引，健康检查有 90 秒 `start_period`，耐心等待。

### 必须先在宿主机设置（否则 ES 会启动失败）

```bash
# 临时生效
sudo sysctl -w vm.max_map_count=262144

# 永久生效
echo 'vm.max_map_count=262144' | sudo tee -a /etc/sysctl.conf
sudo sysctl -p
```

报错通常是：

```text
max virtual memory areas vm.max_map_count [65530] is too low, increase to at least [262144]
```

## 网站应用如何连接

### 情况一：应用直接跑在宿主机

```text
地址：http://127.0.0.1:9200
用户名：elastic
密码：.env 中的 ELASTIC_PASSWORD
```

示例：

```bash
curl -u "elastic:$ELASTIC_PASSWORD" http://127.0.0.1:9200/_cluster/health?pretty
```

### 情况二：应用在另一个 Docker Compose 项目里

本项目的网络固定命名为 `es-net`，应用侧接入即可：

```yaml
services:
  web:
    networks:
      - default
      - es-net

networks:
  es-net:
    external: true
```

连接地址为：

```text
http://elasticsearch:9200
```

> 不要为了省事把端口改成 `"9200:9200"`。ES 暴露公网后会被扫描和尝试入侵；云安全组也不要放行 9200/9300。容器网络与 `127.0.0.1` 的原理见 [../redis/docs/networking.md](../redis/docs/networking.md)。

## 关键配置说明

| 配置 | 值 | 原因 |
| --- | --- | --- |
| `image` | `docker.elastic.co/...:8.19.8` | 固定版本，8.x 客户端兼容性好；升级前先看下文 |
| `ELASTIC_PASSWORD` | 来自 `.env` | 首次启动初始化 `elastic` 用户密码，不写进仓库 |
| `ports` | `127.0.0.1:9200:9200` | 只有本机能连，公网不可达；不发布 9300 |
| `discovery.type` | `single-node` | 单节点模式，避免选主和副本 unassigned |
| `ES_JAVA_OPTS` | `-Xms1g -Xmx1g` | 堆内存固定，避免动态调整带来的停顿 |
| `mem_limit` | `2g` | 必须大于堆内存，给 Lucene 和堆外内存留余量 |
| `bootstrap.memory_lock` | `true` + `ulimits.memlock` | 防止堆内存被换出到磁盘 |
| `xpack.security.enabled` | `true` | 开启用户名/密码认证 |
| `xpack.security.http.ssl.enabled` | `false` | 仅本机/内网访问，避免自签证书运维成本；跨机器必须开 TLS |
| `action.destructive_requires_name` | `true` | 禁止 `DELETE /_all` 和通配符删除 |
| `http.cors.enabled` | `false` | 不允许浏览器直连 ES，统一走网站后端 |
| `healthcheck` | 带认证请求 `_cluster/health` | 容器状态能真实反映 ES 可用性 |
| `logging` | json-file 10m × 3 | 防止日志无限增长撑爆磁盘 |

### 内存怎么调

堆内存建议是**容器内存上限的 50%**，且 `Xms` 必须等于 `Xmx`：

| 服务器内存 | `ES_JAVA_OPTS` | `mem_limit` |
| --- | --- | --- |
| 2 GB | `-Xms512m -Xmx512m` | `1g` |
| 4 GB | `-Xms1g -Xmx1g` | `2g` |
| 8 GB | `-Xms2g -Xmx2g` | `4g` |

个人网站数据量通常很小，512m ~ 1g 堆足够。**不要超过物理内存的 50%，也不建议超过 31g**（JVM 压缩指针限制）。

## 数据目录与权限

ES 官方镜像以 **uid 1000** 运行。Ubuntu 默认用户通常也是 1000，所以：

```bash
mkdir -p data
```

一般就能直接写。如果容器报 `AccessDeniedException` 或 `Permission denied`：

```bash
sudo chown -R 1000:1000 data
```

`run.sh` 会检查目录是否可写，不可写时会提示这条命令。

## 备份与恢复

**不要直接复制运行中的 `data/`**，文件可能不一致。两种方式：

### 方式一：快照（推荐，可在线做）

先在 `elasticsearch.yml` 里配置 `path.repo`，再注册仓库。个人站更简单的方式是冷备：

### 方式二：停止容器后冷备

```bash
docker compose stop elasticsearch
tar czf "backup/es-data-$(date +%F).tar.gz" data
docker compose start elasticsearch
```

把 `backup/` 同步到另一台机器或对象存储。恢复时停止容器，用备份覆盖 `data/`，再启动。

### 从 7.x 升级过来的注意

ES 8 **不能直接读取 7.x 的数据目录**。如果旧服务器上有 7.13 的数据，需要按 `7.17 → 8.x` 的官方升级路径处理，不能直接把旧 `data/` 挂给 8.x 容器。没有重要数据的话，删掉旧 `data/` 从空库开始最简单。

## 给应用单独建用户（推荐）

不要让网站一直用 `elastic` 超级用户。可以建一个只访问业务索引的用户：

```bash
curl -u "elastic:$ELASTIC_PASSWORD" -X PUT http://127.0.0.1:9200/_security/role/website_role \
  -H 'Content-Type: application/json' -d '{
    "indices": [{
      "names": ["site-*"],
      "privileges": ["read", "write", "create_index", "view_index_metadata"]
    }]
  }'

curl -u "elastic:$ELASTIC_PASSWORD" -X PUT http://127.0.0.1:9200/_security/user/website_user \
  -H 'Content-Type: application/json' -d '{
    "password": "换成一个强密码",
    "roles": ["website_role"]
  }'
```

之后网站使用 `website_user`，`elastic` 只用于管理。

## 日常运维

```bash
# 日志
docker logs -f --tail 200 elasticsearch

# 健康状态
docker inspect --format '{{.State.Health.Status}}' elasticsearch

# 集群 / 节点状态
curl -u "elastic:$ELASTIC_PASSWORD" 'http://127.0.0.1:9200/_cluster/health?pretty'
curl -u "elastic:$ELASTIC_PASSWORD" 'http://127.0.0.1:9200/_cat/nodes?v'

# 磁盘和索引
curl -u "elastic:$ELASTIC_PASSWORD" 'http://127.0.0.1:9200/_cat/indices?v'
curl -u "elastic:$ELASTIC_PASSWORD" 'http://127.0.0.1:9200/_cat/allocation?v'
```

### 修改密码

`ELASTIC_PASSWORD` **只在首次初始化时生效**。集群已初始化后改 `.env` 不会改掉实际密码，还会导致健康检查失败。

正确做法：

```bash
docker compose exec elasticsearch bin/elasticsearch-reset-password -u elastic
```

把新密码写进 `.env`，然后：

```bash
docker compose up -d --force-recreate
```

### 升级

8.x 小版本：

```bash
docker compose pull
docker compose up -d
```

跨大版本（8 → 9）：

1. 先做快照或冷备
2. 确认网站使用的 ES 客户端支持 9.x
3. 按官方升级文档操作，ES 不支持从 9 降级到 8

## 常见问题

**启动失败，日志提示 `vm.max_map_count` 太小**：按上文设置宿主机 `sysctl`。

**启动失败，提示 `memory locking requested for elasticsearch process but memory is not locked`**：确认 compose 的 `ulimits.memlock` 生效；某些虚拟化/容器环境不允许 mlock，可把 `bootstrap.memory_lock` 改成 `false`，但生产环境建议保留并解决宿主机限制。

**容器 unhealthy，日志里有 401**：`.env` 的密码与实际密码不一致。首次启动后请勿随意改 `.env`；需要改密码用 `elasticsearch-reset-password`。

**data 目录权限错误**：`sudo chown -R 1000:1000 data`。

**内存不足 / 容器被 OOM Kill**：调低 `ES_JAVA_OPTS` 和 `mem_limit`，并确认服务器没有同时跑太多服务。

**磁盘满导致索引变只读**：清理旧索引或扩容；可用 `_cat/indices` 查看占用。ES 默认磁盘水位线 85% 开始限制分片分配。
