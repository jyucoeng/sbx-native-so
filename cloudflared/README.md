# bot.so —— cloudflared 的 c-shared 构建

给 sbx-native 提供**可自编**的 cloudflared 共享库，替代上游分发站的 `bot.so`。

## 做法

上游没有 c-shared 支持，公开代码里也搜不到 `StartCloudflared` 的 Go 实现。
这里用**同包注入**（和 nezha 系列同一手法）：把 `sbx_export.go` 复制进
`cmd/cloudflared/`，复用官方 `main()` 里的 app 构造和未导出的 `runApp()`，
再把 args 交给官方 CLI 解析。不改上游一行代码。

## 版本

跟随上游最新 release：**2026.12.0**。换版本：

```bash
CLOUDFLARED_VERSION=2026.11.2 ./build.sh linux
```

> 注意：`2026.12.0` 的 go.mod 要求 Go ≥ 1.27.4。用旧工具链会报
> `go.mod requires go >= 1.27.4`。

## 导出符号

```c
int StartCloudflared(char *payload);  // 启动，立即返回
int StopCloudflared(void);            // close(shutdown channel)
```

## payload

```json
{
  "args": ["tunnel", "--edge-ip-version", "auto", "--no-autoupdate",
           "--protocol", "http2", "--url", "http://localhost:8001"]
}
```

`args` 原样交给 cloudflared CLI，所以支持 quick tunnel、token 隧道、`tunnel run --token` 等
所有子命令形式。

## 构建

```bash
cd so/cloudflared
./build.sh            # 当前平台
./build.sh linux      # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
```

产物：`dist/<arch>/bot.so`。

## 验证

```bash
nm -D dist/amd64/bot.so | grep Cloudflared
```

实测（Debian 12 / x86_64）会打印 `Version 2026.12.0`，并成功建出
`*.trycloudflare.com` quick tunnel、`Registered tunnel connection`。
