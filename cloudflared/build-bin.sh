#!/usr/bin/env bash
# 构建 cloudflared 可执行文件（子进程模式用，gzip 压缩后发布为 bot-bin.gz）。
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${CLOUDFLARED_VERSION:-2026.12.0}"
WORK="${WORK:-/tmp/cloudflared-bin-build}"
MODE="${1:-native}"
OUT_DIR="${OUT_DIR:-dist-bin}"

rm -rf "$WORK" && mkdir -p "$WORK"
curl -fsSL --retry 3 --retry-delay 3 \
  -o "$WORK/src.tar.gz" \
  "https://github.com/cloudflare/cloudflared/archive/refs/tags/${VERSION}.tar.gz"
tar -C "$WORK" -xzf "$WORK/src.tar.gz"
SRC=$(ls -d "$WORK"/cloudflared-* | head -1)

build() {
  local goos="$1" goarch="$2"
  local out
  out="$(pwd)/${OUT_DIR}/${goarch}/bot-bin"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch}"
  ( cd "$SRC" && \
    CGO_ENABLED=0 GOOS="$goos" GOARCH="$goarch" \
    go build -trimpath -ldflags="-s -w -X main.Version=${VERSION}" \
      -o "$out" ./cmd/cloudflared )
  gzip -9 -f -k "$out"
  echo "   -> $out.gz"
}

if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH=/usr/local/go/bin:$PATH
fi

case "$MODE" in
  native) build "$(go env GOOS)" "$(go env GOARCH)" ;;
  linux)
    build linux amd64
    build linux arm64
    ;;
  *) echo "用法: $0 [native|linux]" >&2; exit 2 ;;
esac
