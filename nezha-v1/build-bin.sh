#!/usr/bin/env bash
# 构建哪吒 agent 可执行文件（子进程模式用，v1/v0 共用，发布为 nz-bin.gz）。
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${NEZHA_V1_VERSION:-v2.5.2}"
WORK="${WORK:-/tmp/nezha-bin-build}"
MODE="${1:-native}"
OUT_DIR="${OUT_DIR:-dist-bin}"
DISPLAY_VERSION="${NEZHA_V1_DISPLAY_VERSION:-${VERSION#v}}"

rm -rf "$WORK" && mkdir -p "$WORK"
curl -fsSL --retry 3 --retry-delay 3 \
  -o "$WORK/src.tar.gz" \
  "https://github.com/nezhahq/agent/archive/refs/tags/${VERSION}.tar.gz"
tar -C "$WORK" -xzf "$WORK/src.tar.gz"
SRC=$(ls -d "$WORK"/agent-* | head -1)

# 去掉刷屏日志
sed -i '/正在更新本地缓存IP信息/d' "$SRC/pkg/monitor/myip.go" 2>/dev/null || true
sed -i 's/NEZHA@/NZ@/g' "$SRC/pkg/logger/logger.go" 2>/dev/null || true
sed -i '/ICMP-Ping Task: Pinging/d' "$SRC/cmd/agent/main.go" 2>/dev/null || true
sed -i '/TCP-Ping Task: Pinging/d' "$SRC/cmd/agent/main.go" 2>/dev/null || true
sed -i '/TLS certificate verification is disabled/d' "$SRC/cmd/agent/connection_config.go" 2>/dev/null || true
sed -i '/^\t"log"$/d' "$SRC/cmd/agent/connection_config.go" 2>/dev/null || true

build() {
  local goos="$1" goarch="$2"
  local out
  out="$(pwd)/${OUT_DIR}/${goarch}/nz-bin"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch}"
  ( cd "$SRC" && \
    CGO_ENABLED=0 GOOS="$goos" GOARCH="$goarch" \
    go build -trimpath -ldflags="-s -w -X github.com/nezhahq/agent/pkg/monitor.Version=${DISPLAY_VERSION}" \
      -o "$out" ./cmd/agent )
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
