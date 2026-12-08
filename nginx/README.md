# Nginx 单机部署（Docker Compose）

个人网站的入口层：TLS 终止、反向代理到网站容器。**只有 Nginx 对公网开放 80/443**，Redis / MySQL / Elasticsearch 继续只绑 `127.0.0.1`。

## 架构

```text
公网 80/443
   │
   ▼
Nginx 容器（本目录）
   │  web-net，Docker DNS
   ▼
网站容器 web:3000
   │
   ├── redis:6379
   ├── mysql:3306
   └── elasticsearch:9200
```

## 目录结构

```
nginx/
├── docker-compose.yml
├── templates/
│   └── default.conf.template   # 启动时由 envsubst 渲染
├── .env.example                # 域名、上游地址
├── .gitignore                  # 忽略 .env、certbot/、html/
├── run.sh
├── README.md
└── certbot/www/                # 运行时创建，用于 ACME HTTP-01
```

## 快速开始

```bash
cd nginx
cp .env.example .env
# 修改 APP_HOST / APP_PORT / SERVER_NAME / CERT_NAME
chmod 600 .env

./run.sh
docker compose ps          # 应显示 healthy
curl http://127.0.0.1/healthz   # 返回 ok
```

默认会反代到 `web:3000`。如果网站容器还没启动，访问首页会返回 `502`，这是正常的。

### 网站容器如何接入

Nginx 首次启动会创建固定名称的 `web-net` 网络。网站容器的 Compose 文件加入这个外部网络：

```yaml
services:
  web:
    networks:
      - default
      - web-net
    # 应用在容器内必须监听 0.0.0.0:3000，不能只监听 127.0.0.1

networks:
  web-net:
    external: true
```

要求：

1. 网站容器的**服务名**与 `.env` 的 `APP_HOST` 一致（默认 `web`）。
2. 应用端口与 `APP_PORT` 一致（默认 `3000`）。
3. 应用必须监听容器内 `0.0.0.0`，否则 Nginx 连不到。
4. 先启动 Nginx（创建网络），再启动网站；或者提前 `docker network create web-net`。

如果网站已经用了别的网络，把 Nginx 的 `networks.default.name` 改成那个网络名即可。

### 网站跑在宿主机上？

更推荐用宿主机 `apt install nginx`，直接反代 `127.0.0.1:端口`。

如果坚持用本目录的 Docker Nginx，需要让容器能访问宿主机：

```yaml
services:
  nginx:
    extra_hosts:
      - "host.docker.internal:host-gateway"
```

然后 `.env` 设置 `APP_HOST=host.docker.internal`，并让网站监听 `0.0.0.0`（不能只监听 `127.0.0.1`）。

## 配置说明

| 配置 | 值 | 原因 |
| --- | --- | --- |
| `ports` | `80:80`、`443:443` | 唯一对公网开放的服务 |
| `APP_HOST` | 默认 `web` | 网站容器在 `web-net` 中的服务名 |
| `APP_PORT` | 默认 `3000` | 网站容器内部端口 |
| `SERVER_NAME` | 默认 `_` | 域名；没有域名时 `_` 作为兜底 |
| `CERT_NAME` | 默认 `example.com` | Let's Encrypt 证书目录名 |
| `resolver 127.0.0.11` | 10 秒缓存 | 应用容器重建换 IP 后自动生效，无需重启 Nginx |
| `client_max_body_size` | `32m` | 允许上传；按业务调整 |
| WebSocket | `Upgrade` / `Connection` | 已配置，支持 WebSocket |
| `healthcheck` | `/healthz` | 容器健康状态 |
| `logging` | json-file 10m × 3 | 防止日志无限增长 |

### 模板文件名规则

`/etc/nginx/templates` 下所有以 `.template` 结尾的文件，会在容器启动时渲染到 `/etc/nginx/conf.d/`，输出文件名为去掉 `.template` 后的名字：

- `default.conf.template` → `default.conf`，正好**覆盖官方镜像自带的默认站点**。保留这个名字，你的 `server` 块才是 80 端口唯一的站点。
- 改成别的名字（如 `app.conf.template`）会和镜像自带的 `default.conf` 并存：两个 `server` 都监听 80，按文件名排序自带的在前，`SERVER_NAME=_` 的兜底请求和 `/healthz` 会落到它上面，健康检查直接 404。要改名就得同时删掉自带文件，没必要。
- 改文件名后 `docker compose restart` 不够：容器文件系统里旧的 `default.conf` 不会被清理，会和新文件并存，必须 `up -d --force-recreate`。
- 需要多个站点时，再加 `blog.conf.template` 等文件即可，但要自己规划 `server_name`，并保证只有一个 `default_server`。

模板目录、后缀和输出目录可用 `NGINX_ENVSUBST_TEMPLATE_DIR`、`NGINX_ENVSUBST_TEMPLATE_SUFFIX`、`NGINX_ENVSUBST_OUTPUT_DIR` 修改，默认就是上面这套。

模板在容器**启动时**渲染到 `/etc/nginx/conf.d/default.conf`，不同改动对应不同命令：

| 改了什么 | 命令 | 说明 |
| --- | --- | --- |
| `templates/*.template` | `docker compose restart nginx` | 重启会重新执行 envsubst；用 `up -d --force-recreate` 也一样 |
| `.env`（`APP_HOST` 等） | `docker compose up -d --force-recreate` | 环境变量在创建容器时固定，`restart` **不会**读到新值 |
| 容器内已渲染的 `default.conf` | `nginx -t` 后 `nginx -s reload` | 只重载，不重新渲染；容器重建后丢失 |

`./run.sh` 执行的就是 `up -d --force-recreate`，上面两类文件改动都能覆盖。`nginx -s reload` 不会重新渲染模板。

## HTTPS（Let's Encrypt）

前提：域名 A/AAAA 记录已指向服务器，80 端口可达。

1. 宿主机安装 certbot：

   ```bash
   sudo apt update && sudo apt install -y certbot
   ```

2. 先用 HTTP 启动 Nginx，然后签发证书（webroot 指向本目录的 `certbot/www`）：

   ```bash
   sudo certbot certonly --webroot \
     -w /opt/env-deploy/nginx/certbot/www \
     -d example.com \
     --email you@example.com --agree-tos --no-eff-email \
     --deploy-hook "docker compose -f /opt/env-deploy/nginx/docker-compose.yml exec -T nginx nginx -s reload"
   ```

3. 取消 compose 中的证书挂载：

   ```yaml
   volumes:
     - /etc/letsencrypt:/etc/letsencrypt:ro
   ```

4. 编辑 `templates/default.conf.template`：

   - 取消 HTTPS `server` 整段注释
   - 把 HTTP `server` 里的 `location /` 换成 301 跳转
   - 设置 `.env` 的 `SERVER_NAME=example.com`、`CERT_NAME=example.com`

5. 重建并验证：

   ```bash
   docker compose up -d --force-recreate
   curl -I https://example.com
   ```

certbot 的 systemd timer 会自动续期；`--deploy-hook` 已写入续期配置，续期后会重载 Nginx。也可以手动测试：

```bash
sudo certbot renew --dry-run
```

### 使用 Cloudflare 等 CDN

- 可以用 Cloudflare Origin Certificate，证书路径改成对应文件，`CERT_NAME` 方式不适用。
- 开启代理后，Nginx 看到的客户端 IP 是 CDN 节点，需要配置可信的 `set_real_ip_from` 和 `real_ip_header`。
- 应用侧仍通过 `X-Forwarded-For` / `X-Forwarded-Proto` 获取真实信息。

## 如果网站是静态文件

把 `location /` 换成静态托管，并挂载站点目录：

```nginx
location / {
    root /usr/share/nginx/html;
    index index.html;
    try_files $uri $uri/ /index.html;
}
```

```yaml
volumes:
  - ./html:/usr/share/nginx/html:ro
```

`/healthz` 和 ACME 验证 location 保留。

## 日常运维

```bash
# 日志（access log 默认输出到 stdout）
docker logs -f --tail 200 nginx

# 健康状态
docker inspect --format '{{.State.Health.Status}}' nginx

# 检查模板渲染结果
docker compose exec -T nginx cat /etc/nginx/conf.d/default.conf

# 配置语法检查 / 重载
docker compose exec -T nginx nginx -t
docker compose exec -T nginx nginx -s reload

# 修改模板或 .env 后重建
docker compose up -d --force-recreate
```

> 如果网站容器仍接入 `web-net`，在 Nginx 目录执行 `docker compose down` 会提示网络无法删除；先停网站，或改用 `docker compose stop`。

## 安全清单

- 只有 Nginx 绑定公网 `80/443`；云安全组只开放 22/80/443。
- 网站容器不要发布端口到公网，保持内部网络访问。
- `server_tokens off` 已隐藏 Nginx 版本。
- 上传大小按业务需要调整，不要无脑放大。
- 证书私钥在 `/etc/letsencrypt`，不要提交到仓库。
- 不要在 Nginx 里配置 `Access-Control-Allow-Origin: *`；跨域策略交给应用。

## 常见问题

**502 Bad Gateway**：网站容器没启动、不在 `web-net`、`APP_HOST` / `APP_PORT` 写错，或应用只监听了 `127.0.0.1`。在 Nginx 容器里测试：

```bash
docker compose exec -T nginx wget -qO- http://web:3000/healthz
```

**80/443 端口被占用**：宿主机已有 Nginx/Apache/宝塔。先 `ss -lntp | grep -E ':80|:443'`，停掉冲突服务。

**413 Request Entity Too Large**：调大模板里的 `client_max_body_size`，重建容器。

**WebSocket 连不上**：确认应用支持升级，且 Nginx 已带 `Upgrade` / `Connection` 头；HTTPS 下应用应使用 `wss://`。

**改了配置不生效**：模板是在容器启动时渲染的。只改模板可以 `docker compose restart nginx`；改过 `.env` 必须 `docker compose up -d --force-recreate`，单靠 `restart` 或 `nginx -s reload` 都不会生效。

**证书续期后浏览器仍显示旧证书**：确认 deploy hook 执行了 `nginx -s reload`，或手动重载。

## 版本与升级

当前使用 `nginx:stable-alpine`，跟随 stable 分支的安全补丁（本次实际为 1.30.8）。需要完全可复现时，把它固定到具体版本，例如 `nginx:1.30-alpine`（以实际可用 tag 为准）。

升级：

```bash
docker compose pull
docker compose up -d --force-recreate
```

升级前确认 `nginx -t` 通过，并保留上一版镜像以便回滚。
