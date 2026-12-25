// sbx_export.go —— 给 nezha v0 agent 加一个 c-shared 导出入口。
//
// 由 build.sh 在构建时复制到上游源码的 cmd/agent/ 目录，与上游同属 package main。
// 上游原 main() 保留但不调用；这里只暴露 sbx-native 约定的两个符号。
//
//	int StartNezhaAgent(char *payload)
//	int StopNezhaAgent()
//
// payload 与 sbx-native 现有 v0 形式一致：
//
//	{"args":["-s","host:5555","-p","secret","--tls","--report-delay","4",
//	         "--skip-conn","--skip-procs","--disable-auto-update"]}
//
// 也接受等效的字段形式：
//
//	{"server":"host:5555","clientSecret":"secret","tls":true,"reportDelay":4,
//	 "disableAutoUpdate":true,"skipConnectionCount":true,"skipProcsCount":true}
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"log"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"

	"github.com/nezhahq/agent/pkg/monitor"
	"github.com/nezhahq/agent/pkg/util"
)

// sbxLogger 实现 service.Logger。上游只在 runService() 里初始化 util.Logger，
// c-shared 直接调 run() 会绕过它，debug 模式下一打日志就 nil 解引用。
type sbxLogger struct{}

func (sbxLogger) Error(v ...interface{}) error   { log.Print(v...); return nil }
func (sbxLogger) Warning(v ...interface{}) error { log.Print(v...); return nil }
func (sbxLogger) Info(v ...interface{}) error    { log.Print(v...); return nil }
func (sbxLogger) Errorf(f string, a ...interface{}) error   { log.Printf(f, a...); return nil }
func (sbxLogger) Warningf(f string, a ...interface{}) error { log.Printf(f, a...); return nil }
func (sbxLogger) Infof(f string, a ...interface{}) error    { log.Printf(f, a...); return nil }

type sbxPayload struct {
	Args                  []string `json:"args"`
	Server                string   `json:"server"`
	ClientSecret          string   `json:"clientSecret"`
	Key                   string   `json:"key"`
	UUID                  string   `json:"uuid"`
	TLS                   *bool    `json:"tls"`
	InsecureTLS           *bool    `json:"insecureTls"`
	ReportDelay           int      `json:"reportDelay"`
	DisableAutoUpdate     *bool    `json:"disableAutoUpdate"`
	SkipConnectionCount   *bool    `json:"skipConnectionCount"`
	SkipProcsCount        *bool    `json:"skipProcsCount"`
	DisableCommandExecute *bool    `json:"disableCommandExecute"`
}

var (
	sbxOnce    sync.Once
	sbxStopped int32
)

// sbxParseArgs 按上游 flag 名解析命令行数组，兼容 sbx-native 的 args 形式。
func sbxParseArgs(args []string) {
	for i := 0; i < len(args); i++ {
		next := func() string {
			if i+1 < len(args) {
				i++
				return args[i]
			}
			return ""
		}
		switch args[i] {
		case "-s", "--server":
			if v := next(); v != "" {
				agentCliParam.Server = v
			}
		case "-p", "--password", "--secret":
			if v := next(); v != "" {
				agentCliParam.ClientSecret = v
			}
		case "--tls":
			agentCliParam.TLS = true
		case "-k", "--insecure", "--insecure-tls":
			agentCliParam.InsecureTLS = true
		case "-d", "--debug":
			agentConfig.Debug = true
		case "--report-delay":
			if v := next(); v != "" {
				if n, err := strconv.Atoi(v); err == nil {
					agentCliParam.ReportDelay = n
				}
			}
		case "--skip-conn":
			agentCliParam.SkipConnectionCount = true
		case "--skip-procs":
			agentCliParam.SkipProcsCount = true
		case "--disable-command-execute":
			agentCliParam.DisableCommandExecute = true
		case "--disable-auto-update":
			agentCliParam.DisableAutoUpdate = true
		case "--disable-force-update":
			agentCliParam.DisableForceUpdate = true
		case "--use-ipv6-countrycode":
			agentCliParam.UseIPv6CountryCode = true
		case "--gpu":
			agentConfig.GPU = true
		case "--temperature":
			agentConfig.Temperature = true
		case "--gitee":
			agentCliParam.UseGiteeToUpgrade = true
		case "-u", "--ip-report-period":
			if v := next(); v != "" {
				if n, err := strconv.Atoi(v); err == nil {
					agentCliParam.IPReportPeriod = uint32(n)
				}
			}
		}
	}
}

// sbxNormalizeServer 把 "https://host:443" / "http://host" 等形态规整成
// 上游 grpc.DialContext 期望的 "host:port"。
func sbxNormalizeServer(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	if i := strings.Index(s, "://"); i >= 0 {
		scheme := strings.ToLower(s[:i])
		s = s[i+3:]
		if idx := strings.IndexAny(s, "/?#"); idx >= 0 {
			s = s[:idx]
		}
		if !strings.Contains(s, ":") {
			if scheme == "http" {
				s += ":80"
			} else {
				s += ":443"
			}
		}
	}
	return s
}

//export StartNezhaAgent
func StartNezhaAgent(payload *C.char) C.int {
	raw := ""
	if payload != nil {
		raw = C.GoString(payload)
	}

	var p sbxPayload
	if raw != "" {
		if err := json.Unmarshal([]byte(raw), &p); err != nil {
			log.Println("nezha-v0 invalid payload:", err)
			return 1
		}
	}

	// 字段形式优先，其次 args；两者可混用（args 后应用，覆盖同名字段）。
	if p.Server != "" {
		agentCliParam.Server = sbxNormalizeServer(p.Server)
		if !strings.HasPrefix(strings.TrimSpace(p.Server), "http://") {
			agentCliParam.TLS = true
		}
	}
	if p.ClientSecret != "" {
		agentCliParam.ClientSecret = p.ClientSecret
	}
	if p.Key != "" {
		agentCliParam.ClientSecret = p.Key
	}
	if p.TLS != nil {
		agentCliParam.TLS = *p.TLS
	}
	if p.InsecureTLS != nil {
		agentCliParam.InsecureTLS = *p.InsecureTLS
	}
	if p.ReportDelay > 0 {
		agentCliParam.ReportDelay = p.ReportDelay
	}
	if p.DisableAutoUpdate != nil {
		agentCliParam.DisableAutoUpdate = *p.DisableAutoUpdate
	}
	if p.SkipConnectionCount != nil {
		agentCliParam.SkipConnectionCount = *p.SkipConnectionCount
	}
	if p.SkipProcsCount != nil {
		agentCliParam.SkipProcsCount = *p.SkipProcsCount
	}
	if p.DisableCommandExecute != nil {
		agentCliParam.DisableCommandExecute = *p.DisableCommandExecute
	}
	if len(p.Args) > 0 {
		sbxParseArgs(p.Args)
	}
	// args 里若带 scheme 同样规整一次
	agentCliParam.Server = sbxNormalizeServer(agentCliParam.Server)

	// 上游 report-delay 合法区间是 1-4，零值会让 reportState 的 ticker 卡住。
	if agentCliParam.ReportDelay < 1 || agentCliParam.ReportDelay > 4 {
		agentCliParam.ReportDelay = 4
	}
	// 共享库场景下 os.Executable() 指向宿主进程（node/python/java），
	// 上游自更新会试图替换那个二进制，必须无条件禁用。
	agentCliParam.DisableAutoUpdate = true
	if agentCliParam.Server == "" {
		agentCliParam.Server = "localhost:5555"
	}
	if agentCliParam.ClientSecret == "" {
		log.Println("nezha-v0: client secret is empty, refusing to start")
		return 1
	}

	// 上游 preRun 会做这些，c-shared 里不经过 cobra，手动补上。
	monitor.Version = version
	if util.Logger == nil {
		util.Logger = sbxLogger{}
	}

	sbxOnce.Do(func() {
		log.Println("nezha-v0 agent starting ->", agentCliParam.Server)
		go run()
	})
	return 0
}

//export StopNezhaAgent
func StopNezhaAgent() C.int {
	atomic.StoreInt32(&sbxStopped, 1)
	return 0
}
