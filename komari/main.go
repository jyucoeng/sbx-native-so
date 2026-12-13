// komari.so —— komari-agent 的 c-shared 封装，供 sbx-native 在进程内加载。
//
// 导出符号（与 nezha 的 v1.so 保持同一约定）：
//
//	int StartKomariAgent(char *payload)   阻塞运行，直到进程退出
//	int StopKomariAgent()                 请求停止
//
// payload 是一个 JSON 对象，两种形式二选一：
//
//	1) 直接传参数（等价于命令行 -e/-t/-i/--month-rotate/--disable-auto-update）：
//	   {"endpoint":"https://komari.example.com","token":"xxxx","interval":1,
//	    "monthRotate":1,"disableAutoUpdate":true,"ignoreUnsafeCert":true}
//
//	2) 传配置文件路径（字段名与 komari-agent 自身 --config 的 JSON 完全一致）：
//	   {"config":"/path/to/komari.json"}
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"bytes"
	"encoding/json"
	"io"
	"log"
	"os"
	"sync"
	"sync/atomic"

	pkg_flags "github.com/komari-monitor/komari-agent/cmd/flags"
	"github.com/komari-monitor/komari-agent/monitoring/netstatic"
	monitoring "github.com/komari-monitor/komari-agent/monitoring/unit"
	"github.com/komari-monitor/komari-agent/server"
	"github.com/komari-monitor/komari-agent/update"
)

// agentPayload 是 StartKomariAgent 接受的 JSON 结构。
type agentPayload struct {
	Config             string  `json:"config"`
	Endpoint           string  `json:"endpoint"`
	Token              string  `json:"token"`
	Interval           float64 `json:"interval"`
	MonthRotate        int     `json:"monthRotate"`
	DisableAutoUpdate  *bool   `json:"disableAutoUpdate"`
	IgnoreUnsafeCert   *bool   `json:"ignoreUnsafeCert"`
	DisableWebSsh      *bool   `json:"disableWebSsh"`
	DisableCompression *bool   `json:"disableCompression"`
	InfoReportInterval int     `json:"infoReportInterval"`
}

// filterWriter 丢掉容器里必然失败的 ICMP ping 刷屏日志：
// 没有 NET_RAW 权限时 komari 的 server/task.go 每轮都会 log.Printf 一条
// "Ping task N failed: listen ip4:icmp : socket: operation not permitted"。
type filterWriter struct{ w io.Writer }

func (f filterWriter) Write(p []byte) (int, error) {
	if bytes.Contains(p, []byte("Ping task")) {
		return len(p), nil
	}
	// 上游启动时会打 "Komari Agent <ver>"，这里替换成缩写
	if bytes.Contains(p, []byte("Komari Agent")) {
		p = bytes.ReplaceAll(p, []byte("Komari Agent"), []byte("ko agent"))
	}
	return f.w.Write(p)
}

var (
	startOnce sync.Once
	stopped   int32
)

// applyPayload 把 payload 写进上游的全局配置 GlobalConfig。
func applyPayload(raw string) error {
	cfg := pkg_flags.GlobalConfig

	var p agentPayload
	if err := json.Unmarshal([]byte(raw), &p); err != nil {
		return err
	}

	// 配置文件模式：字段定义直接复用上游 Config 结构。
	if p.Config != "" {
		data, err := os.ReadFile(p.Config)
		if err != nil {
			return err
		}
		return json.Unmarshal(data, cfg)
	}

	cfg.Endpoint = p.Endpoint
	cfg.Token = p.Token
	if p.Interval > 0 {
		cfg.Interval = p.Interval
	}
	cfg.MonthRotate = p.MonthRotate
	if p.DisableAutoUpdate != nil {
		cfg.DisableAutoUpdate = *p.DisableAutoUpdate
	}
	if p.IgnoreUnsafeCert != nil {
		cfg.IgnoreUnsafeCert = *p.IgnoreUnsafeCert
	}
	if p.DisableWebSsh != nil {
		cfg.DisableWebSsh = *p.DisableWebSsh
	}
	if p.DisableCompression != nil {
		cfg.DisableCompression = *p.DisableCompression
	}
	if p.InfoReportInterval > 0 {
		cfg.InfoReportInterval = p.InfoReportInterval
	}
	return nil
}

// applyDefaults 补齐上游 cobra flag 注册时的默认值。
// GlobalConfig 是零值起步（我们没有 cobra 解析），而 server 包会直接拿它去
// time.NewTicker(...)，像 InfoReportInterval=0 会 panic 掉整个宿主进程。
func applyDefaults(cfg *pkg_flags.Config) {
	if cfg.Interval <= 0 {
		cfg.Interval = 3
	}
	if cfg.MaxRetries <= 0 {
		cfg.MaxRetries = 3
	}
	if cfg.ReconnectInterval <= 0 {
		cfg.ReconnectInterval = 5
	}
	if cfg.InfoReportInterval <= 0 {
		cfg.InfoReportInterval = 5
	}
}

// run 复刻上游 cmd/root.go 的主循环，但去掉 cobra / 信号 / 进程退出逻辑。
func run() {
	cfg := pkg_flags.GlobalConfig
	applyDefaults(cfg)

	// 流量按月重置统计（--month-rotate），需要 netstatic 落地，失败只记日志。
	if cfg.MonthRotate != 0 {
		if err := netstatic.StartOrContinue(); err != nil {
			log.Println("Failed to start netstatic monitoring:", err)
		}
		if nics, err := monitoring.InterfaceList(); err != nil {
			log.Println("Failed to get interface list for netstatic:", err)
		} else if err := netstatic.SetNewConfig(netstatic.NetStaticConfig{Nics: nics}); err != nil {
			log.Println("Failed to set netstatic config:", err)
		}
	}

	log.Println("ko agent", update.CurrentVersion, "->", cfg.Endpoint)

	// 基础信息（CPU/内存/磁盘/IP/版本）后台周期上报。
	go server.DoUploadBasicInfoWorks()

	for {
		if atomic.LoadInt32(&stopped) == 1 {
			log.Println("komari-agent stopping")
			return
		}
		server.UpdateBasicInfo()
		// 第三个参数是「需要重启进程」的回调（上游用于自动更新）。
		// 共享库不能杀掉宿主进程，这里只记录，由外层重启容器解决问题。
		server.EstablishWebSocketConnection(func() {
			log.Println("komari-agent requested a process restart; ignoring inside shared library")
		})
	}
}

//export StartKomariAgent
func StartKomariAgent(payload *C.char) C.int {
	log.SetOutput(filterWriter{w: os.Stderr})
	raw := ""
	if payload != nil {
		raw = C.GoString(payload) // 必须在当前线程立即转成 Go string
	}
	if err := applyPayload(raw); err != nil {
		log.Println("komari-agent invalid payload:", err)
		return 1
	}

	startOnce.Do(func() {
		go run()
	})
	return 0
}

//export StopKomariAgent
func StopKomariAgent() C.int {
	atomic.StoreInt32(&stopped, 1)
	// netstatic 的落盘协程需要显式收尾；websocket 主循环在下一轮检查 stopped 后退出。
	netstatic.Stop()
	return 0
}

func main() {}
