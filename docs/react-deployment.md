# React 服务部署指南

面向单机 Nginx / Docker Compose 环境的 React 前端部署要点。

核心原则：**React 构建成静态文件，由 Nginx 托管；生产环境不要运行 `npm run dev` 或 Vite dev server。**

## 1. 先确认项目类型

| 类型 | 构建产物 | 部署方式 |
| --- | --- | --- |
| Vite + React（SPA） | `dist/` | Nginx 静态托管 |
| Create React App（SPA） | `build/` | Nginx 静态托管 |
| Next.js / Remix（SSR） | Node 服务 | 容器运行 `next start`，Nginx 反向代理 |
| 静态导出（Next.js `output: export`） | `out/` | Nginx 静态托管 |

大多数个人站是第一种。纯 SPA 不需要在生产环境跑 Node 进程。

## 2. 推荐架构

```text
公网 80/443
   │
   ▼
Nginx
   ├── /api/  → 后端服务
   └── /      → React 静态文件
```

优点：

- 前后端同源，不需要处理 CORS
- HTTPS、缓存、压缩、安全头统一在 Nginx
- 不为静态文件额外运行 Node 进程
- 发版只需替换静态文件或镜像

如果你使用仓库里的 [nginx/](../nginx/README.md)，它已经负责 TLS、证书和反向代理，只需要调整 `location /`。

## 3. 构建阶段

- 固定 Node 版本，例如 `node:22-alpine`，不要用 `latest`
- 使用 `npm ci`，不要用 `npm install`
- 提交 `package-lock.json` / `pnpm-lock.yaml`
- 设置 `NODE_ENV=production`
- 不要在低内存服务器上直接构建：Elasticsearch + MySQL + Redis 已经占用较多内存，`npm run build` 容易 OOM。优先在本地或 CI 构建，再把产物/镜像传上去
- 不要提交 `node_modules`、`.env`、构建缓存
- 关闭公开的 source map：
  - Vite：`build.sourcemap = false`，或 `hidden` 并只上传给错误监控
  - CRA：`GENERATE_SOURCEMAP=false`

## 4. 环境变量：前端没有秘密

Vite 的 `VITE_*`、CRA 的 `REACT_APP_*`、Next.js 的 `NEXT_PUBLIC_*` 会在**构建时打进 JS**，任何人都能看到。

```bash
# 可以放
VITE_API_BASE=/api

# 绝对不要放
VITE_DB_PASSWORD=...
VITE_STRIPE_SECRET=...
VITE_JWT_SECRET=...
```

数据库密码、第三方密钥只能放在后端。需要运行时配置时，用 `/config.json` 或后端接口下发，不要塞进 bundle。

## 5. Nginx 配置要点

```nginx
server {
    listen 80;
    server_name example.com;

    root /usr/share/nginx/html;
    index index.html;

    # API 必须在 / 前面
    location /api/ {
        proxy_pass http://backend:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 60s;
    }

    # 带 hash 的静态资源，长缓存
    location /assets/ {
        try_files $uri =404;
        expires 1y;
        add_header Cache-Control "public, immutable";
    }

    # CRA 的静态目录
    location /static/ {
        try_files $uri =404;
        expires 1y;
        add_header Cache-Control "public, immutable";
    }

    # 入口文件不缓存，保证发版后能拿到新版本
    location = /index.html {
        add_header Cache-Control "no-cache";
    }

    # SPA 路由回退
    location / {
        try_files $uri $uri/ /index.html;
    }

    location = /healthz {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}
```

关键点：

- **`try_files $uri $uri/ /index.html`**：刷新 `/about`、`/user/123` 不会 404
- **`index.html` 必须 no-cache**：否则用户会一直用旧版本
- **hash 资源可以缓存一年**：Vite 在 `/assets/`，CRA 在 `/static/`
- **`location /api/` 必须放在 `location /` 前面**，否则会被 SPA 回退吞掉
- **`proxy_pass` 结尾有没有 `/` 含义不同**：
  - `proxy_pass http://backend:8080;` → 保留 `/api/xxx`
  - `proxy_pass http://backend:8080/;` → 去掉 `/api/` 前缀
- 上传文件时调大 `client_max_body_size`，默认 1m 很容易 413
- WebSocket / SSE 需要 `Upgrade` / `Connection` 头；仓库的 Nginx 模板已配置

### 部署在子路径

如果站点不在根路径，例如 `/app/`：

- Vite：`base: '/app/'`
- CRA：`homepage: '/app'`
- Nginx：配置对应的 `location /app/` 和 SPA 回退，注意 `alias` 与 `root` 的差异

## 6. 缓存与发版

最常见的线上问题：**发版后用户还是旧页面。**

原则：

| 文件 | 缓存策略 |
| --- | --- |
| `index.html` | `no-cache` / `no-store` |
| `assets/*.js`、`*.css`（带 hash） | `public, max-age=31536000, immutable` |
| 图片、字体等不带 hash 的资源 | 短缓存或按内容 hash 命名 |
| `/api/` | 不缓存，或按接口语义设置 |

Service Worker / PWA 额外注意：

- 处理新版本更新提示，避免用户长期停留在旧缓存
- 发版后清理旧 cache
- 不要缓存 `index.html` 的旧版本

每次发版保留上一版静态目录或镜像，出问题能快速回滚。

## 7. Docker 镜像

多阶段构建，最终镜像不要包含 Node 和源码：

```dockerfile
FROM node:22-alpine AS build
WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run build

FROM nginx:alpine
COPY --from=build /app/dist /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf
```

配套：

- `.dockerignore` 排除 `node_modules`、`.git`、`.env`、`dist`
- 固定基础镜像版本
- 健康检查 `/healthz`
- 日志走 stdout 或 Nginx access log
- 需要非 root 时使用 `nginxinc/nginx-unprivileged`，监听 8080

构建参数注意：

```dockerfile
ARG VITE_API_BASE=/api
ENV VITE_API_BASE=$VITE_API_BASE
RUN npm run build
```

构建参数会出现在镜像历史里，**不要用 `--build-arg` 传密钥**。

## 8. 三种部署形态

| 形态 | 适用 | 做法 |
| --- | --- | --- |
| 现有 Nginx 直接托管 `dist` | 单站、最简单 | 挂载 `./html`，修改 `location /` 为静态托管 |
| 独立 `web` 容器（内层 Nginx） | 想独立部署/回滚 | 多阶段构建，外层 Nginx 反代 `web:80` |
| Node 容器（Next.js SSR） | 需要 SSR/SEO | `web:3000`，现有 Nginx 反代 |

纯 SPA 不建议在容器里跑 Node 服务，静态文件交给 Nginx 就够了。

### 接入本仓库的 Nginx

**纯 SPA，直接托管：**

```yaml
# nginx/docker-compose.yml
volumes:
  - ./html:/usr/share/nginx/html:ro
```

把 `templates/default.conf.template` 里的 `location /` 从 `proxy_pass` 改成：

```nginx
root /usr/share/nginx/html;
index index.html;
try_files $uri $uri/ /index.html;
```

然后：

```bash
cd nginx
docker compose up -d --force-recreate
```

**独立 `web` 容器：**

- 构建 React 镜像，内层 Nginx 监听 80
- 外层 Nginx 设置 `APP_HOST=web`、`APP_PORT=80`
- 网站容器加入 `web-net`

**Next.js：**

- 容器监听 `0.0.0.0:3000`
- 外层 Nginx 设置 `APP_HOST=web`、`APP_PORT=3000`
- 使用 `output: standalone` 减小镜像
- 设置 `NODE_ENV=production`，不要运行 `next dev`
- 限制 Node 内存，并配置健康检查

## 9. API、跨域与登录

- 优先使用相对路径 `/api`，由 Nginx 反代后端，避免 CORS
- 如果前后端不同域：
  - `Access-Control-Allow-Origin` 写具体域名，不要 `*`
  - 带 Cookie 时不能使用 `*`，要 `Access-Control-Allow-Credentials: true`
  - Cookie 设置 `HttpOnly`、`Secure`、`SameSite`
- 登录接口在 Nginx 层加限流，防止爆破
- 前端路由守卫不是安全边界，权限必须由后端校验
- 需要 WebSocket 时，反向代理保留 `Upgrade` / `Connection` 头，并设置合理的 `proxy_read_timeout`

## 10. 安全头

至少加：

```nginx
add_header X-Content-Type-Options nosniff always;
add_header Referrer-Policy strict-origin-when-cross-origin always;
add_header X-Frame-Options SAMEORIGIN always;
add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
```

CSP 建议先用 `Content-Security-Policy-Report-Only` 观察，再正式启用；不要直接套一个很严格的策略把站点打挂。

HSTS 只在 HTTPS 稳定后加：

```nginx
add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
```

## 11. SEO

纯客户端渲染的 SPA 对 SEO 不友好：

- 公开内容站建议用 Next.js / Remix 做 SSR/SSG，或至少预渲染
- 配置 `title`、`meta description`、`og:` 标签
- 提供 `robots.txt`、`sitemap.xml`
- 不要把所有未知路径都返回 200；必要时提供真正的 404 页面
- 分享链接需要正确的 Open Graph 图片和 URL

## 12. 监控与排错

- **Uptime Kuma**：HTTP 探测首页和 `/healthz`
- **Beszel**：查看 `web` / `nginx` 容器的 CPU、内存
- **Nginx 日志**：`docker logs nginx`
- **前端错误**：Sentry / GlitchTip，source map 只上传给错误平台，不公开
- 发版后检查：
  - 首页 200
  - 刷新深层路由不 404
  - `/api` 正常
  - 静态资源命中缓存
  - 旧版本缓存已失效

## 13. 最容易踩的坑

1. 生产环境运行 `npm run dev` 或 Vite dev server
2. 刷新 `/about` 返回 404（没配 `try_files`）
3. 发版后用户还是旧页面（`index.html` 被缓存）
4. 把数据库密码写进 `VITE_*` / `REACT_APP_*`
5. `/api` 被 SPA 回退吞掉（location 顺序不对）
6. 上传大文件 413（`client_max_body_size`）
7. source map 暴露源码
8. 在 4 GB 服务器上直接 `npm run build` 导致 OOM
9. 静态文件权限不对，Nginx 读不到（目录 755、文件 644）
10. 前端直接请求后端公网地址，导致 CORS 和证书问题

## 14. 上线检查清单

- [ ] 使用 `npm ci` 和固定 Node 版本构建
- [ ] 产物是静态文件，生产环境没有 dev server
- [ ] `index.html` 不缓存，hash 资源长缓存
- [ ] SPA 深层路由刷新不 404
- [ ] `/api` 反代正常，location 顺序正确
- [ ] 前端 bundle 中没有密钥
- [ ] source map 未公开
- [ ] HTTPS 正常，HTTP 已跳转
- [ ] 安全头已配置
- [ ] 上传大小限制符合业务
- [ ] 首页和 `/healthz` 已接入监控
- [ ] 保留上一版产物/镜像，可回滚
