// sbx_export.go —— cloudflared 的 c-shared 导出层。
//
// 上游没有 c-shared 支持，这里用同包注入的方式复用官方 CLI：
// 复制 main() 里的 app 构造，再把 args 交给 runApp（即 app.Run）。
// 与 nezha 系列的做法一致，不改上游任何一行。
//
// 导出符号与 sbx-native 约定一致：
//
//	int StartCloudflared(char *payload)
//	int StopCloudflared()
//
// payload：{"args":["tunnel","--edge-ip-version","auto","--no-autoupdate",
//                   "--protocol","http2","--url","http://localhost:8001"]}
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"fmt"
	"log"
	"os"
	"sync"
	"time"

	"github.com/urfave/cli/v2"

	"github.com/cloudflare/cloudflared/cmd/cloudflared/access"
	"github.com/cloudflare/cloudflared/cmd/cloudflared/cliutil"
	"github.com/cloudflare/cloudflared/cmd/cloudflared/management"
	"github.com/cloudflare/cloudflared/cmd/cloudflared/tail"
	"github.com/cloudflare/cloudflared/cmd/cloudflared/tunnel"
	"github.com/cloudflare/cloudflared/cmd/cloudflared/updater"
	"github.com/cloudflare/cloudflared/token"
	"github.com/cloudflare/cloudflared/tracing"
)

type sbxPayload struct {
	Args []string `json:"args"`
}

var (
	sbxCfOnce     sync.Once
	sbxCfShutdown = make(chan struct{})
)

// sbxBuildApp 复刻上游 main() 里的 app 构造（未导出，只能同包复制）。
func sbxBuildApp() *cli.App {
	cli.VersionFlag = &cli.BoolFlag{
		Name:    "version",
		Aliases: []string{"v", "V"},
		Usage:   versionText,
	}

	app := &cli.App{}
	app.Name = "cloudflared"
	app.Usage = "Cloudflare's command-line tool and agent"
	app.UsageText = "cloudflared [global options] [command] [command options]"
	app.Copyright = fmt.Sprintf("(c) %d Cloudflare Inc.", time.Now().Year())
	app.Version = fmt.Sprintf("%s (built %s)", Version, BuildTime)
	app.Flags = flags()
	app.Action = action(sbxCfShutdown)
	app.Commands = commands(cli.ShowVersion)
	return app
}

//export StartCloudflared
func StartCloudflared(payload *C.char) C.int {
	raw := ""
	if payload != nil {
		raw = C.GoString(payload)
	}

	var cfg sbxPayload
	if raw != "" {
		if err := json.Unmarshal([]byte(raw), &cfg); err != nil {
			log.Println("cloudflared invalid payload:", err)
			return 1
		}
	}
	if len(cfg.Args) == 0 {
		log.Println("cloudflared: args is required")
		return 1
	}

	// 与上游 main() 一致：QUIC ECN 在部分环境有兼容问题，先关掉
	os.Setenv("QUIC_GO_DISABLE_ECN", "1")
	bInfo := cliutil.GetBuildInfo(BuildType, Version)

	app := sbxBuildApp()

	// 上游 main() 里的各类 Init 必须执行，否则 tunnel / access 子命令不可用
	tunnel.Init(bInfo, sbxCfShutdown)
	access.Init(sbxCfShutdown, Version)
	updater.Init(bInfo)
	tracing.Init(Version)
	token.Init(Version)
	tail.Init(bInfo)
	management.Init(bInfo)

	// 交给官方 CLI 解析，等同于在命令行里执行 cloudflared <args>
	os.Args = append([]string{"cloudflared"}, cfg.Args...)
	log.Println("cloudflared starting:", cfg.Args)

	sbxCfOnce.Do(func() {
		go runApp(app, sbxCfShutdown)
	})
	return 0
}

//export StopCloudflared
func StopCloudflared() C.int {
	select {
	case <-sbxCfShutdown:
	default:
		close(sbxCfShutdown)
	}
	return 0
}
