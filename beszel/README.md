# Beszel 单机监控（Docker Compose）

轻量资源监控：Hub 提供 Web 面板和历史数据，Agent 采集宿主机与 Docker 容器指标。

## 架构

```text
浏览器 ──SSH 隧道──▶ 127.0.0.1:8090
                         │
                    Beszel Hub（SQLite）
                         │
                  ./beszel_socket/beszel.sock
                         │
                    Beszel Agent（host 网络）
                         │
                /var/run/docker.sock（只读）
```

- Hub 只绑定 `127.0.0.1:8090`，不对公网开放。
- Agent 不开放 TCP 端口，通过共享目录里的 Unix socket 与 Hub 通信。
- Agent 使用 `network_mode: host` 读取宿主机网络和系统指标。
- Agent 只读挂载 Docker socket，用来显示容器 CPU/内存/网络。

## 目录结构

```
beszel/
├── docker-compose.yml
├── .env.example
├── .gitignore
├── run.sh
├── README.md
├── beszel_data/          # Hub 的 SQLite 和历史数据，需备份
├── beszel_agent_data/    # Agent 数据
└── beszel_socket/        # Hub/Agent 共享的 Unix socket
```

`beszel_data/`、`beszel_agent_data/`、`beszel_socket/` 都是运行时目录，已被 git 忽略。

## 快速开始

### 1. 启动 Hub

```bash
cd beszel
cp .env.example .env
chmod 600 .env
./run.sh              # 只启动 Hub
docker compose ps     # 应显示 healthy
```

### 2. 通过 SSH 隧道打开面板

```bash
ssh -L 8090:127.0.0.1:8090 user@服务器
```

浏览器访问 `http://localhost:8090`。首次打开会要求创建管理员账号。

> 不要为了省事把 `8090` 改成 `0.0.0.0:8090`。管理面板应该只通过 SSH 隧道或 Tailscale 访问。

### 3. 在面板中添加本机

1. 点击 **Add System**。
2. 如果界面有 **Unix socket** 选项就选它；如果只看到 **Docker / 二进制** 两个标签，选择 **Docker**，并把 Host/IP 直接填成 socket 路径。Unix socket 模式下端口 `45876` 不使用 TCP，保留默认即可。
3. 名称随便填，例如 `vps-1`。
4. 复制面板生成的公钥和令牌，填入 `.env`：

   ```dotenv
   BESZEL_KEY="ssh-ed25519 AAAA... beszel"
   BESZEL_TOKEN="面板生成的 token"
   ```

   `KEY` 含空格，建议用引号包起来；`TOKEN` 也建议加引号。这两个值都是敏感信息，不要提交。

5. Host/IP 填：

   ```text
   /beszel_socket/beszel.sock
   ```

6. 点击 **Add System** 保存。

### 4. 启动 Agent

```bash
./run.sh agent
docker compose --profile agent ps
```

Hub 和 Agent 都显示 `Up` 后，回到面板，系统状态应变成绿色，并开始出现 CPU、内存、磁盘、网络和容器指标。

Agent 配置未填好时会启动失败并反复重启，先看日志：

```bash
docker logs --tail 100 beszel-agent
```

## 配置说明

| 配置 | 值 | 原因 |
| --- | --- | --- |
| `APP_URL` | `http://127.0.0.1:8090` | 浏览器访问地址；影响面板里的链接和密码重置 |
| `ports` | `127.0.0.1:8090:8090` | 管理面板不对公网开放 |
| `LISTEN` | `/beszel_socket/beszel.sock` | Hub/Agent 通过 Unix socket 通信，不暴露 Agent 端口 |
| `HUB_URL` | `http://127.0.0.1:8090` | Agent 使用 host 网络，可直接访问宿主机回环端口 |
| `KEY` / `TOKEN` | 来自面板 | Agent 认证凭据，必须与 Hub 生成的系统一致 |
| `network_mode: host` | Agent | 读取宿主机网络和系统指标 |
| `/var/run/docker.sock` | 只读挂载 | 显示容器指标 |
| `image` | `0.21.2` | Hub 与 Agent 版本必须一致 |
| `mem_limit` | Hub 256m / Agent 128m | 个人服务器足够，实际占用通常更低 |

### Hub 和 Agent 的版本

`docker-compose.yml` 中两个镜像都固定为 `0.21.2`。升级时**同时修改两个 tag**，不要只升其中一个。

## 安全说明

- Hub 只监听 `127.0.0.1:8090`，公网不可达。
- Agent 不使用 TCP 端口，只通过共享 socket 和 Hub 通信。
- Docker socket 是只读挂载，但仍然是高权限接口；不要换成来源不明的 Agent 镜像。
- `.env` 包含 `KEY`/`TOKEN`，权限保持 `600`，不要提交。
- `beszel_data/` 里包含管理员账号、系统配置和 Hub 的私钥，备份时按敏感数据对待。
- 如果要通过 Nginx 暴露面板，必须加 HTTPS 和额外认证；更推荐 Tailscale / WireGuard / SSH 隧道。

## 日常运维

```bash
# 状态
docker compose ps
docker compose --profile agent ps

# 日志
docker compose logs -f --tail 200 beszel
docker compose logs -f --tail 200 beszel-agent

# 健康状态
docker inspect --format '{{.State.Health.Status}}' beszel

# 停止
docker compose stop                       # 只停 Hub
docker compose --profile agent down       # 停止并移除 Hub + Agent
```

注意：只执行 `docker compose down` 不会移除带 `agent` profile 的 Agent 容器；要连 Agent 一起清理，使用 `docker compose --profile agent down`。

### 备份

```bash
docker compose stop
tar czf "backup/beszel-$(date +%F).tar.gz" \
  beszel_data beszel_agent_data .env
docker compose start
```

`.env` 和 `beszel_data/` 含敏感信息，备份文件要加密或放在受控位置。

### 升级

```bash
# 1. 先备份
# 2. 同时修改 compose 里 Hub 和 Agent 的 image tag
docker compose --profile agent pull
docker compose --profile agent up -d
```

升级前确认 Hub 与 Agent 版本一致；跨较大版本时先看官方 release notes。

## 常见问题

**Agent 一直重启 / 面板不绿**

- `.env` 的 `KEY`、`TOKEN` 是否与面板生成的完全一致
- `KEY` 是否用引号包住（含空格）
- 系统 Host/IP 是否是 `/beszel_socket/beszel.sock`
- `./beszel_socket` 是否同时挂载到 Hub 和 Agent
- `docker logs beszel-agent` 里是否有认证失败或 socket 错误

**`http://localhost:8090` 打不开**

- Hub 是否 `healthy`：`docker compose ps`
- SSH 隧道是否还开着
- 端口是否被占用：`ss -lntp | grep 8090`

**看不到 Docker 容器指标**

- 确认 `/var/run/docker.sock` 已挂载且为可读
- 修改挂载后重启 Agent：`./run.sh agent`

**指标像是容器的而不是宿主机的**

- Agent 必须使用 `network_mode: host`
- 该模式面向 Linux 服务器；在 Docker Desktop 上行为不同

**面板里的链接或密码重置地址不对**

- 修改 `.env` 的 `APP_URL` 为浏览器实际访问的地址，然后 `docker compose up -d --force-recreate`

**磁盘被 Beszel 数据占满**

- 在面板中调整历史数据保留时间，或清理 `beszel_data/` 中过旧的数据
- 升级/清理前先备份

## 相关文档

- 根目录 [README](../README.md)
- [Linux 命令速查](../docs/linux-commands.md)
- Beszel 官方文档：<https://beszel.dev>
