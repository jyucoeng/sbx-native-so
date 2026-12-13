#!/usr/bin/env bash
# 构建 komari.so（Go c-shared），供 sbx-native 在进程内加载。
#
#   ./build.sh                                  # 编当前平台
#   ./build.sh linux                            # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
#   KOMARI_AGENT_VERSION=1.2.5 ./build.sh linux # 指定上游版本
#
# 版本说明：komari-agent 的 tag 没有 `v` 前缀，Go 模块无法直接引用版本号，
# 所以先用 GitHub API 把 tag 解析成 commit，再 go get 该 commit。
# 不设置 KOMARI_AGENT_VERSION 时，沿用 go.mod 里已锁定的版本。
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-native}"
OUT_DIR="${OUT_DIR:-dist}"
export CGO_ENABLED=1

switch_version() {
  local want="$1" sha
  echo ">> switch komari-agent -> ${want}"
  sha=$(curl -fsSL --retry 3 "https://api.github.com/repos/komari-monitor/komari-agent/commits/${want}" \
        | sed -n 's/.*"sha": "\([0-9a-f]\{40\}\)".*/\1/p' | head -1)
  if [ -z "$sha" ]; then
    echo "无法解析 ${want} 对应的 commit" >&2
    exit 1
  fi
  go get "github.com/komari-monitor/komari-agent@${sha}"
  go mod tidy
}

if [ -n "${KOMARI_AGENT_VERSION:-}" ]; then
  switch_version "$KOMARI_AGENT_VERSION"
fi
VERSION="${KOMARI_AGENT_VERSION:-1.6.20}"

build() {
  local goos="$1" goarch="$2" cc="$3"
  local out
  out="$(pwd)/${OUT_DIR}/${goarch}/komari.so"
  mkdir -p "$(dirname "$out")"
  echo ">> GOOS=${goos} GOARCH=${goarch} CC=${cc:-default} komari=${VERSION}"
  GOOS="$goos" GOARCH="$goarch" CC="$cc" \
    go build -buildmode=c-shared -trimpath \
      -ldflags="-s -w -X github.com/komari-monitor/komari-agent/update.CurrentVersion=${VERSION}-sbx" \
      -o "$out" .
  echo "   -> $out ($(du -h "$out" | cut -f1))"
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
OBJ="$(ls "${OUT_DIR}"/*/komari.so | head -1)"
(nm -D "$OBJ" 2>/dev/null || nm -gU "$OBJ" 2>/dev/null) | grep -E "StartKomariAgent|StopKomariAgent" || true
