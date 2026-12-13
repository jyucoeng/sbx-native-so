// sbx_export.go —— sing-box 的 c-shared 导出层。
//
// 上游 sing-box 没有 c-shared 支持（`cshared` 只是私有构建标签），
// 这里用官方公开 API 自己套一层：
//
//	include.Context(ctx) —— 注册全部协议（inbound/outbound/dns/service）
//	box.New(box.Options{...}) —— 建实例
//	instance.Start() —— 启动（非阻塞）
//
// 导出符号与 sbx-native 约定一致：
//
//	int StartSingBox(char *payload)
//	int StopSingBox()
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/json"
	"log"
	"os"
	"sync"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
)

type sbxPayload struct {
	Config       string `json:"config"`
	WorkingDir   string `json:"workingDir"`
	DisableColor bool   `json:"disableColor"`
}

var (
	sbxMu       sync.Mutex
	sbxInstance *box.Box
)

//export StartSingBox
func StartSingBox(payload *C.char) C.int {
	raw := ""
	if payload != nil {
		raw = C.GoString(payload)
	}

	var cfg sbxPayload
	if raw != "" {
		if err := json.Unmarshal([]byte(raw), &cfg); err != nil {
			log.Println("sing-box invalid payload:", err)
			return 1
		}
	}
	if cfg.Config == "" {
		log.Println("sing-box: config path is required")
		return 1
	}
	if cfg.WorkingDir != "" {
		if err := os.Chdir(cfg.WorkingDir); err != nil {
			log.Println("sing-box chdir failed:", err)
			return 1
		}
	}

	content, err := os.ReadFile(cfg.Config)
	if err != nil {
		log.Println("sing-box read config failed:", err)
		return 1
	}

	ctx := include.Context(context.Background())
	var options option.Options
	if err = options.UnmarshalJSONContext(ctx, content); err != nil {
		log.Println("sing-box parse config failed:", err)
		return 1
	}
	if cfg.DisableColor {
		if options.Log == nil {
			options.Log = &option.LogOptions{}
		}
		options.Log.DisableColor = true
	}

	sbxMu.Lock()
	defer sbxMu.Unlock()
	if sbxInstance != nil {
		log.Println("sing-box already running")
		return 0
	}

	instance, err := box.New(box.Options{
		Context: ctx,
		Options: options,
	})
	if err != nil {
		log.Println("sing-box create instance failed:", err)
		return 1
	}
	if err = instance.Start(); err != nil {
		log.Println("sing-box start failed:", err)
		return 1
	}
	sbxInstance = instance
	log.Println("sing-box started")
	return 0
}

//export StopSingBox
func StopSingBox() C.int {
	sbxMu.Lock()
	defer sbxMu.Unlock()
	if sbxInstance != nil {
		_ = sbxInstance.Close()
		sbxInstance = nil
		log.Println("sing-box stopped")
	}
	return 0
}

