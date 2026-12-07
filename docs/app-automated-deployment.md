# 前后端服务自动化部署（CI/CD）

本文针对**网站应用本身**（前端 + 后端）的自动化部署，不涉及基础设施仓库的部署。

目标：

- 推送 `main` 后自动构建、测试、发布
- 构建在 CI 完成，服务器不跑 `npm run build`
- 服务器只拉取不可变镜像，重启应用容器
- 发布失败可回滚
- 数据库和基础设施不被应用发布误伤

## 1. 原则

| 原则 | 说明 |
| --- | --- |
| Build once, deploy many | 同一个镜像从测试到生产，不在服务器重新构建 |
| 不可变 tag | 使用 `sha-<commit>`，不要用 `latest` 作为生产部署依据 |
| 只重启应用 | `docker compose up -d --no-deps web api`，不动 MySQL/Redis/ES |
| 密钥留在服务器 | 后端密钥、数据库密码不进镜像、不进前端 bundle |
| 发布前有校验 | lint、test、build、healthcheck、smoke test |
| 可回滚 | 保留上一版镜像 tag，数据库变更单独处理 |

## 2. 方案选型

没有唯一的“标准方案”，取决于团队规模、服务器数量、停机要求和运维能力。下面是当前常见的几类做法。

### 2.1 常见方案

| 方案 | 典型工具 | 适合场景 | 优点 | 代价 |
| --- | --- | --- | --- | --- |
| A. CI + 镜像 + SSH/Compose | GitHub Actions、GHCR、Docker Compose | 单机 VPS、小团队、自托管 | 透明、可控、成本低、容易排错 | 自己管服务器、发布和回滚 |
| B. 前端托管平台 | Vercel、Netlify、Cloudflare Pages | React SPA / Next.js 前端 | 零运维、CDN、预览环境 | 平台绑定；后端仍需部署 |
| C. 自托管 PaaS | Coolify、Dokploy、Dokku、CapRover | 想少写脚本的单机自托管 | Web 面板、git push 部署 | 多一层平台，排错更绕 |
| D. Kamal | Kamal + Docker | Docker over SSH、简单滚动发布 | 不需要 K8s，支持零停机切换 | 生态相对小，需要代理 |
| E. Kubernetes + GitOps | K8s、Helm、Argo CD、Flux | 多服务、多环境、团队协作 | 声明式、自愈、审计完善 | 学习和运维成本高 |
| F. 云托管容器 | ECS/Fargate、Cloud Run、Azure Container Apps、Fly.io、Railway、Render | 不想管服务器 | 免运维、弹性扩缩容 | 成本、网络和平台绑定 |
| G. 静态文件 + CDN | S3/OSS + CDN、Cloudflare Pages、GitHub Pages | 纯静态 SPA | 简单、便宜、全球加速 | 无 SSR，缓存策略要设计 |

### 2.2 怎么选

| 需求 | 推荐 |
| --- | --- |
| 一台 VPS、个人网站、想完全掌控 | **A**，本文默认方案 |
| 前端不想运维，后端仍在 VPS | B + A 混合 |
| 单机但不想手写部署脚本 | C 或 D |
| 多服务、多环境、多人协作 | E |
| 不想维护服务器 | F |
| 纯静态站、主要面向全球访问 | G |
| 需要严格零停机 | D，或 A + 蓝绿部署 |
| 强合规、审计、权限隔离 | E 或 F |

选择时重点看四个问题：

1. 你有几台服务器？单机优先 A/C/D，多机再考虑 E/F。
2. 停机 1–3 秒是否能接受？不能就上蓝绿或 D。
3. 团队有没有人维护 Kubernetes？没有就不要为了“先进”上 E。
4. 是否愿意接受平台绑定？愿意就用 B/F，换取更少运维。

### 2.3 本文为什么默认 A

- 已有 Nginx、MySQL、Redis、Elasticsearch 的 Compose 基础设施
- 单机部署，不需要 K8s 的调度和自愈
- 镜像 + SSH 的流程透明，出问题能直接看容器日志
- 成本最低，不引入额外控制面
- 后续可以平滑加蓝绿、Kamal 或迁移到托管平台

A 的代价：

- 需要自己维护服务器、备份和安全补丁
- Compose 重建容器有短暂中断
- 回滚依赖镜像 tag 和数据库备份
- SSH 密钥需要妥善管理

### 2.4 现在的加固趋势

- 云环境优先用 OIDC 临时凭证，减少长期 SSH/云密钥
- 镜像用不可变 tag，配合 cosign 签名和 SBOM
- main 分支保护 + production environment 审批
- 关键服务用蓝绿/金丝雀，而不是直接替换
- 不用 Watchtower 自动更新生产容器；用 Diun 只做通知
- 不在服务器上构建，构建放 CI

## 3. 总体架构

```text
git push main
      │
      ▼
GitHub Actions
  ├── 前端：npm ci → lint/test → build → 镜像
  ├── 后端：test → build → 镜像
  └── push 到镜像仓库（tag = sha-<commit>）
      │
      ▼
SSH 到服务器
  ├── 更新 WEB_TAG / API_TAG
  ├── docker compose pull web api
  ├── docker compose up -d --no-deps web api
  └── 健康检查 + 冒烟测试
      │
      ▼
Nginx（TLS / 反向代理）
  ├── /      → web
  └── /api/  → api
```

## 4. 产物策略

| 服务 | 产物 | 推荐部署方式 |
| --- | --- | --- |
| React SPA | 静态文件 | 镜像内 Nginx，或版本目录 + Nginx 静态托管 |
| Next.js / SSR | Node 服务 | 容器运行 `next start` |
| 后端 API | 可执行服务 | 容器镜像 |
| 数据库迁移 | SQL/脚本 | 独立任务，人工审批，先备份 |

镜像命名示例：

```text
ghcr.io/<org>/web:sha-4f3c2a1
ghcr.io/<org>/api:sha-4f3c2a1
```

生产环境不要直接部署 `latest`。`latest` 可以作为辅助 tag，但部署和回滚必须引用明确版本。

## 5. 前端流水线

### SPA（Vite / Create React App）

```text
install → lint → test → build → docker build → push
```

要点：

- 固定 Node 版本（如 `node:22-alpine`）
- 使用 `npm ci`，提交 lockfile
- `VITE_*` / `REACT_APP_*` 是构建时变量，**不能放密钥**
- 生产构建关闭公开 source map
- 多阶段构建，最终镜像只包含静态文件和 Nginx
- 静态资源缓存和 SPA 回退配置见 [react-deployment.md](react-deployment.md)

### SSR（Next.js / Remix）

- 构建产物包含 Node 服务
- 使用 `output: standalone`（Next.js）减小镜像
- 容器监听 `0.0.0.0:3000`
- `NODE_ENV=production`，不要运行 `next dev`
- 设置 Node 内存上限和健康检查
- `NEXT_PUBLIC_*` 会打进客户端 bundle，同样不能放密钥

### 静态文件替代方案

不做镜像时，可以在 CI 构建 `dist/`，通过 rsync 上传到服务器：

```text
/opt/site/releases/<sha>/
/opt/site/current -> releases/<sha>
```

要求：

- 保留上一版 `releases/<sha>`
- `index.html` 不缓存，带 hash 的资源长缓存
- 切换目录后确认 Nginx 能读到新文件
- 不要立即删除旧版本，方便回滚

## 6. 后端流水线

```text
install → test → build → docker build → push
```

推荐：

- 使用多阶段构建，最终镜像不包含编译工具和测试依赖
- 固定基础镜像版本
- 以非 root 用户运行
- 提供 `/health` 或 `/healthz`
- 日志输出到 stdout/stderr
- 配置 `NODE_ENV=production` 或对应运行模式
- 数据库连接、JWT 密钥、第三方密钥通过服务器环境变量注入

`docker compose` 示例：

```yaml
services:
  api:
    image: ghcr.io/<org>/api:${API_TAG}
    restart: unless-stopped
    env_file: .env
    networks:
      - web-net
      - mysql-net
      - redis-net
      - es-net
    healthcheck:
      test: ["CMD-SHELL", "wget -qO- http://127.0.0.1:8080/health || exit 1"]
      interval: 15s
      timeout: 5s
      retries: 5
```

实际健康检查命令按镜像内可用工具调整。

## 7. 服务器部署结构

建议应用单独一个 Compose 项目，例如：

```text
/opt/site/
├── docker-compose.yml
├── .env                 # WEB_TAG、API_TAG、数据库密码等
└── .env.example
```

```yaml
services:
  web:
    image: ghcr.io/<org>/web:${WEB_TAG}
    restart: unless-stopped
    networks:
      - web-net

  api:
    image: ghcr.io/<org>/api:${API_TAG}
    restart: unless-stopped
    env_file: .env
    networks:
      - web-net
      - mysql-net
      - redis-net
      - es-net
```

`docker-compose.yml` 和 `.env.example` 可以进仓库；真实 `.env` 只放在服务器。

部署命令：

```bash
cd /opt/site
docker compose pull web api
docker compose up -d --no-deps web api
```

不要执行 `docker compose down -v`，也不要在应用发布时重启基础设施。

## 8. Nginx 路由

外层 Nginx 继续负责 TLS、域名和静态缓存：

```nginx
# 前端
location / {
    proxy_pass http://web:80;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
}

# 后端
location /api/ {
    proxy_pass http://api:8080;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
}
```

如果前端直接由 Nginx 托管静态文件，`location /` 改为：

```nginx
root /usr/share/nginx/html;
index index.html;
try_files $uri $uri/ /index.html;
```

注意：

- `/api/` 必须放在 `location /` 前面
- `proxy_pass` 结尾是否带 `/` 会影响路径前缀
- WebSocket/SSE 需要 `Upgrade` / `Connection` 头

## 9. 发布顺序与兼容性

| 变更类型 | 建议顺序 |
| --- | --- |
| API 向后兼容 | 先部署后端，再部署前端 |
| 前端独立改动 | 只部署前端 |
| 破坏性 API 变更 | `/api/v2` 或维护窗口，前后端同时发布 |
| 数据库字段变更 | 先做 expand（加字段/双写），再切读，最后 contract |

前端发布不应依赖“后端还没上线的新字段”。先让后端兼容旧前端，再发布新前端。

## 10. 数据库迁移

不要把 migration 塞进应用启动脚本自动执行，尤其是生产环境。

推荐流程：

1. 单独的任务或人工步骤
2. 执行前备份
3. 低峰期执行
4. 使用向后兼容的 expand/contract 方式
5. 准备回滚脚本
6. 数据恢复用备份，不要指望镜像回滚

## 11. 回滚

| 场景 | 操作 |
| --- | --- |
| 前端白屏/资源 404 | 把 `WEB_TAG` 改回上一个 sha |
| API 报错 | 把 `API_TAG` 改回上一个 sha |
| 配置错误 | 改回 `.env` 并重启对应容器 |
| 数据库迁移失败 | 从备份恢复；镜像回滚不能还原数据 |

回滚命令：

```bash
cd /opt/site
sed -i 's/^WEB_TAG=.*/WEB_TAG=sha-旧版本/' .env
docker compose pull web
docker compose up -d --no-deps web
```

或者使用部署脚本传环境变量：

```bash
WEB_TAG=sha-旧版本 docker compose up -d --no-deps web
```

后者只对当前命令生效，不推荐长期使用；生产应记录在 `.env` 中。

## 12. 零停机（可选）

`docker compose up -d --no-deps` 重建容器会有约 1–3 秒中断。个人站通常可以接受。

如果必须零停机：

- Nginx upstream 挂两个 API 容器，逐个替换
- 蓝绿部署：新版本健康后再切流量
- 使用支持滚动更新的编排系统

不建议在个人站一开始就引入这套复杂度。

## 13. GitHub Actions 结构

```yaml
name: release

on:
  push:
    branches: [main]

concurrency:
  group: release-production
  cancel-in-progress: false

jobs:
  web:
    runs-on: ubuntu-latest
    steps:
      - checkout
      - setup node
      - npm ci / lint / test
      - npm run build
      - docker login
      - docker build & push (tag: sha-<commit>)

  api:
    runs-on: ubuntu-latest
    steps:
      - checkout
      - setup runtime
      - test
      - docker login
      - docker build & push (tag: sha-<commit>)

  deploy:
    needs: [web, api]
    environment: production
    steps:
      - SSH 到服务器
      - 更新 WEB_TAG / API_TAG
      - docker compose pull web api
      - docker compose up -d --no-deps web api
      - 健康检查和冒烟测试
```

建议：

- 前端和后端可以并行构建
- `deploy` 依赖两者都成功
- 生产环境开启 Required reviewers
- 同一个 `concurrency` 组避免并发发布
- 构建缓存：npm cache、Docker buildx cache

## 14. 需要的 Secrets

| Secret | 用途 |
| --- | --- |
| `REGISTRY_USERNAME` / `REGISTRY_TOKEN` | 推送镜像；GHCR 可用 `GITHUB_TOKEN` |
| `SSH_HOST` / `SSH_USER` / `SSH_PORT` | 部署目标 |
| `SSH_KEY` | 部署私钥 |
| `SSH_KNOWN_HOSTS` | 固定服务器指纹 |
| `DEPLOY_PATH` | 例如 `/opt/site` |

服务器拉取私有镜像还需要只读 registry 凭据，建议放在服务器的 Docker 登录配置或受控 `.env` 中。

## 15. 上线检查清单

- [ ] CI 的 lint/test/build 全绿
- [ ] 镜像 tag 是 commit sha，不是 `latest`
- [ ] 前端 bundle 中没有密钥
- [ ] `index.html` 不缓存，hash 资源长缓存
- [ ] SPA 深层路由刷新不 404
- [ ] API `/health` 正常
- [ ] 数据库迁移已备份并单独执行
- [ ] 保留上一个可回滚的镜像 tag
- [ ] 部署后完成冒烟测试
- [ ] 监控能覆盖首页和 API

## 16. 常见问题

**前端发版后用户还是旧页面**

`index.html` 被缓存，或 Service Worker 未更新。确认 `index.html` 为 `no-cache`，并处理 PWA 更新逻辑。

**API 404 或走到前端**

`/api/` location 顺序错误，或 `proxy_pass` 前缀处理不对。

**容器起来了但页面白屏**

检查浏览器控制台、静态资源路径、构建时的 `base` / `PUBLIC_URL`，以及镜像内文件是否齐全。

**服务器构建导致 OOM**

不要在低内存服务器上跑 `npm run build`。把构建放到 GitHub Actions。

**部署后数据库报错**

迁移和应用版本不兼容。使用 expand/contract，先兼容再切换。

**回滚后前端仍然 404**

旧镜像已被清理。部署时保留最近几个版本，确认旧 tag 还能拉取。

## 17. 落地前需要确认

1. 前端是 Vite、CRA 还是 Next.js（SSR）？
2. 后端技术栈是什么，是否已经 Docker 化？
3. 前后端在同一个 monorepo，还是两个仓库？
4. 镜像仓库用 GHCR、Docker Hub 还是阿里云 ACR？
5. 是否要求零停机，还是可以接受 1–3 秒发布中断？

这些信息确定后，再编写具体的 GitHub Actions 和服务器部署脚本，避免套用不匹配的模板。
