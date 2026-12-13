#!/usr/bin/env bash
# 构建 cloudflared 的 c-shared 库（bot.so 的自编替代）。
#
#   ./build.sh              # 当前平台
#   ./build.sh linux        # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
#
# 与上游 release 的区别只有两层：多一个 sbx_export.go，以及 -buildmode=c-shared。
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${CLOUDFLARED_VERSION:-2026.12.0}"
WORK="${WORK:-/tmp/cloudflared-build}"
MODE="${1:-native}"
OUT_DIR="${OUT_DIR:-dist}"

fetch() {
  rm -rf "$WORK"
  mkdir -p "$WORK"
  echo ">> fetch cloudflare/cloudflared $VERSION"
  curl -fsSL --retry 3 --retry-delay 3 \
    -o "$WORK/src.tar.gz" \
    "https://github.com/cloudflare/cloudflared/archive/refs/tags/${VERSION}.tar.gz"
  tar -C "$WORK" -xzf "$WORK/src.tar.gz"
  SRC=$(ls -d "$WORK"/cloudflared-* | head -1)
  cp sbx_export.go "$SRC/cmd/cloudflared/sbx_export.go"
  echo "   source: $SRC"
}

build() {
  local goos="$1" goarch="$2" cc="$3"
  local out
  out="$(pwd)/${OUT_DIR}/${goarch}/bot.so"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch} CC=${cc:-default}"
  ( cd "$SRC" && \
    GOOS="$goos" GOARCH="$goarch" CC="$cc" CGO_ENABLED=1 \
    go build -buildmode=c-shared -trimpath \
      -ldflags="-s -w -X main.Version=${VERSION}" \
      -o "$out" ./cmd/cloudflared )
  echo "   -> $out ($(du -h "$out" | cut -f1))"
}

fetch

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
  *)
    echo "用法: $0 [native|linux]" >&2
    exit 2
    ;;
esac

echo
echo "导出符号检查："
OBJ="$(ls "${OUT_DIR}"/*/bot.so | head -1)"
(nm -D "$OBJ" 2>/dev/null || nm -gU "$OBJ" 2>/dev/null) | grep -E "StartCloudflared|StopCloudflared" || true
