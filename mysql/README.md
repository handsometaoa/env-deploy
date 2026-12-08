# MySQL 单机部署（Docker Compose）

个人网站场景的单节点生产配置：MySQL 8.4 LTS、应用独立账号、只监听本机、持久化、健康检查和日志轮转。

## 目录结构

```
mysql/
├── docker-compose.yml   # 服务编排
├── Dockerfile           # 把 my.cnf 以 644 复制进镜像
├── conf/my.cnf          # MySQL 配置（密码不在这里）
├── .env.example         # 密码模板，复制为 .env 使用
├── .dockerignore        # 构建上下文排除 .env、data/ 等
├── .gitignore           # 忽略 .env、data/、logs/、backup/
├── run.sh               # 部署脚本
└── data/                # 运行时生成，存数据库文件，需备份
```

## 快速开始

```bash
cd mysql
cp .env.example .env

# 生成两个强密码，分别填入 MYSQL_ROOT_PASSWORD / MYSQL_PASSWORD
openssl rand -hex 24
openssl rand -hex 24

chmod 600 .env
./run.sh            # 构建包含 my.cnf 的镜像并启动
docker compose ps   # 等待 STATUS 变成 healthy
```

首次启动会初始化数据目录并创建 `MYSQL_USER` 账号，通常需要 20～40 秒。默认**不建库**：`MYSQL_DATABASE` 留空，库和授权按下一节手动创建。

## 建库与授权

`MYSQL_DATABASE` 默认留空，初始化时不创建任何数据库。需要几个库就手动建几个，并且只把对应库的权限授予对应账号。

先为每个库生成一个密码（只含字母和数字，避免 shell 和连接串的转义问题）：

```bash
openssl rand -hex 24   # site 库账号密码
openssl rand -hex 24   # blog 库账号密码
```

进入数据库：

```bash
docker compose exec mysql mysql -uroot -p
```

执行下面的 SQL，把 `站点密码`、`博客密码` 换成刚生成的值：

```sql
-- site 库
CREATE DATABASE site CHARACTER SET utf8mb4;
CREATE USER IF NOT EXISTS 'site'@'%' IDENTIFIED BY '站点密码';
ALTER USER 'site'@'%' IDENTIFIED BY '站点密码';
GRANT ALL PRIVILEGES ON site.* TO 'site'@'%';

-- blog 库
CREATE DATABASE blog CHARACTER SET utf8mb4;
CREATE USER IF NOT EXISTS 'blog'@'%' IDENTIFIED BY '博客密码';
ALTER USER 'blog'@'%' IDENTIFIED BY '博客密码';
GRANT ALL PRIVILEGES ON blog.* TO 'blog'@'%';
```

校验授权：

```sql
SHOW GRANTS FOR 'site'@'%';
SHOW GRANTS FOR 'blog'@'%';
```

应看到包含 `ALL PRIVILEGES ON site.*` 的授权记录。连接测试：

```bash
docker compose exec mysql mysql -usite -p -D site -e 'SELECT DATABASE(), CURRENT_USER();'
```

`-p` 后不要跟密码（会提示输入），否则密码会留在 shell history 里。

说明：

- `site` 账号通常已由 `.env` 的 `MYSQL_USER` 在首次初始化时创建。`CREATE USER IF NOT EXISTS` 遇到已存在的账号不会报错，但也**不会改密码**，所以紧跟一句 `ALTER USER` 把密码统一成这里写的值。
- 这里设置的密码必须和 `.env` 里的 `MYSQL_PASSWORD` 一致，否则应用用 `.env` 的密码会连不上。改密码要两边一起改：数据库执行 `ALTER USER`，同时更新 `.env`（改 `.env` 本身不会改数据库里的密码）。
- 一个应用一个库、一个账号，别让多个应用共用一个账号。
- 只建账号不建库时，账号初始**没有任何权限**。能连上，但查询会报 `Access denied`，必须先 `GRANT`。
- `GRANT` 立即生效，不需要 `FLUSH PRIVILEGES`（只有直接改 `mysql` 系统表才需要）。
- 不要把这些真实密码提交进 git。README 里只保留占位符，真实值放进各应用自己的配置文件。
- 想改成初始化时自动建一个库，在 `.env` 里设置 `MYSQL_DATABASE=site`（只对空的 `data/` 生效）。要自动建多个库，需要另加初始化 SQL：把 `.sql` 放进镜像的 `/docker-entrypoint-initdb.d`（本项目默认不配置该目录，按需在 Dockerfile 里 `COPY`）。

## 网站应用如何连接

### 情况一：应用直接跑在宿主机

```text
host: 127.0.0.1
port: 3306
database: 自己创建的库名（本项目默认不自动建库）
username: `.env` 中的 `MYSQL_USER`（默认 site）
password: `.env` 中的 `MYSQL_PASSWORD`
```

### 情况二：应用在另一个 Docker Compose 项目里

本项目的网络固定命名为 `mysql-net`，应用侧接入即可：

```yaml
services:
  web:
    networks:
      - default
      - mysql-net

networks:
  mysql-net:
    external: true
```

连接地址为 `mysql:3306`，数据库、账号和密码同上。

> 不要为了省事把端口改成 `"3306:3306"`。公网暴露的 MySQL 会被持续爆破；云安全组也不要放行 3306。容器网络与 `127.0.0.1` 的原理见 [../redis/docs/networking.md](../redis/docs/networking.md)。

## 关键配置说明

| 配置 | 值 | 原因 |
| --- | --- | --- |
| `image` | `personal-site-mysql:8.4`（基于 `mysql:8.4`） | 8.4 是 LTS 版本，持续接收安全补丁；配置通过镜像固化 |
| `MYSQL_ROOT_PASSWORD` | 来自 `.env` | root 仅用于管理，网站使用独立账号 |
| `MYSQL_USER` / `MYSQL_PASSWORD` | 来自 `.env` | 应用账号；未设置 `MYSQL_DATABASE` 时初始无权限，需手动 `GRANT` |
| `ports` | `127.0.0.1:3306:3306` | 只有本机能连，公网不可达 |
| `bind-address` | `0.0.0.0` | 容器内监听所有网卡，便于 Docker 转发 |
| `innodb_buffer_pool_size` | `256M` | 容器 1g 内存下的保守值，热点数据缓存 |
| `innodb_flush_log_at_trx_commit` | `1` | 每次提交都落盘，保证不丢已提交事务 |
| `sync_binlog` | `1` | 每次提交同步 binlog，保证主从/PITR 一致性 |
| `binlog_expire_logs_seconds` | `604800` | binlog 只保留 7 天，防止磁盘被占满 |
| `mysqlx` | `OFF` | 关闭 33060 X Protocol，减少攻击面 |
| `local_infile` | `OFF` | 禁止客户端 `LOAD DATA LOCAL INFILE` |
| `slow_query_log` | `ON` + `log_output=TABLE` | 记录超过 1 秒的 SQL，写表避免容器内文件权限问题 |
| `character-set-server` | `utf8mb4` | 完整 Unicode，支持 emoji |
| `default-time-zone` | `+08:00` | 用偏移量，不依赖 `mysql.time_zone` 表 |
| `healthcheck` | `mysqladmin ping` | 容器状态能真实反映 MySQL 可用性 |

### 为什么用自定义镜像

MySQL 会**忽略 world-writable 的配置文件**。Windows Docker Desktop 的 bind mount 会把 `my.cnf` 呈现成 `0777`，Compose 的 `configs` 在非 Swarm 模式下也是 bind 挂载，同样会被忽略，日志里会出现：

```text
World-writable config file '/etc/mysql/conf.d/my.cnf' is ignored.
```

所以本项目用一层很薄的 Dockerfile，把 `my.cnf` 复制进镜像并固定为 `644`，Linux 和 Windows 行为一致。

修改 `conf/my.cnf` 后必须重新构建：

```bash
./run.sh
# 等价于
docker compose up -d --build
```

### 内存怎么调

| 服务器内存 | `innodb_buffer_pool_size` | `mem_limit` |
| --- | --- | --- |
| 2 GB | `128M` | `512m` |
| 4 GB | `256M` | `1g` |
| 8 GB | `512M`～`1G` | `2g` |

如果服务器同时跑 Redis、Elasticsearch 和网站，MySQL 不要占太满，优先保证系统和其他服务有可用内存。

## 数据目录与权限

MySQL 官方镜像以 **uid 999** 运行。首次启动时入口脚本会以 root 修正 `/var/lib/mysql` 的属主，所以正常情况直接启动即可。

如果出现 `Permission denied`：

```bash
sudo chown -R 999:999 data
```

## 备份与恢复

### 逻辑备份（推荐，可在线做）

```bash
mkdir -p backup
# 库名按实际情况列出，只备份业务库
docker compose exec -T mysql sh -c \
  'mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" \
   --single-transaction --routines --triggers --events \
   --databases site blog' \
  | gzip > "backup/mysql-$(date +%F).sql.gz"
```

- `--databases site blog`：库名按实际修改，漏掉的库不会被备份。要连系统库、用户和授权一起备，可换成 `--all-databases`（恢复时会覆盖这些表，仅建议同版本整机恢复）。
- `--single-transaction`：InnoDB 一致性快照，不锁表
- 建议放进宿主机 cron 每天执行，并把 `backup/` 同步到另一台机器或对象存储

恢复：

```bash
gunzip -c backup/mysql-2026-12-08.sql.gz \
  | docker compose exec -T mysql sh -c \
    'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"'
```

### 冷备（停止容器后打包）

```bash
docker compose stop mysql
sudo tar czf "backup/mysql-data-$(date +%F).tar.gz" data
docker compose start mysql
```

**不要直接复制运行中的 `data/`**，InnoDB 文件可能不一致。恢复冷备时先停容器、清空 `data/`、解压后再启动。

## 首次初始化与密码修改

`MYSQL_ROOT_PASSWORD`、`MYSQL_DATABASE`、`MYSQL_USER`、`MYSQL_PASSWORD` **只在 data 目录为空时生效**。其中 `MYSQL_DATABASE` 默认为空（不建库），设置后才在初始化时建库。数据库初始化后再改 `.env`，不会修改已有密码，还可能导致健康检查失败。

修改密码要进数据库执行：

```bash
docker compose exec mysql mysql -uroot -p
```

```sql
ALTER USER 'root'@'%' IDENTIFIED BY '新的root密码';
ALTER USER 'site'@'%' IDENTIFIED BY '新的应用密码';
FLUSH PRIVILEGES;
```

然后同步更新 `.env`，再 `docker compose up -d --force-recreate`。

## 日常运维

```bash
# 日志
docker logs -f --tail 200 mysql

# 健康状态
docker inspect --format '{{.State.Health.Status}}' mysql

# 连接数 / 运行状态
docker compose exec mysql mysql -uroot -p -e 'SHOW STATUS LIKE "Threads_connected";'
docker compose exec mysql mysql -uroot -p -e 'SHOW VARIABLES LIKE "max_connections";'

# 慢查询（记录在 mysql.slow_log 表）
docker compose exec mysql mysql -uroot -p -e \
  'SELECT start_time, query_time, sql_text FROM mysql.slow_log ORDER BY start_time DESC LIMIT 20;'

# 清空慢日志表
docker compose exec mysql mysql -uroot -p -e 'TRUNCATE TABLE mysql.slow_log;'
```

### 升级

```bash
# 拉取新的 mysql:8.4 基础镜像并重建自定义镜像
docker compose build --pull
docker compose up -d
```

8.4 是小版本 LTS，可直接升级补丁。跨大版本（如 9.x）前必须：

1. 做逻辑备份或冷备
2. 阅读官方升级说明，确认应用客户端兼容
3. MySQL 不支持降级数据目录

### 关于客户端兼容性

MySQL 8.4 默认使用 `caching_sha2_password`，并默认禁用 `mysql_native_password`。很老的客户端（旧版 Navicat、旧 PHP 驱动等）可能连不上，应升级客户端，而不是把认证方式降级。

## 安全清单

- 端口保持 `127.0.0.1` 绑定，公网不可达；云安全组不要放行 3306。
- 网站使用 `MYSQL_USER`，不要用 root；并只 `GRANT` 它自己需要的库。
- root 默认允许从任意主机连接（`root@'%'`），但端口只在本机回环，实际只有本机/容器网络可达；不要改成 `"3306:3306"`。
- 密码使用 `openssl rand -hex 24` 生成，`.env` 权限 600 且不入库。
- `local_infile` 已关闭，`mysqlx` 已关闭。
- 需要跨机器访问时，优先 SSH 隧道，不要开公网端口：

  ```bash
  ssh -L 3306:127.0.0.1:3306 user@服务器
  ```

  然后本地连 `127.0.0.1:3306`。MySQL 8 自带自签 TLS 证书，如确需直连可开启 `require_secure_transport=ON`，但 SSH 隧道更简单。

## 常见问题

**容器一直 unhealthy / 启动失败**：先看 `docker logs mysql`。常见原因是 `.env` 缺变量、`data/` 权限不对，或 `my.cnf` 里写了当前版本不支持的参数。

**`Access denied for user`**：确认用户名/密码与 `.env` 一致；注意这些变量只在首次初始化生效，之后改 `.env` 不会改数据库里的密码。默认不建库，若账号还没 `GRANT` 任何库，也会报这个错，先执行上一节的授权 SQL。

**磁盘被 binlog 占满**：`binlog_expire_logs_seconds` 已设为 7 天；如果业务写入量很大，可再调小或定期清理。

**连接数打满**：`max_connections=200`，先排查应用是否泄漏连接；不要盲目调大，连接也会占内存。

**中文乱码 / emoji 存不进去**：确认库、表、连接都使用 `utf8mb4`；服务端已默认 `utf8mb4`，老表可能是历史字符集，需要单独转换。

**内存不足被 OOM Kill**：下调 `innodb_buffer_pool_size` 和 `mem_limit`，并确认服务器没有同时跑太多服务。

**本地 Windows 的 `data/` 不要直接拷到 Linux**：Windows 的 bind mount 是大小写不敏感文件系统，MySQL 会把 `lower_case_table_names` 初始化为 `2`；Linux 通常是 `0`。迁移请用 `mysqldump`，不要复制整个数据目录。
