FROM rockylinux:9

ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

# 安装编译 Erlang/OTP 所需的依赖
# 启用 CRB 仓库（提供 wxGTK3-devel 等开发包）
RUN dnf -y update && \
    dnf -y install epel-release && \
    /usr/bin/crb enable && \
    dnf -y groupinstall "Development Tools" && \
    dnf -y install \
        autoconf \
        m4 \
        gcc \
        gcc-c++ \
        make \
        perl \
        flex \
        git \
        pkg-config \
        ncurses-devel \
        openssl-devel \
        zlib-devel \
        unixODBC-devel \
        lksctp-tools-devel \
        java-11-openjdk-devel \
        wxGTK3-devel \
        sed \
    && dnf clean all

# 设置工作目录
WORKDIR /otp

# 默认使用 8 个并行任务
ENV MAKEFLAGS="-j8"
ENV ERL_TOP=/otp

CMD ["/bin/bash"]
