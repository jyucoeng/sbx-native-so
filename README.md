# sbx-native-so

[sbx-native](https://github.com/jyucoeng/sbx-native) 用到的共享库源码与构建。

所有库都编成 **c-shared**，导出 `int StartXxx(char*)` / `int StopXxx()`，
由宿主进程在进程内加载，不开子进程。

## 目录

| 目录 | 产物 | 上游 | 导出符号 |
| --- | --- | --- | --- |
| `komari/` | `komari.so` | [komari-agent](https://github.com/komari-monitor/komari-agent) 1.6.20 | `StartKomariAgent` / `StopKomariAgent` |
| `nezha-v1/` | `nezha-v1.so` | [nezhahq/agent](https://github.com/nezhahq/agent) v2.5.2 | `StartNezhaAgent` / `StopNezhaAgent` |
| `nezha-v0/` | `nezha-v0.so` | [nezhahq/agent](https://github.com/nezhahq/agent) v0.18.5 | `StartNezhaAgent` / `StopNezhaAgent` |
| `sing-box/` | `sbx.so` | [SagerNet/sing-box](https://github.com/SagerNet/sing-box) v1.13.14 | `StartSingBox` / `StopSingBox` |
| `cloudflared/` | `bot.so` | [cloudflare/cloudflared](https://github.com/cloudflare/cloudflared) 2026.12.0 | `StartCloudflared` / `StopCloudflared` |

其中 `sing-box` 和 `cloudflared` 上游没有 c-shared 支持（`cshared` 只是私有 build tag），
这里的导出层是用它们的公开 API 自己套的，不改上游源码。

## 版本约定

| 库 | 环境变量 | 默认 |
| --- | --- | --- |
| komari | `KOMARI_AGENT_VERSION` | `1.6.20` |
| nezha v1 | `NEZHA_V1_VERSION` | `v2.5.2` |
| nezha v0 | `NEZHA_V0_VERSION` | `v0.18.5` |
| sing-box | `SING_BOX_VERSION` | `v1.13.14`（对齐 `singbox-tools/sb.sh`） |
| cloudflared | `CLOUDFLARED_VERSION` | `2026.12.0` |

本地构建直接给环境变量；CI 则到 **Actions → Build shared libraries → Run workflow**，
五个框都已预填上面的默认值，只改你要换的那个即可，留空/不改就用默认。

```bash
KOMARI_AGENT_VERSION=1.2.5 ./komari/build.sh linux
SING_BOX_VERSION=v1.13.16 ./sing-box/build.sh linux
```

> `komari-agent` 的 tag 没有 `v` 前缀，Go 模块不能直接引用版本号，
> `komari/build.sh` 会先经 GitHub API 把 tag 解析成 commit 再 `go get`。

## 构建

本地：

```bash
cd <name>
./build.sh            # 当前平台
./build.sh linux      # linux/amd64 + arm64（需 gcc-aarch64-linux-gnu）
```

CI：手动触发 `Build shared libraries`，或打 tag（`v*`）发布 Release。

> 注意：cloudflared 2026.12.0 要求 Go ≥ 1.27.4。

## Release 资产命名

不带版本号，版本记录在 Release 备注里：

```
komari.so        komari-arm64.so
nezha-v1.so      nezha-v1-arm64.so
nezha-v0.so      nezha-v0-arm64.so
sbx.so           sbx-arm64.so
bot.so           bot-arm64.so
```

## 在 sbx-native 中引用

```text
https://github.com/jyucoeng/sbx-native-so/releases/latest/download/<资产名>
```

Java 版通过 `releaseLib()` 使用；node / python 在验证稳定后切换。
