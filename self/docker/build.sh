#!/bin/bash
#
# 构建 Docker 镜像并启动容器编译 Erlang/OTP
# 容器会被复用：如果已存在则直接使用，不存在才创建新的
#
# 用法:
#   ./self/docker/build.sh              # 构建镜像 + 编译 OTP
#   ./self/docker/build.sh shell        # 构建镜像 + 进入容器 shell（手动编译）
#   ./self/docker/build.sh image        # 仅构建镜像
#   ./self/docker/build.sh compile      # 仅编译（复用已有容器）
#   ./self/docker/build.sh stop         # 停止并删除容器
#

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OTP_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

IMAGE_NAME="otp-build"
CONTAINER_NAME="otp-build-container"
JOBS="${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

build_image() {
    echo "==> 构建 Docker 镜像: $IMAGE_NAME"
    docker build -t "$IMAGE_NAME" "$SCRIPT_DIR"
}

# 检查容器是否存在且正在运行，如果已停止则启动，如果不存在则创建
ensure_container() {
    local state
    state=$(docker inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo "not_found")

    case "$state" in
        running)
            echo "==> 容器已在运行: $CONTAINER_NAME"
            ;;
        exited|created)
            echo "==> 启动已有容器: $CONTAINER_NAME"
            docker start "$CONTAINER_NAME"
            ;;
        *)
            echo "==> 创建新容器: $CONTAINER_NAME"
            docker run -d \
                --name "$CONTAINER_NAME" \
                -v "$OTP_DIR:/otp" \
                -e MAKEFLAGS="-j$JOBS" \
                -e ERL_TOP=/otp \
                "$IMAGE_NAME" \
                sleep infinity
            ;;
    esac
}

run_compile() {
    ensure_container
    echo "==> 在容器中编译 Erlang/OTP (并行任务数: $JOBS)"
    docker exec \
        -e MAKEFLAGS="-j$JOBS" \
        -e ERL_TOP=/otp \
        "$CONTAINER_NAME" \
        bash -c './configure && make && make TYPE=debug FLAVOR=emu'
}

run_shell() {
    ensure_container
    echo "==> 进入容器 shell"
    docker exec -it \
        -e MAKEFLAGS="-j$JOBS" \
        -e ERL_TOP=/otp \
        "$CONTAINER_NAME" \
        /bin/bash
}

case "${1:-all}" in
    image)
        build_image
        ;;
    compile)
        run_compile
        ;;
    shell)
        build_image
        run_shell
        ;;
    all)
        build_image
        run_compile
        ;;
    stop)
        echo "==> 停止并删除容器: $CONTAINER_NAME"
        docker rm -f "$CONTAINER_NAME" 2>/dev/null || true
        ;;
    *)
        echo "用法: $0 {all|image|compile|shell|stop}"
        echo ""
        echo "  all      - 构建镜像并编译 (默认)"
        echo "  image    - 仅构建 Docker 镜像"
        echo "  compile  - 仅在容器中编译 (复用已有容器)"
        echo "  shell    - 构建镜像并进入容器 shell (复用已有容器)"
        echo "  stop     - 停止并删除容器"
        exit 1
        ;;
esac
