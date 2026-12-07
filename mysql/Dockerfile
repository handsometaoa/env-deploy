# MySQL 会忽略 world-writable 的配置文件；Windows bind mount 会把文件呈现成 0777。
# 把 my.cnf 复制进镜像并固定 644，保证 Linux / Windows 行为一致。
FROM mysql:8.4

COPY conf/my.cnf /etc/mysql/conf.d/my.cnf
RUN chmod 644 /etc/mysql/conf.d/my.cnf
