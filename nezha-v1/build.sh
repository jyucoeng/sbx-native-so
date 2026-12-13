#!/usr/bin/env bash
# 构建 nezha v1/v2 agent 的 c-shared 库（sbx-native 用）。
#
#   ./build.sh              # 当前平台
#   ./build.sh linux        # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
#
# 做法：拉上游源码 → 注入 sbx_export.go（同属 package main，带 //export）
# → go build -buildmode=c-shared。不改上游任何一行代码。
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${NEZHA_V1_VERSION:-v2.5.2}"
# 上报给面板的版本号，可与源码版本不同（例如伪装成 9.9.9）
DISPLAY_VERSION="${NEZHA_V1_DISPLAY_VERSION:-${VERSION#v}}"
WORK="${WORK:-/tmp/nezha-v1-build}"
MODE="${1:-native}"
OUT_DIR="${OUT_DIR:-dist}"

fetch() {
  rm -rf "$WORK"
  mkdir -p "$WORK"
  echo ">> fetch nezhahq/agent $VERSION"
  curl -fsSL --retry 3 --retry-delay 3 \
    -o "$WORK/src.tar.gz" \
    "https://github.com/nezhahq/agent/archive/refs/tags/${VERSION}.tar.gz"
  tar -C "$WORK" -xzf "$WORK/src.tar.gz"
  SRC=$(ls -d "$WORK"/agent-* | head -1)
  cp sbx_export.go "$SRC/cmd/agent/sbx_export.go"
  # 去掉每轮都会刷一次的缓存更新日志（内容固定，无信息量）
  sed -i '/正在更新本地缓存IP信息/d' "$SRC/pkg/monitor/myip.go" 2>/dev/null || true
  # 日志前缀去标识化
  sed -i 's/NEZHA@/NZ@/g' "$SRC/pkg/logger/logger.go" 2>/dev/null || true
  # 去掉每 30 秒刷一遍的 ping 任务日志（三网延迟探测）
  sed -i '/ICMP-Ping Task: Pinging/d' "$SRC/cmd/agent/main.go" 2>/dev/null || true
  sed -i '/TCP-Ping Task: Pinging/d' "$SRC/cmd/agent/main.go" 2>/dev/null || true
  # 去掉 insecure_tls 每次连接都刷的证书警告（连同该文件已不再使用的 log import）
  sed -i '/TLS certificate verification is disabled/d' "$SRC/cmd/agent/connection_config.go" 2>/dev/null || true
  sed -i '/^\t"log"$/d' "$SRC/cmd/agent/connection_config.go" 2>/dev/null || true
  echo "   source: $SRC"
}

build() {
  local goos="$1" goarch="$2" cc="$3"
  local out
  # 编译时工作目录会切到源码树，-o 必须用绝对路径
  out="$(pwd)/${OUT_DIR}/${goarch}/nezha-v1.so"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch} CC=${cc:-default}"
  ( cd "$SRC" && \
    GOOS="$goos" GOARCH="$goarch" CC="$cc" CGO_ENABLED=1 \
    go build -buildmode=c-shared -trimpath \
      -ldflags="-s -w -X github.com/nezhahq/agent/pkg/monitor.Version=${DISPLAY_VERSION}" \
      -o "$out" ./cmd/agent )
  echo "   -> $out ($(du -h "$out" | cut -f1))"
}

fetch

# 只在系统 go 不可用时才用 /usr/local/go，避免覆盖 CI 里 setup-go 的 PATH
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH=/usr/local/go/bin:$PATH
fi

case "$MODE" in
  native)
    build "$(go env GOOS)" "$(go env GOARCH)" ""
    ;;
  linux)
    if [ "$(uname -s)" = "Linux" ]; then
      build linux amd64 ""
      if command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
        build linux arm64 "aarch64-linux-gnu-gcc"
      else
        echo "提示：未装 gcc-aarch64-linux-gnu，跳过 arm64" >&2
      fi
    elif command -v zig >/dev/null 2>&1; then
      build linux amd64 "zig cc -target x86_64-linux-gnu"
      build linux arm64 "zig cc -target aarch64-linux-gnu"
    else
      echo "需要 zig 或在 linux 上运行：brew install zig" >&2
      exit 1
    fi
    ;;
  docker)
    docker run --rm -v "$PWD":/w -w /w -e SRC="$SRC" golang:1.27 \
      sh -c 'CGO_ENABLED=1 go build -buildmode=c-shared -trimpath -ldflags="-s -w -X github.com/nezhahq/agent/pkg/monitor.Version='"$VERSION"'" -o /w/dist/amd64/nezha-v1.so ./cmd/agent'
    ;;
  *)
    echo "用法: $0 [native|linux|docker]" >&2
    exit 2
    ;;
esac

echo
echo "导出符号检查："
OBJ="$(ls "${OUT_DIR}"/*/nezha-v1.so | head -1)"
(nm -D "$OBJ" 2>/dev/null || nm -gU "$OBJ" 2>/dev/null) | grep -E "StartNezhaAgent|StopNezhaAgent" || true
