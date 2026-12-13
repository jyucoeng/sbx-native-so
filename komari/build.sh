#!/usr/bin/env bash
# 构建 komari.so（Go c-shared），产出供 sbx-native 在进程内加载的共享库。
#
#   ./build.sh              # 编当前平台
#   ./build.sh linux        # 交叉编 linux/amd64 + linux/arm64（需要 zig）
#
# 产物默认在 dist/<goarch>/komari.so，之后上传到你自己的分发站
# （与 sbx.so / v1.so 同一目录），或通过 KOMARI_LIB_URL 指定地址。
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-native}"
export CGO_ENABLED=1
LDFLAGS="-s -w"
# 版本号用于在面板里区分构建，不影响上报数据
LDFLAGS="$LDFLAGS -X github.com/komari-monitor/komari-agent/update.CurrentVersion=1.6.20-sbx"

build() {
  local goos="$1" goarch="$2" cc="$3"
  local out="dist/${goarch}/komari.so"
  mkdir -p "dist/${goarch}"
  echo ">> GOOS=${goos} GOARCH=${goarch} CC=${cc:-default}"
  GOOS="$goos" GOARCH="$goarch" CC="$cc" \
    go build -buildmode=c-shared -trimpath -ldflags="$LDFLAGS" -o "$out" .
  echo "   -> $out ($(du -h "$out" | cut -f1))"
}

case "$MODE" in
  native)
    build "$(go env GOOS)" "$(go env GOARCH)" ""
    ;;
  linux)
    # 交叉编译 c-shared 需要目标平台 C 工具链，zig cc 是最省事的一种。
    if ! command -v zig >/dev/null 2>&1; then
      echo "需要 zig 才能交叉编译 c-shared：brew install zig" >&2
      exit 1
    fi
    build linux amd64 "zig cc -target x86_64-linux-gnu"
    build linux arm64 "zig cc -target aarch64-linux-gnu"
    ;;
  docker)
    # 没有 zig 时用官方 golang 镜像（在容器里天然是 linux/amd64）
    docker run --rm -v "$PWD":/src -w /src golang:1.27 \
      sh -c 'CGO_ENABLED=1 go build -buildmode=c-shared -trimpath -ldflags="-s -w -X github.com/komari-monitor/komari-agent/update.CurrentVersion=1.6.20-sbx" -o dist/amd64/komari.so .'
    ;;
  *)
    echo "用法: $0 [native|linux|docker]" >&2
    exit 2
    ;;
esac

echo
echo "导出符号检查："
nm -D "dist/$(go env GOARCH)/komari.so" 2>/dev/null | grep -E "StartKomariAgent|StopKomariAgent" \
  || nm -gU "dist/$(go env GOARCH)/komari.so" 2>/dev/null | grep -E "StartKomariAgent|StopKomariAgent" \
  || echo "  (nm 不可用，跳过)"
