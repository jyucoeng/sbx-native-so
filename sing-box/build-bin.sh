#!/usr/bin/env bash
# 构建 sing-box 可执行文件（子进程模式用，gzip 压缩后发布为 sbx-bin.gz）。
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${SING_BOX_VERSION:-v1.13.14}"
WORK="${WORK:-/tmp/sing-box-bin-build}"
MODE="${1:-native}"
OUT_DIR="${OUT_DIR:-dist-bin}"
TAGS="${SING_BOX_TAGS:-with_quic,with_utls,with_wireguard,with_gvisor}"

rm -rf "$WORK" && mkdir -p "$WORK"
curl -fsSL --retry 3 --retry-delay 3 \
  -o "$WORK/src.tar.gz" \
  "https://github.com/SagerNet/sing-box/archive/refs/tags/${VERSION}.tar.gz"
tar -C "$WORK" -xzf "$WORK/src.tar.gz"
SRC=$(ls -d "$WORK"/sing-box-* | head -1)

build() {
  local goos="$1" goarch="$2"
  local out
  out="$(pwd)/${OUT_DIR}/${goarch}/sbx-bin"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch} tags=${TAGS}"
  ( cd "$SRC" && \
    CGO_ENABLED=0 GOOS="$goos" GOARCH="$goarch" \
    go build -trimpath -tags "$TAGS" \
      -ldflags="-s -w -X github.com/sagernet/sing-box/constant.Version=${VERSION#v}" \
      -o "$out" ./cmd/sing-box )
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
