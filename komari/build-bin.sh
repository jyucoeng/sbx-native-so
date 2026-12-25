#!/usr/bin/env bash
# 构建 komari agent 的可执行文件（子进程模式用，不是 c-shared）。
#
#   ./build-bin.sh            # 当前平台
#   ./build-bin.sh linux      # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
#
# 与 c-shared 版本的区别：
#   1. 普通 exe，由宿主用 ProcessBuilder 启动；
#   2. 额外删掉 server/task.go 里每轮刷屏的
#      "Ping task N failed: listen ip4:icmp : socket: operation not permitted"
#      （容器没有 NET_RAW，ICMP 检测必然失败）。
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${KOMARI_AGENT_VERSION:-1.6.20}"
MODE="${1:-native}"
OUT_DIR="${OUT_DIR:-dist-bin}"
WORK="${WORK:-/tmp/komari-bin-build}"

# tag 没有 v 前缀，Go 模块不能直接引用，先解析成 commit
SHA=$(curl -fsSL --retry 3 \
      "https://api.github.com/repos/komari-monitor/komari-agent/commits/${VERSION}" \
      | sed -n 's/.*"sha": "\([0-9a-f]\{40\}\)".*/\1/p' | head -1)
if [ -z "$SHA" ]; then
  echo "无法解析 ${VERSION} 对应的 commit" >&2
  exit 1
fi

rm -rf "$WORK"
mkdir -p "$WORK"
echo ">> fetch komari-agent ${VERSION} (${SHA:0:10})"
curl -fsSL --retry 3 -o "$WORK/src.tar.gz" \
  "https://github.com/komari-monitor/komari-agent/archive/${SHA}.tar.gz"
tar -C "$WORK" -xzf "$WORK/src.tar.gz"
SRC=$(ls -d "$WORK"/komari-agent-* | head -1)

# 去掉 ICMP ping 失败刷屏
sed -i '/Ping task %d failed/d' "$SRC/server/task.go"
# 去掉每 5 分钟一次的 IP 探测日志
sed -i '/Get IPV4 Success/d;/Get IPV6 Success/d' "$SRC/monitoring/unit/ip.go"

build() {
  local goos="$1" goarch="$2" cc="$3"
  local out
  out="$(pwd)/${OUT_DIR}/${goarch}/ko-bin"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch} CC=${cc:-default}"
  ( cd "$SRC" && \
    CGO_ENABLED=0 GOOS="$goos" GOARCH="$goarch" CC="$cc" \
    go build -trimpath -ldflags="-s -w -X github.com/komari-monitor/komari-agent/update.CurrentVersion=${VERSION}" \
      -o "$out" . )
  gzip -9 -f -k "$out"
  echo "   -> $out  (+ .gz)"
}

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
      fi
    else
      echo "linux 模式请在 Linux 上运行（需要目标平台 gcc）" >&2
      exit 1
    fi
    ;;
  *)
    echo "用法: $0 [native|linux]" >&2
    exit 2
    ;;
esac
