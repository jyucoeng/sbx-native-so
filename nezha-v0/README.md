# nezha-v0.so —— nezha v0 agent 的 c-shared 封装

给 sbx-native 提供**可用的** nezha v0 探针库。

## 为什么需要自己编

第三方分发站那份 `agent.so` 是把 v0 agent **整包**编成了 c-shared，
但没有 `//export` 入口——`dlopen` 能成功，`dlsym("StartNezhaAgent")` 却拿不到，
koffi/ctypes 一调用就会抛异常并带走整个进程。

这里不改上游任何一行代码，只在它的 `cmd/agent/` 目录里附加一个导出文件
（`sbx_export.go`，同属 `package main`），再 `go build -buildmode=c-shared`。
上游原 `main()` 保留但不调用。

## 导出符号

```c
int StartNezhaAgent(char *payload);  // 启动，立即返回 0，agent 在后台循环
int StopNezhaAgent(void);            // 标记停止（上游重连循环无中断点，进程退出即回收）
```

## payload 格式

**args 形式**（与 sbx-native 现有 v0 payload 完全一致）：

```json
{
  "args": ["-s", "panel.example.com:5555", "-p", "<agent secret>", "--tls",
           "--report-delay", "4", "--skip-conn", "--skip-procs",
           "--disable-auto-update"]
}
```

**字段形式**：

```json
{
  "server": "panel.example.com:5555",
  "clientSecret": "<agent secret>",
  "tls": true,
  "insecureTls": false,
  "reportDelay": 4,
  "disableAutoUpdate": true,
  "skipConnectionCount": true,
  "skipProcsCount": true,
  "disableCommandExecute": false
}
```

也可简写为 `{"server":"https://panel.example.com:443","key":"<agent secret>"}`：
`https://` 前缀会自动转成 `host:443` 并开启 `tls`，`key` 等价于 `clientSecret`。

两者可混用，`args` 最后应用、优先。

## 参数对照（上游 flag）

| payload | 上游参数 | 说明 |
| --- | --- | --- |
| `server` | `-s` / `--server` | 面板 gRPC 地址，支持 `https://host:443` 自动规整 |
| `clientSecret` / `key` | `-p` / `--password` | agent secret，必填 |
| `tls` | `--tls` | 启用 TLS；`server` 以 `https://` 开头时自动置 true |
| `insecureTls` | `-k` / `--insecure` | 跳过证书校验 |
| `reportDelay` | `--report-delay` | 上报间隔，合法区间 1–4，越界自动回 4 |
| `skipConnectionCount` | `--skip-conn` | 不统计连接数 |
| `skipProcsCount` | `--skip-procs` | 不统计进程数 |
| `disableCommandExecute` | `--disable-command-execute` | 禁止面板下发命令 |
| `disableAutoUpdate` | `--disable-auto-update` | **本封装恒为 true**，见下 |

## 两个必须知道的改动

1. **自更新被强制关闭。** 共享库里的 `os.Executable()` 指向宿主进程（node/python/java），
   上游自更新会试图替换那个二进制。所以 `StartNezhaAgent` 无条件把
   `DisableAutoUpdate` 置 true，payload 里传 `false` 也不会打开。
2. **上游 `init()` 会改全局 DNS 解析器**（`net.DefaultResolver.PreferGo = true`，多 DNS 轮询）。
   这是上游行为，同一进程里的其它 Go 库（sing-box / komari / nezha v1）也会受影响。
   通常无副作用；如果你的环境对 DNS 行为敏感，优先用 v1。

## 构建

```bash
cd nezha-v0
./build.sh            # 当前平台
./build.sh linux      # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
./build.sh docker     # 容器内编 linux/amd64
```

脚本会拉 `nezhahq/agent` 的 `v0.18.5` 源码到 `/tmp/nezha-v0-build`，
注入 `sbx_export.go` 后编译，产物在 `dist/<arch>/nezha-v0.so`。

## 验证

```bash
nm -D dist/amd64/nezha-v0.so | grep NezhaAgent
```

运行时由 sbx-native 默认从本仓库 Releases 的 `nezha-v0.so` / `nezha-v0-arm64.so` 拉取。
