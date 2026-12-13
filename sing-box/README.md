# sbx.so —— sing-box 的 c-shared 构建

给 sbx-native 提供**可自编**的 sing-box 共享库，替代来源不明的上游 `sbx.so`。

## 为什么需要自己编

上游 sing-box 没有 c-shared 支持：`go version -m` 里那串 `-tags=...,cshared` 是**私有构建标签**，
官方仓库里没有对应实现（官方 build.yml 里搜到的只是 `xcshareddata`）。所以分发站上那个
`sbx.so` 没有可对照的公开源码。

这里用 sing-box 的公开 API 套一层，逻辑只有三行：

```go
ctx := include.Context(context.Background())                 // 注册全部协议
instance, err := box.New(box.Options{Context: ctx, Options: o})
err = instance.Start()                                       // 非阻塞
```

## 版本

按 `singbox-tools/sb.sh` 里的 `sb_ver` 锁定：**1.13.14**（该脚本下载的同款）。
换版本：

```bash
SING_BOX_VERSION=v1.13.16 ./build.sh linux
```

## 导出符号

```c
int StartSingBox(char *payload);  // 启动，立即返回
int StopSingBox(void);            // instance.Close()
```

## payload

```json
{ "config": "/path/config.json", "workingDir": ".", "disableColor": true }
```

与上游约定一致：`config` 是 sing-box 的 JSON 配置路径，`workingDir` 会先 `chdir`。

## 构建

```bash
cd so/sing-box
./build.sh            # 当前平台
./build.sh linux      # linux/amd64（原生）+ arm64（需 gcc-aarch64-linux-gnu）
```

功能 tag 默认 `with_quic,with_utls,with_wireguard`（对应 HY2/TUIC、Reality、WireGuard）。
需要 TUN 入站时再加 `with_gvisor`：

```bash
SING_BOX_TAGS=with_quic,with_utls,with_wireguard,with_gvisor ./build.sh linux
```

产物：`dist/<arch>/sbx.so`。

## 验证

```bash
nm -D dist/amd64/sbx.so | grep SingBox
# 实际起一个 socks 入站，确认端口可连
```
