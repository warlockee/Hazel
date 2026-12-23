// hazel-net：随 Hazel 服务器一起运行的远程访问组件。
//
// 让配对过的设备在任何网络下直接连到这台服务器（打洞，数据不经过第三方），连进来的请求转给本机的 Hazel 服务。
// 由服务端进程启动：状态以 JSON 行写到标准输出，日志写到标准错误；标准输入关闭（服务端退出）时跟着退出。
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/netip"
	"net/url"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"hazel.direct/hazel-net/web"
	"hazel.direct/net/core"
)

func main() {
	dir := flag.String("dir", "", "保存服务器身份和已配对设备的目录（必填）")
	codes := flag.String("codes", "", "服务端的设备清单 codes.json（必填）：按连接码配对授权")
	upstream := flag.String("upstream", "http://127.0.0.1:8080", "本机 Hazel 服务地址")
	port := flag.Int("port", core.DefaultPort, "监听端口（UDP 和 TCP 同一个）")
	lan := flag.String("lan", "", "JSON 文件：这台服务器在局域网里的 IP 列表（容器里看不到宿主机地址时由服务端写入）")
	noMap := flag.Bool("no-map", false, "不向路由器申请端口映射")
	broker := flag.String("broker", core.DefaultBroker, "牵线服务地址")
	brokerFP := flag.String("broker-fp", core.DefaultBrokerFP, "牵线服务指纹")
	stun := flag.String("stun", core.DefaultStun, "探测服务器，逗号分隔")
	webFile := flag.String("web", "", "JSON 文件：分享链接的密钥（服务端写入）；空 = 不接浏览器")
	child := flag.Bool("child", false, "标准输入关闭时退出")
	flag.Parse()
	log.SetFlags(0)
	log.SetPrefix("[net] ")
	if *dir == "" || *codes == "" {
		log.Fatal("需要 --dir 和 --codes")
	}
	up, err := url.Parse(*upstream)
	if err != nil {
		log.Fatal(err)
	}
	id, err := core.LoadOrCreate(*dir)
	if err != nil {
		log.Fatal(err)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if *child {
		go func() {
			io.Copy(io.Discard, os.Stdin)
			stop()
		}()
	}
	var out sync.Mutex
	emit := func(st core.HostStatus) {
		b, _ := json.Marshal(st)
		out.Lock()
		fmt.Println(string(b))
		out.Unlock()
	}
	emit(core.HostStatus{FP: id.Fingerprint(), Port: *port})
	az := &core.Authz{CodesFile: *codes, StateDir: *dir, ServerFP: id.Fingerprint()}
	h := &core.Host{
		ID: id, Broker: core.BrokerAddr{Addr: *broker, FP: *brokerFP}, Upstream: up,
		Allow: az.Allowed, Pair: az.Pair,
		Listen: fmt.Sprintf(":%d", *port), TCP: fmt.Sprintf(":%d", *port),
		Stun: *stun, Map: !*noMap, Logf: log.Printf, OnStatus: emit,
	}
	if *lan != "" {
		h.Extra = lanFile(*lan)
	}
	if *webFile != "" {
		ac := &access{file: *webFile, az: az}
		ws := &web.Server{FP: id.Fingerprint(), Upstream: up, Lookup: ac.lookup, GuestBps: ac.guestBps, Logf: log.Printf}
		h.Web = ws
		newGuests(*dir, ac, ws).join(ctx, h)
	}
	if err := h.Run(ctx); err != nil {
		log.Fatal(err)
	}
}

// lanFile 读服务端写的局域网地址列表；2 秒内不重复读盘。
func lanFile(path string) func() []netip.Addr {
	var mu sync.Mutex
	var at time.Time
	var cur []netip.Addr
	return func() []netip.Addr {
		mu.Lock()
		defer mu.Unlock()
		if time.Since(at) < 2*time.Second {
			return cur
		}
		at, cur = time.Now(), nil
		b, err := os.ReadFile(path)
		if err != nil {
			return nil
		}
		var ips []string
		if json.Unmarshal(b, &ips) != nil {
			return nil
		}
		for _, s := range ips {
			if ip, err := netip.ParseAddr(s); err == nil && len(cur) < 8 {
				cur = append(cur, ip.Unmap())
			}
		}
		return cur
	}
}
