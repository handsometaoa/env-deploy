# 常用 Linux 命令速查

面向 Ubuntu 服务器 + Docker Compose 场景。命令默认在 SSH 终端或 Git Bash 中执行。

约定：

- `$` 表示普通用户，`#` 表示 root；`$` 本身不用输入
- `<名称>` 是占位符，替换成实际值
- `[可选参数]` 可以省略
- 不确定命令作用时，先看 `命令 --help` 或 `man 命令`
- ⚠️ 标记的是危险操作，执行前先备份、先确认路径

---

## 1. 系统信息

| 命令 | 说明 |
| --- | --- |
| `uname -a` | 内核和系统架构 |
| `lsb_release -a` | Ubuntu 版本 |
| `hostnamectl` | 主机名、系统、内核 |
| `uptime` | 开机时长、负载 |
| `whoami` | 当前用户 |
| `id` | 当前用户 uid/gid 和所属组 |
| `date` | 当前时间 |
| `free -h` | 内存和 swap |
| `df -h` | 磁盘空间 |
| `lsblk` | 块设备列表 |
| `lscpu` | CPU 信息 |

---

## 2. 文件与目录

| 命令 | 说明 |
| --- | --- |
| `pwd` | 当前所在目录 |
| `ls -alh` | 列出所有文件（含隐藏文件）和大小 |
| `cd /opt` | 进入目录 |
| `cd ..` | 返回上一级 |
| `cd -` | 回到上一次所在目录 |
| `mkdir -p a/b/c` | 递归创建目录 |
| `cp file1 file2` | 复制文件 |
| `cp -r dir1 dir2` | 递归复制目录 |
| `mv old new` | 移动或重命名 |
| `touch file` | 创建空文件或更新时间 |
| `ln -s /目标 /快捷方式` | 创建软链接 |
| `rm -i file` | 删除文件，逐个确认 |
| `rm -r dir` | 递归删除目录（会确认） |
| `find /opt -maxdepth 3 -name "docker-compose.yml"` | 按名称查找 |
| `find . -type f -size +100M` | 查找大于 100M 的文件 |
| `find . -type f -mtime -7` | 查找 7 天内修改过的文件 |

⚠️ `rm -rf` 不询问、不回收：

```bash
# 不要直接复制执行，先 echo 出路径确认
echo /opt/env-deploy/redis/data
rm -rf /opt/env-deploy/redis/data   # 确认路径无误后再执行
```

---

## 3. 查看与搜索文件

| 命令 | 说明 |
| --- | --- |
| `cat file` | 输出整个文件 |
| `less file` | 分页查看，`q` 退出，`/关键词` 搜索 |
| `head -n 50 file` | 前 50 行 |
| `tail -n 100 file` | 后 100 行 |
| `tail -f file` | 实时跟踪文件末尾，`Ctrl+C` 退出 |
| `wc -l file` | 统计行数 |
| `grep -n "关键词" file` | 搜索并显示行号 |
| `grep -rn "关键词" /opt --include="*.conf"` | 递归搜索指定类型文件 |
| `grep -i "关键词" file` | 忽略大小写 |
| `grep -v "关键词" file` | 排除匹配行 |
| `diff -u old.conf new.conf` | 比较两个文件 |

Docker 服务优先看容器日志，而不是容器内文件：

```bash
docker logs -f --tail 200 redis
```

---

## 4. 权限与属主

```bash
ls -l file        # 查看权限
chmod 600 .env    # 只有属主可读写（密码文件用这个）
chmod 644 file    # 属主读写，其他人只读
chmod 755 dir     # 属主读写执行，其他人读执行
chmod +x run.sh   # 增加执行权限
chown -R ubuntu:ubuntu /opt/env-deploy
```

权限数字速记：

| 数字 | 权限 |
| --- | --- |
| `7` | 读 + 写 + 执行 |
| `6` | 读 + 写 |
| `5` | 读 + 执行 |
| `4` | 只读 |

⚠️ 不要用 `chmod -R 777`。它让所有人可写，是安全问题的常见来源。

---

## 5. 压缩与解压

```bash
# 打包并 gzip 压缩
tar -czf backup.tar.gz /opt/env-deploy/redis/data

# 查看压缩包内容
tar -tzf backup.tar.gz

# 解压到当前目录
tar -xzf backup.tar.gz

# zip
zip -r backup.zip dir/
unzip backup.zip
```

---

## 6. 进程、端口与资源

| 命令 | 说明 |
| --- | --- |
| `ps aux` | 所有进程 |
| `ps -ef \| grep nginx` | 查找进程 |
| `pgrep -af nginx` | 按名称查进程和完整命令 |
| `top` | 实时资源占用，`q` 退出 |
| `htop` | 更友好的 top（需安装） |
| `kill <pid>` | 发送 TERM，优先用它 |
| `kill -9 <pid>` | 强制杀死，最后手段 |
| `ss -lntp` | 监听中的 TCP 端口和进程 |
| `ss -lntp \| grep -E ':80\|:443'` | 检查 80/443 占用 |
| `lsof -i :3306` | 查看端口占用（需安装 lsof） |
| `free -h` | 内存 |
| `vmstat 1` | 每秒系统状态 |
| `iostat -x 1` | 磁盘 IO（需安装 sysstat） |

⚠️ 数据库进程不要随手 `kill -9`，可能造成数据损坏。优先 `docker compose stop` 或 `systemctl stop`。

---

## 7. systemd 服务管理

```bash
systemctl status nginx
sudo systemctl start nginx
sudo systemctl stop nginx
sudo systemctl restart nginx
sudo systemctl reload nginx      # 平滑重载配置
sudo systemctl enable nginx      # 开机自启
sudo systemctl disable nginx

systemctl list-units --failed    # 查看失败的服务
```

日志：

```bash
journalctl -u nginx -f                 # 实时
journalctl -u nginx --since "1 hour ago"
journalctl -xe                         # 最近的错误
journalctl --disk-usage                # 日志占用磁盘
```

---

## 8. 网络

| 命令 | 说明 |
| --- | --- |
| `ip addr` | 查看网卡和 IP |
| `ip route` | 查看路由 |
| `ping -c 4 example.com` | 测试连通性 |
| `curl -I https://example.com` | 只看响应头 |
| `curl -v https://example.com` | 详细请求过程 |
| `curl -u user:pass http://127.0.0.1:9200/` | 带 Basic Auth 请求 |
| `wget -qO- http://127.0.0.1:8080/healthz` | 请求并输出内容 |
| `dig +short example.com` | 域名解析结果 |
| `nslookup example.com` | 查询 DNS |
| `traceroute example.com` | 路由追踪（需安装） |
| `nc -zv 127.0.0.1 3306` | 测试端口是否可连（需安装 netcat） |

Docker 服务的端口排查：

```bash
docker port mysql
docker compose ps
ss -lntp | grep 3306
```

---

## 9. SSH、SCP 与 rsync

```bash
# 登录
ssh user@服务器IP
ssh -p 2222 user@服务器IP
ssh -i ~/.ssh/id_ed25519 user@服务器IP

# 本地端口转发（调试远程服务，不暴露公网端口）
ssh -L 6379:127.0.0.1:6379 user@服务器IP
ssh -L 3306:127.0.0.1:3306 user@服务器IP
ssh -L 9200:127.0.0.1:9200 user@服务器IP

# 上传/下载
scp file user@服务器:/opt/
scp -r dir user@服务器:/opt/
scp user@服务器:/opt/backup.tar.gz ./

# 增量同步
rsync -avz --progress ./data/ user@服务器:/opt/backup/data/
```

⚠️ `rsync --delete` 会删除目标端多余文件，执行前先加 `--dry-run`：

```bash
rsync -avz --delete --dry-run ./data/ user@服务器:/opt/backup/data/
```

SSH 密钥：

```bash
ssh-keygen -t ed25519 -C "your-email@example.com"
ssh-copy-id user@服务器IP
```

`~/.ssh/config` 示例：

```sshconfig
Host myserver
    HostName 1.2.3.4
    User ubuntu
    IdentityFile ~/.ssh/id_ed25519
    ServerAliveInterval 60
```

之后直接 `ssh myserver`。

---

## 10. 用户与用户组

```bash
sudo adduser deploy                 # 创建用户
sudo usermod -aG sudo deploy        # 加入 sudo 组
sudo usermod -aG docker deploy      # 加入 docker 组
groups deploy                       # 查看用户组
sudo passwd deploy                  # 修改密码
su - deploy                         # 切换用户
```

修改用户组后需要重新登录（或 `newgrp docker`）才生效。

---

## 11. apt 包管理（Ubuntu）

```bash
sudo apt update
sudo apt upgrade -y
sudo apt install -y curl git unzip
sudo apt remove --purge 包名
sudo apt autoremove -y
apt search 关键词
dpkg -l | grep 包名
```

升级生产服务器前先备份，并确认不会顺带升级内核/关键服务到不兼容版本。

---

## 12. 磁盘与清理

```bash
df -h                          # 各分区剩余空间
df -i                          # inode 使用情况
du -sh /opt/env-deploy/*       # 各目录大小
du -h --max-depth=1 /var/lib/docker | sort -h

# 查找大文件
find / -type f -size +500M 2>/dev/null

# 清理系统日志（保留 7 天）
sudo journalctl --vacuum-time=7d

# 清理 apt 缓存
sudo apt clean

# Docker 占用
docker system df
```

⚠️ 清理前先确认是什么占空间，不要直接删 `/var/lib/docker` 或数据库目录。

---

## 13. Docker 常用命令

```bash
docker ps                      # 运行中的容器
docker ps -a                   # 所有容器
docker logs -f --tail 200 容器名
docker exec -it 容器名 sh      # 进入容器（Alpine 用 sh）
docker inspect 容器名
docker stats                   # 实时资源占用
docker port 容器名             # 查看端口映射

docker images
docker rmi 镜像ID
docker volume ls
docker network ls
docker system df
```

### Docker Compose v2

```bash
docker compose up -d
docker compose up -d --build           # 重新构建镜像
docker compose up -d --force-recreate  # 强制重建容器
docker compose ps
docker compose logs -f --tail 200
docker compose exec 服务名 sh
docker compose restart 服务名
docker compose config                  # 查看渲染后的配置
docker compose down                    # 停止并删除容器/网络，保留数据
```

⚠️ **不要在生产环境执行 `docker compose down -v`**：`-v` 会删除 Compose 管理的命名卷。

⚠️ `docker system prune -a --volumes` 会删除未使用的镜像、网络和卷，不要随手执行。

### 健康检查

```bash
docker inspect --format '{{.State.Health.Status}}' redis
docker inspect --format '{{.State.Health.Status}}' elasticsearch
docker inspect --format '{{.State.Health.Status}}' mysql
```

---

## 14. 定时任务

```bash
crontab -e      # 编辑当前用户的定时任务
crontab -l      # 查看
```

格式：

```text
分 时 日 月 周  命令
0  3  *  *  *  /opt/env-deploy/mysql/backup.sh
```

表示每天 03:00 执行。注意：

- cron 的 `PATH` 很短，脚本里建议写绝对路径
- 输出建议重定向到日志，方便排查
- 系统级定时器也可以看 `systemctl list-timers`

---

## 15. 日志与故障排查

```bash
journalctl -xe                    # 最近的系统错误
journalctl -k --since today       # 内核日志
dmesg -T | tail -50               # 带时间的内核日志
dmesg -T | grep -i oom            # 是否发生 OOM
last                              # 最近登录记录
who                               # 当前登录用户
w                                 # 当前用户和负载
uptime                            # 负载
history | grep docker             # 历史命令
```

常用排查顺序：

1. `df -h` 看磁盘是否满
2. `free -h` 看内存是否不足
3. `docker compose ps` 看容器状态
4. `docker logs --tail 200 容器名` 看应用日志
5. `ss -lntp` 看端口是否监听
6. `journalctl -xe` 看系统层错误

---

## 16. TLS / 证书

```bash
# 查看网站证书链和握手
openssl s_client -connect example.com:443 -servername example.com

# 查看证书内容
openssl x509 -in fullchain.pem -noout -text

# certbot
sudo certbot certificates
sudo certbot renew --dry-run
```

---

## 17. 文本编辑与处理

新手推荐 `nano`：

```bash
nano file.conf
# Ctrl+O 保存，Enter 确认；Ctrl+X 退出
```

`vim` 最小操作：

```bash
vim file.conf
# i 进入编辑；Esc 退出编辑
# :wq 保存退出；:q! 不保存退出
```

文本处理示例：

```bash
# 原地替换，并保留备份
sed -i.bak 's/旧内容/新内容/g' file.conf

# 取第一列
awk '{print $1}' file

# 统计出现次数并排序
sort file | uniq -c | sort -nr
```

⚠️ `sed -i` 会直接改文件，先 `cp file file.bak` 或用 `-i.bak`。

---

## 18. 环境变量与快捷技巧

```bash
env                       # 当前环境变量
export NAME=value         # 当前 shell 生效
which docker              # 命令路径
type docker               # 命令类型
echo $PATH
```

交互技巧：

| 操作 | 作用 |
| --- | --- |
| `Tab` | 补全路径/命令 |
| `Ctrl+R` | 搜索历史命令 |
| `!!` | 重复上一条命令 |
| `sudo !!` | 用 sudo 重跑上一条 |
| `Ctrl+C` | 中断当前命令 |
| `Ctrl+D` | 退出 shell |
| `history` | 历史命令 |

---

## 19. 危险命令清单

以下命令不要在不理解的情况下执行：

| 命令 | 风险 |
| --- | --- |
| `rm -rf /`、`rm -rf *` | 删除系统或当前目录全部文件 |
| `mkfs.*` | 格式化分区，数据不可恢复 |
| `dd if=... of=/dev/sdX` | 覆盖磁盘，写错设备直接毁数据 |
| `chmod -R 777` | 所有人可写，严重安全风险 |
| `chown -R` 路径写错 | 改错全系统属主 |
| `iptables -F`、`ufw disable` | 清空防火墙规则 |
| `docker compose down -v` | 删除命名卷数据 |
| `docker system prune -a --volumes` | 删除未使用镜像和卷 |
| `kill -9` 数据库进程 | 可能损坏数据文件 |
| `> important.log` | 清空文件内容 |
| `DROP DATABASE` | 删库，无法撤销 |
| `git reset --hard`、`git clean -fdx` | 丢弃本地修改和未跟踪文件 |
| `curl ... \| sh` | 执行来源不明的脚本 |

通用原则：

1. 先 `echo` 出路径/命令，确认无误再执行
2. 危险操作前先备份
3. 能用 `--dry-run`、`-i`、`--help` 就先看
4. 生产环境避免手滑，重要目录设置好权限和备份

---

## 20. 本项目常用操作

```bash
# 进入仓库
cd /opt/env-deploy

# 启动某个服务
cd redis && ./run.sh
cd mysql && ./run.sh
cd elasticsearch && ./run.sh
cd nginx && ./run.sh

# 查看状态和日志
docker compose ps
docker compose logs -f --tail 200

# 健康检查
docker inspect --format '{{.State.Health.Status}}' redis
docker inspect --format '{{.State.Health.Status}}' mysql
docker inspect --format '{{.State.Health.Status}}' elasticsearch
docker inspect --format '{{.State.Health.Status}}' nginx

# 检查配置
cd redis && docker compose config >/dev/null && echo OK
cd nginx && docker compose exec -T nginx nginx -t
```

备份、外网访问和升级步骤见各服务目录下的 `README.md`。
