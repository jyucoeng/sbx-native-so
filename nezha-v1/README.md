# nezha-v1.so —— nezha v1/v2 agent 的 c-shared 封装

给 sbx-native 提供可自编的哪吒 v1 探针库，不再依赖上游分发站。

## 做法

不改上游任何一行代码：拉 `nezhahq/agent` 的 release 源码，把 `sbx_export.go`
（同属 `package main`，带 `//export`）复制进 `cmd/agent/`，再
`go build -buildmode=c-shared`。上游原 `main()`（urfave/cli）保留但不调用。

## 导出符号

```c
int StartNezhaAgent(char *payload);  // 启动，加载配置后立即返回 0
int StopNezhaAgent(void);            // 标记停止（重连循环无中断点，进程退出即回收）
```

## payload 格式

**配置文件模式**（与 sbx-native 现有 v1 形式一致）：

```json
{ "config": "/path/to/config.yml" }
```

配置文件字段与上游 `--config` 完全相同（`client_secret` / `server` / `tls` / `uuid` / …）。

**字段模式**（不读文件，直接填内存配置）：

```json
{
  "server": "panel.example.com:8008",
  "clientSecret": "<NZ_CLIENT_SECRET>",
  "uuid": "<uuid>",
  "tls": true,
  "insecureTls": true,
  "disableCommandExecute": false,
  "skipConnectionCount": true,
  "skipProcsCount": true
}
```

字段模式也会执行上游 `setEnv()`（初始化 DNS/HTTP 客户端），所以行为与配置文件模式一致。

## 必须知道的改动

1. **自更新被强制关闭。** 共享库里的 `os.Executable()` 指向宿主进程
   （node / python / java），上游自更新会试图替换那个二进制。`StartNezhaAgent`
   在 `preRun` 之后把 `DisableAutoUpdate` 置 true 并重新 `publishRuntimeConfig`，
   配置文件里写 `disable_auto_update: false` 也不会打开。
2. **上游 `setEnv()` 会改全局 DNS 解析器**（`net.DefaultResolver.PreferGo = true` +
   自定义 Dial 轮询 `dns` 列表）。这是上游行为，同进程的其它 Go 库（sing-box /
   komari / nezha-v0）也会受影响。通常无副作用。

## 版本与兼容性

哪吒 agent 的 v1 / v2 对 dashboard v1 **是通用的**：接入方式都是 `config.yml`
（`server` + `client_secret`）走 gRPC。v2 只是在这条协议上继续加功能
（配置下发、GeoIP 细化、MCP 等），不改变接入方式，所以两者可以互相顶替。

默认构建 `v2.5.2`（当前稳定版）。符号指纹比对显示，原先上游那份 `v1.so`
约等于 `v1.15`/`v2.0` 一代（不含 `geoIPReportOptions`、`startupConfigViewFrom`
这些 v2.5 才有的符号）。

需要完全对齐老版本行为时，换 tag 重编即可：

```bash
NEZHA_V1_VERSION=v1.15.0 ./build.sh linux
```

## 构建

```bash
cd nezha-v1
./build.sh            # 当前平台
./build.sh linux      # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
./build.sh docker     # 容器内编 linux/amd64
```

产物：`dist/<arch>/nezha-v1.so`。

## 验证

```bash
nm -D dist/amd64/nezha-v1.so | grep NezhaAgent
```

运行时由 sbx-native 默认从本仓库 Releases 的 `nezha-v1.so` / `nezha-v1-arm64.so` 拉取。
