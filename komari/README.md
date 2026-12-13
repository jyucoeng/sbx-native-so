# komari.so —— sbx-native 的 komari 探针封装

把 [komari-agent](https://github.com/komari-monitor/komari-agent) 编成一个共享库，
让 sbx-native 在**进程内**上报，不开子进程，与 nezha 的 `nezha-v1.so` 保持同一套约定。

## 导出符号

```c
int StartKomariAgent(char *payload);  // 启动，阻塞
int StopKomariAgent(void);            // 请求停止，返回 0
```

## payload 格式

两种任选其一。

**直传参数**（等价于 install.sh 的 `-e/-t/-i/--month-rotate/--disable-auto-update`）：

```json
{
  "endpoint": "https://komari.fongtw.eu.org",
  "token": "<面板生成的 agent token>",
  "interval": 1,
  "monthRotate": 1,
  "disableAutoUpdate": true,
  "ignoreUnsafeCert": true,
  "disableWebSsh": false
}
```

**配置文件**（字段名与 `komari-agent --config` 的 JSON 完全一致）：

```json
{ "config": "/path/to/komari.json" }
```

## 字段 → 命令行参数对照

| payload 字段 | 上游参数 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `endpoint` | `-e` | — | 面板地址，必填 |
| `token` | `-t` | — | 面板「添加客户端」生成的 token，必填 |
| `interval` | `-i` | 1 | 采集上报间隔（秒） |
| `monthRotate` | `--month-rotate` | 1 | **每月几号**重置流量统计，填 `2` 就是每月 2 号；`0` 关闭 |
| `disableAutoUpdate` | `--disable-auto-update` | `true` | 环境变量 `KOMARI_DISABLE_AUTO_UPDATE`：填 `1` 禁用、`0` 允许 |
| `ignoreUnsafeCert` | `-u` | `true` | 环境变量 `KOMARI_IGNORE_UNSAFE_CERT`：填 `1` 开启、`0` 关闭 |
| `disableWebSsh` | `--disable-web-ssh` | false | 关掉远程终端/RCE 通道 |
| `infoReportInterval` | `--info-report-interval` | 5 | 基础信息上报间隔（分钟） |

> 注意：`infoReportInterval` / `maxRetries` / `reconnectInterval` 在共享库模式下
> 不会有 cobra 的默认值，`main.go` 里的 `applyDefaults()` 负责补齐。缺了它
> `time.NewTicker(0)` 会 panic，直接把宿主进程（sing-box）带走。

## 构建

```bash
cd komari
./build.sh native      # 当前平台，产物 dist/<arch>/komari.so
./build.sh linux       # 交叉编 linux/amd64 + linux/arm64（需要 zig）
./build.sh docker      # 用 golang 镜像编 linux/amd64
```

依赖版本锁的是 commit pseudo-version（上游 tag 没有 `v` 前缀，Go 模块无法直接引用）。

## 分发

运行时**默认从本仓库 Releases 拉取**，用户不需要填写任何地址：

```
https://github.com/jyucoeng/sbx-native/releases/latest/download/komari.so        # amd64
https://github.com/jyucoeng/sbx-native/releases/latest/download/komari-arm64.so  # arm64
```

发布方式二选一：

- 打 tag 后由 [`.github/workflows/komari.yml`](../../.github/workflows/komari.yml) 自动构建并上传为 Release 资产；
- 手动上传已编好的产物（资产名必须与上面一致，否则运行时 404）：

```bash
gh release create komari-v1 \
  dist/amd64/komari.so#komari.so \
  dist/arm64/komari.so#komari-arm64.so
```

`KOMARI_LIB_URL` 仍保留，只用于自建镜像覆盖默认地址，不是必填项。

## 验证

```bash
# 符号
nm -D dist/amd64/komari.so | grep KomariAgent

# 运行（Python ctypes 即可）
python3 - <<'EOF'
import ctypes, json
lib = ctypes.CDLL('./dist/amd64/komari.so')
lib.StartKomariAgent.argtypes = [ctypes.c_char_p]
lib.StartKomariAgent.restype = ctypes.c_int
print(lib.StartKomariAgent(json.dumps({
    "endpoint": "https://komari.fongtw.eu.org",
    "token": "<面板生成的 agent token>",
    "interval": 1, "monthRotate": 1,
}).encode()))
EOF
```

面板上应出现该客户端，且流量统计按 `monthRotate` 指定的日期重置。
