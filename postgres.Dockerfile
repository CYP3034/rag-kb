# 自定义 PostgreSQL 镜像：pgvector + zhparser（中文全文检索）
#
# 社区没有同时维护 pgvector + zhparser 的官方镜像，所以用多阶段构建：
# - builder 阶段在 postgres:16-bookworm 上编译 SCWS 与 zhparser
# - 运行阶段直接基于 pgvector/pgvector:pg16，把 zhparser 产物拷过去
# 一次 `docker compose up -d --build` 即可同时拿到两个扩展。

ARG PG_MAJOR=16

FROM postgres:${PG_MAJOR}-bookworm AS builder

ARG PG_MAJOR

# 容器解析出的外网地址常是 IPv6（如 deb.debian.org → 2a04:4e42:...），
# 而多数云主机没有 IPv6 出口 —— 连过去不会失败，只会一直挂着，表现为
# 构建"卡死"而非报错。让 getaddrinfo 优先返回 IPv4，apt / curl / git 全受益。
# （排查依据：容器内 `getent hosts deb.debian.org` 只回 IPv6，
#   而直连 IPv4 地址是通的。）
RUN echo 'precedence ::ffff:0:0/96  100' >> /etc/gai.conf \
    && echo 'Acquire::ForceIPv4 "true";' > /etc/apt/apt.conf.d/99force-ipv4

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        git \
        postgresql-server-dev-${PG_MAJOR} \
    && rm -rf /var/lib/apt/lists/*

# SCWS：zhparser 的底层中文分词库
# 用官方发布的 1.2.3 tarball（自带 configure，避免对 autotools 链路的依赖），
# 上游 git master 的 Makefile.am 在新版 automake 下会失败
RUN curl -fsSL http://www.xunsearch.com/scws/down/scws-1.2.3.tar.bz2 -o /tmp/scws.tar.bz2 \
    && mkdir -p /tmp/scws \
    && tar -xjf /tmp/scws.tar.bz2 -C /tmp/scws --strip-components=1 \
    && cd /tmp/scws \
    && ./configure \
    && make -j"$(nproc)" \
    && make install

# zhparser：把 SCWS 包装成 PostgreSQL parser 扩展
#
# 不用 git clone：国内服务器直连 github.com 不通，git 会挂很久才报 exit 128。
# 改用 curl 下 tarball 并走加速站 —— curl -f 连不上会立即失败，不会像 git 那样干等。
#
# 加速站选 ghfast.top：实测 gh-proxy.com 返回 403、ghproxy.net 下载会被截断，
# 只有 ghfast.top 返回完整可解压的 tar.gz。这类站点时效性差，将来若失效，
# 换一个能返回合法 tar.gz 的即可（校验方法：curl 下来的文件要能 tar -tzf 通过）。
RUN curl -fsSL https://ghfast.top/https://github.com/amutu/zhparser/archive/refs/heads/master.tar.gz \
        -o /tmp/zhparser.tar.gz \
    && mkdir -p /tmp/zhparser \
    && tar -xzf /tmp/zhparser.tar.gz -C /tmp/zhparser --strip-components=1 \
    && cd /tmp/zhparser \
    && make \
    && make install


FROM pgvector/pgvector:pg16

ARG PG_MAJOR=16

# 拷贝 zhparser 编译产物：动态库 + 扩展元数据 + 词典文件
COPY --from=builder /usr/lib/postgresql/${PG_MAJOR}/lib/zhparser.so \
    /usr/lib/postgresql/${PG_MAJOR}/lib/
COPY --from=builder /usr/local/lib/libscws.* /usr/local/lib/
COPY --from=builder /usr/share/postgresql/${PG_MAJOR}/extension/zhparser* \
    /usr/share/postgresql/${PG_MAJOR}/extension/
COPY --from=builder /usr/share/postgresql/${PG_MAJOR}/tsearch_data/ \
    /usr/share/postgresql/${PG_MAJOR}/tsearch_data/

# 让 ld 能找到 /usr/local/lib 下的 libscws.so
RUN ldconfig
