#!/usr/bin/env bash
# 构建 nezha v0 agent 的 c-shared 库（sbx-native 用）。
#
#   ./build.sh              # 当前平台
#   ./build.sh linux        # linux/amd64 + linux/arm64（需要 zig）
#
# 做法：拉上游 v0.20.5 源码 → 注入 sbx_export.go（同属 package main，带 //export）
# → go build -buildmode=c-shared。不改上游任何一行代码。
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${NEZHA_V0_VERSION:-v0.20.5}"
# 上报给面板的版本号，可与源码版本不同
DISPLAY_VERSION="${NEZHA_V0_DISPLAY_VERSION:-${VERSION#v}}"
WORK="${WORK:-/tmp/nezha-v0-build}"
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
  echo "   source: $SRC"
}

build() {
  local goos="$1" goarch="$2" cc="$3"
  local out
  # 注意：编译时工作目录会切到源码树，-o 必须用绝对路径
  out="$(pwd)/${OUT_DIR}/${goarch}/nezha-v0.so"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch} CC=${cc:-default}"
  ( cd "$SRC" && \
    GOOS="$goos" GOARCH="$goarch" CC="$cc" CGO_ENABLED=1 \
    go build -buildmode=c-shared -trimpath \
      -ldflags="-s -w -X main.version=${DISPLAY_VERSION}" \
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
    # 在 linux 机器上直接编；交叉编 arm64 需要 aarch64-linux-gnu-gcc。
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
    docker run --rm -v "$PWD":/w -w /w -e SRC="$SRC" golang:1.22 \
      sh -c 'CGO_ENABLED=1 go build -buildmode=c-shared -trimpath -ldflags="-s -w -X main.version='"$VERSION"'" -o /w/dist/amd64/nezha-v0.so ./cmd/agent'
    ;;
  *)
    echo "用法: $0 [native|linux|docker]" >&2
    exit 2
    ;;
esac

echo
echo "导出符号检查："
OBJ="$(ls "${OUT_DIR}"/*/nezha-v0.so | head -1)"
(nm -D "$OBJ" 2>/dev/null || nm -gU "$OBJ" 2>/dev/null) | grep -E "StartNezhaAgent|StopNezhaAgent" || true
