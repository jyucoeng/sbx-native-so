# sbx-native-so

[sbx-native](https://github.com/jyucoeng/sbx-native) 用到的共享库源码与构建。

所有库都编成 **c-shared**，导出 `int StartXxx(char*)` / `int StopXxx()`，
由宿主进程在进程内加载，不开子进程。

## 目录

| 目录 | 产物（Release 资产名） | 上游 | 导出符号 |
| --- | --- | --- | --- |
| `komari/` | `ko.so` / `ko-arm64.so` | [komari-agent](https://github.com/komari-monitor/komari-agent) 1.6.20 | `StartKomariAgent` / `StopKomariAgent` |
| `nezha-v1/` | `nz-v1.so` / `nz-v1-arm64.so` | [nezhahq/agent](https://github.com/nezhahq/agent) v2.5.2 | `StartNezhaAgent` / `StopNezhaAgent` |
| `nezha-v0/` | `nz-v0.so` / `nz-v0-arm64.so` | [nezhahq/agent](https://github.com/nezhahq/agent) v0.20.5 | `StartNezhaAgent` / `StopNezhaAgent` |
| `sing-box/` | `sbx.so` / `sbx-arm64.so` | [SagerNet/sing-box](https://github.com/SagerNet/sing-box) v1.13.14 | `StartSingBox` / `StopSingBox` |
| `cloudflared/` | `bot.so` / `bot-arm64.so` | [cloudflare/cloudflared](https://github.com/cloudflare/cloudflared) 2026.12.0 | `StartCloudflared` / `StopCloudflared` |

`sing-box` 和 `cloudflared` 上游没有 c-shared 支持（`cshared` 只是私有 build tag），
这里的导出层是用它们的公开 API 自己套的，不改上游源码。

## 可执行文件（子进程模式）

除了上面的 c-shared 库，Release 里还提供同名服务的**普通可执行文件**（gzip 压缩）：

| 文件 | 用途 |
| --- | --- |
| `sbx-bin.gz` / `sbx-bin-arm64.gz` | sing-box 可执行文件 |
| `bot-bin.gz` / `bot-bin-arm64.gz` | cloudflared 可执行文件 |
| `nz-bin.gz` / `nz-bin-arm64.gz` | 哪吒 agent 可执行文件（v1/v0 共用） |
| `ko-bin.gz` / `ko-bin-arm64.gz` | komari agent 可执行文件 |

用途：宿主机在 **JDK ≥ 25** 等无法在 JVM 内加载 Go 共享库的环境下，
改为用 `ProcessBuilder` 直接运行这些二进制（`inheritIO`），彻底隔离 Go 与 JVM 的运行时。

```bash
# 宿主机侧的参数形态
sbx run -c config.json -D <runtime-dir> --disable-color
bot tunnel --edge-ip-version auto --no-autoupdate --loglevel error --protocol http2 run --token <token>
nz  -c config.yaml
ko  -e https://<panel> -t <token> -i 3.0 --month-rotate 1 -u --disable-auto-update
```

下载后 gzip 解压、`chmod +x` 即可执行，均为静态链接（`CGO_ENABLED=0`）。

| 二进制 | 构建脚本 | 备注 |
| --- | --- | --- |
| `sbx-bin` | 官方 `cmd/sing-box`（`-tags with_quic,with_utls,with_wireguard,with_gvisor`） | |
| `bot-bin` | 官方 `cmd/cloudflared` | |
| `nz-bin` | 官方 `cmd/agent`（见 [nezha-v1/build.sh](nezha-v1/build.sh) 的 sed 段） | 构建时删掉刷屏日志：`Ping task N failed`、`TLS certificate verification is disabled`、缓存 IP 更新等 |
| `ko-bin` | [komari/build-bin.sh](komari/build-bin.sh) | 构建时删掉 `Ping task N failed`（容器无 `NET_RAW`）和 `Get IPV4/IPV6 Success`（每 5 分钟一条） |

## 版本约定

| 库 | 构建变量 | 默认 | 面板显示 |
| --- | --- | --- | --- |
| komari | `KOMARI_AGENT_VERSION` | `1.6.20` | `1.6.20` |
| nezha v1 | `NEZHA_V1_VERSION` | `v2.5.2` | `2.5.2`（去掉 `v`） |
| nezha v0 | `NEZHA_V0_VERSION` | `v0.20.5` | `0.20.5`（去掉 `v`） |
| sing-box | `SING_BOX_VERSION` | `v1.13.14`（对齐 `singbox-tools/sb.sh`） | — |
| cloudflared | `CLOUDFLARED_VERSION` | `2026.12.0` | `2026.12.0` |

上报给面板的版本号可以单独覆盖：

```bash
NEZHA_V1_VERSION=v2.5.2 NEZHA_V1_DISPLAY_VERSION=9.9.9 ./nezha-v1/build.sh linux
NEZHA_V0_DISPLAY_VERSION=0.20.5 ./nezha-v0/build.sh linux
```

本地构建直接给环境变量；CI 到 **Actions → Build shared libraries → Run workflow**，
版本输入框都已预填默认值，只改要换的那个即可。

```bash
KOMARI_AGENT_VERSION=1.2.5 ./komari/build.sh linux
SING_BOX_VERSION=v1.13.16 ./sing-box/build.sh linux
```

> `komari-agent` 的 tag 没有 `v` 前缀，Go 模块不能直接引用版本号，
> `komari/build.sh` 会先经 GitHub API 把 tag 解析成 commit 再 `go get`。

## 构建

```bash
cd <name>
./build.sh            # 当前平台
./build.sh linux      # linux/amd64 + arm64（需 gcc-aarch64-linux-gnu）
```

CI：手动触发 `Build shared libraries`，或打 tag（`v*`）发布 Release。

> cloudflared 2026.12.0 要求 **Go ≥ 1.27.4**。

## 构建时的日志裁剪

探针库在注入导出层时会顺带改上游源码，目的是让宿主端输出保持干净（`sed` 写在各自 `build.sh` 里）：

**nezha-v1**

| 处理 | 说明 |
| --- | --- |
| `NEZHA@` → `NZ@` | 日志前缀去标识化 |
| 删除 `正在更新本地缓存IP信息` | 每轮刷一次的固定日志 |
| 删除 `ICMP-Ping Task: Pinging` / `TCP-Ping Task: Pinging` | 面板每 30 秒下发三网延迟检测，会刷三行 |
| `logger.SetEnable(false)`（wrapper 内） | 运行期所有 agent 日志静默 |
| 版本去掉 `v` 前缀 | 面板显示 `2.5.2` 而不是 `v2.5.2` |

**komari**

| 处理 | 说明 |
| --- | --- |
| 版本去掉 `-sbx` 后缀 | 面板显示 `1.6.20` |
| `filterWriter` 丢弃全部日志（wrapper 内） | 运行期零输出 |

## Release 资产命名

**不带版本号**，版本记录在 Release 备注里：

```
ko.so          ko-arm64.so
nz-v1.so       nz-v1-arm64.so
nz-v0.so       nz-v0-arm64.so
sbx.so         sbx-arm64.so
bot.so         bot-arm64.so
```

## 在 sbx-native 中引用

```text
https://github.com/jyucoeng/sbx-native-so/releases/latest/download/<资产名>
```

Java / Node / Python 三版都通过各自的 `releaseLib()` 使用；
`SO_BASE_URL` 可以把整个基地址指向镜像。

## 已知兼容性问题

**JDK 25 下加载会 SIGILL 崩溃**：

```
SIGILL (0x4) at pc=...
Problematic frame:
C  [bot.so+...]  x_cgo_sigaction+0x5
```

原因是 Go runtime 在 c-shared 初始化时安装信号处理器（`x_cgo_sigaction`），
与 JDK 25 的 JVM 信号处理冲突。Java 17/21 正常。

可选的处理方向：
- 启动命令加 `-Xrs`（让 JVM 少接管信号），需先验证是否有效；
- 或把对应库改为子进程方式运行（官方二进制 + `ProcessBuilder`），彻底隔离两个 runtime。
