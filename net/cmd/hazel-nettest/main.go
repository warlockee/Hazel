// hazel-nettest：远程访问原型的命令行工具。
//
//	serve  在服务器上跑：接受远程连接，转给本机的 Hazel 服务
//	proxy  在客户端跑：连到服务器，在本机开一个 http 入口
//	id     显示本机身份指纹
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"time"

	"hazel.direct/net/core"
)

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "用法: hazel-nettest serve|proxy|id [参数]")
		os.Exit(2)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	fs := flag.NewFlagSet(os.Args[1], flag.ExitOnError)
	dir := fs.String("dir", "./hazel-id", "身份密钥目录")
	listen := fs.String("listen", "", "serve: UDP 监听地址（默认 :17681）；proxy: 本机 http 地址（默认 127.0.0.1:18080）")
	upstream := fs.String("upstream", "http://127.0.0.1:17680", "serve: 本机 Hazel 服务地址")
	allow := fs.String("allow", "", "serve: 允许的设备指纹，逗号分隔；any = 不限（仅测试）")
	server := fs.String("server", "", "proxy: 服务器候选地址，逗号分隔")
	fp := fs.String("fp", "", "proxy: 服务器指纹")
	stun := fs.String("stun", "", "同一端口上做一次 STUN 探测，例如 stun.cloudflare.com:3478")
	stunOut := fs.String("stun-out", "", "把 STUN 得到的外部地址写进这个文件")
	punchFile := fs.String("punch-file", "", "serve: 从这个文件读对端地址并朝它打洞（原型里代替牵线服务）")
	wait := fs.Int("wait", 20, "proxy: 最多等多少秒")
	fs.Parse(os.Args[2:])

	id, err := core.LoadOrCreate(*dir)
	must(err)

	switch os.Args[1] {
	case "id":
		fmt.Println(id.Fingerprint())

	case "serve":
		if *listen == "" {
			*listen = ":17681"
		}
		ep, err := core.NewEndpoint(ctx, *listen)
		must(err)
		if d, ok := strings.CutPrefix(*upstream, "dir:"); ok { // 测试用：直接把一个目录当上游
			ln, err := net.Listen("tcp", "127.0.0.1:0")
			must(err)
			go http.Serve(ln, http.FileServer(http.Dir(d)))
			*upstream = "http://" + ln.Addr().String()
		}
		up, err := url.Parse(*upstream)
		must(err)
		allowed := map[string]bool{}
		for _, f := range strings.Split(*allow, ",") {
			if f != "" {
				allowed[f] = true
			}
		}
		log.Printf("服务器指纹 %s", id.Fingerprint())
		log.Printf("监听 udp :%d → %s", ep.LocalPort(), up)
		if *stun != "" { // 定期探测：既得到外部地址，也让 NAT 上的映射保持不过期
			go func() {
				for ctx.Err() == nil {
					if ap, ok := probe(ctx, ep, *stun); ok && *stunOut != "" {
						os.WriteFile(*stunOut, []byte(ap.String()), 0o600)
					}
					sleep(ctx, 15*time.Second)
				}
			}()
		}
		if *punchFile != "" { // 原型里用文件代替牵线服务：文件里出现对端地址就朝它打洞
			go func() {
				done := map[string]bool{}
				for ctx.Err() == nil {
					b, _ := os.ReadFile(*punchFile)
					for _, f := range strings.Fields(string(b)) {
						if ap, err := netip.ParseAddrPort(f); err == nil && !done[f] {
							done[f] = true
							log.Printf("朝对端打洞（端口 %d）", ap.Port())
							go ep.Punch(ctx, []netip.AddrPort{ap}, 60*time.Second)
						}
					}
					sleep(ctx, 200*time.Millisecond)
				}
			}()
		}
		go func() {
			for ap := range ep.Seen() {
				log.Printf("收到对端打洞包，来源端口 %d", ap.Port())
			}
		}()
		must(core.Serve(ctx, ep.Tr, id.ServerTLS(func(d string) bool { return allowed["any"] || allowed[d] }), up))

	case "proxy":
		if *listen == "" {
			*listen = "127.0.0.1:18080"
		}
		if *server == "" || *fp == "" {
			log.Fatal("proxy 需要 --server 和 --fp")
		}
		ep, err := core.NewEndpoint(ctx, ":0")
		must(err)
		if *stun != "" {
			if ap, ok := probe(ctx, ep, *stun); ok && *stunOut != "" {
				os.WriteFile(*stunOut, []byte(ap.String()), 0o600)
			}
		}
		var cands []netip.AddrPort
		for _, f := range strings.Split(*server, ",") {
			ua, err := net.ResolveUDPAddr("udp", f)
			must(err)
			ap := ua.AddrPort()
			cands = append(cands, netip.AddrPortFrom(ap.Addr().Unmap(), ap.Port()))
		}
		r, err := ep.DialRace(ctx, cands, id, *fp, time.Duration(*wait)*time.Second)
		if err != nil {
			log.Fatalf("连接失败: %v", err)
		}
		c := r.Client
		log.Printf("已连接：方式=%s 对端端口=%d 用时=%d ms", r.Via, r.Winner.Port(), r.Elapsed.Milliseconds())
		srv := &http.Server{Addr: *listen, Handler: c.Handler("")}
		go func() {
			select {
			case <-ctx.Done():
			case <-c.Done():
				log.Print("连接断开")
			}
			srv.Close()
		}()
		log.Printf("本机入口 http://%s", *listen)
		if err := srv.ListenAndServe(); err != http.ErrServerClosed {
			log.Fatal(err)
		}
		c.Close()
	default:
		log.Fatalf("未知命令 %s", os.Args[1])
	}
}

func sleep(ctx context.Context, d time.Duration) {
	select {
	case <-time.After(d):
	case <-ctx.Done():
	}
}

func probe(ctx context.Context, ep *core.Endpoint, stun string) (netip.AddrPort, bool) {
	sa, err := net.ResolveUDPAddr("udp4", stun)
	if err != nil {
		log.Printf("STUN: %v", err)
		return netip.AddrPort{}, false
	}
	ap, err := ep.Reflexive(ctx, sa)
	if err != nil {
		log.Printf("STUN: %v", err)
		return netip.AddrPort{}, false
	}
	log.Printf("STUN: 外部端口 %d，本地端口 %d，端口保持=%v", ap.Port(), ep.LocalPort(), int(ap.Port()) == ep.LocalPort())
	return ap, true
}

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}
