// sbx_export.go —— 给 nezha v1/v2 agent 加 c-shared 导出入口。
//
// 由 build.sh 复制到上游源码的 cmd/agent/ 目录，与上游同属 package main。
// 上游原 main()（urfave/cli）保留但不调用，这里只暴露 sbx-native 约定的两个符号：
//
//	int StartNezhaAgent(char *payload)
//	int StopNezhaAgent()
//
// payload 与 sbx-native 现有 v1 形式一致：
//
//	{"config": "/path/to/config.yml"}
//
// 也接受字段形式（不给 config 时直接填内存配置）：
//
//	{"server":"panel:8008","clientSecret":"xxx","tls":true,"insecureTls":true,
//	 "disableAutoUpdate":true,"disableCommandExecute":false}
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"log"
	"sync"
	"sync/atomic"

	"github.com/nezhahq/agent/model"
	"github.com/nezhahq/agent/pkg/logger"
)

type sbxPayload struct {
	Config                string `json:"config"`
	Server                string `json:"server"`
	ClientSecret          string `json:"clientSecret"`
	UUID                  string `json:"uuid"`
	TLS                   *bool  `json:"tls"`
	InsecureTLS           *bool  `json:"insecureTls"`
	DisableCommandExecute *bool  `json:"disableCommandExecute"`
	SkipConnectionCount   *bool  `json:"skipConnectionCount"`
	SkipProcsCount        *bool  `json:"skipProcsCount"`
}

var (
	sbxOnce    sync.Once
	sbxStopped int32
)

// sbxApplyFields 把 payload 里的显式字段覆盖到 agentConfig 上。
func sbxApplyFields(p *sbxPayload) {
	if p.Server != "" {
		agentConfig.Server = p.Server
	}
	if p.ClientSecret != "" {
		agentConfig.ClientSecret = p.ClientSecret
	}
	if p.UUID != "" {
		agentConfig.UUID = p.UUID
	}
	if p.TLS != nil {
		agentConfig.TLS = *p.TLS
	}
	if p.InsecureTLS != nil {
		agentConfig.InsecureTLS = *p.InsecureTLS
	}
	if p.DisableCommandExecute != nil {
		agentConfig.DisableCommandExecute = *p.DisableCommandExecute
	}
	if p.SkipConnectionCount != nil {
		agentConfig.SkipConnectionCount = *p.SkipConnectionCount
	}
	if p.SkipProcsCount != nil {
		agentConfig.SkipProcsCount = *p.SkipProcsCount
	}
}

//export StartNezhaAgent
func StartNezhaAgent(payload *C.char) C.int {
	// 运行期不输出 agent 日志（连接/上报/任务全部静默），只留下面一行启动提示
	logger.SetEnable(false)
	raw := ""
	if payload != nil {
		raw = C.GoString(payload)
	}

	var p sbxPayload
	if raw != "" {
		if err := json.Unmarshal([]byte(raw), &p); err != nil {
			log.Println("nz-v1 invalid payload:", err)
			return 1
		}
	}

	if p.Config != "" {
		// 主路径：与上游 `--config` 完全一致
		if err := preRun(p.Config); err != nil {
			log.Println("nz-v1 preRun failed:", err)
			return 1
		}
	} else {
		// 字段路径：不读文件，但必须补上 preRun 里的初始化
		setEnv()
		agentConfig = model.AgentConfig{}
	}
	sbxApplyFields(&p)

	// 共享库场景下 os.Executable() 指向宿主进程（node/python/java），
	// 上游自更新会试图替换那个二进制，必须无条件禁用。
	agentConfig.DisableAutoUpdate = true
	if agentConfig.Server == "" || agentConfig.ClientSecret == "" {
		log.Println("nz-v1: server / client_secret is empty, refusing to start")
		return 1
	}
	publishRuntimeConfig(agentConfig)

	sbxOnce.Do(func() {
		log.Println("nz-v1 agent starting ->", agentConfig.Server)
		go run()
	})
	return 0
}

//export StopNezhaAgent
func StopNezhaAgent() C.int {
	atomic.StoreInt32(&sbxStopped, 1)
	return 0
}
