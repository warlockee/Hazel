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
	wait := fs.Int("wait", 20, "proxy: 最多等多少秒")
	brokerAddr := fs.String("broker", "", "牵线服务地址 host:port")
	brokerFP := fs.String("broker-fp", "", "牵线服务指纹")
	tcpListen := fs.String("tcp", "", "serve: TCP 退路的监听地址，例如 :17681")
	doMap := fs.Bool("map", false, "serve: 向路由器申请端口映射（NAT-PMP / UPnP）并定期续期")
	forceTCP := fs.Bool("force-tcp", false, "tunnel: 不试 QUIC，只走 TCP 退路")
	codesFile := fs.String("codes", "", "serve: 服务端的设备清单 codes.json；给了就按连接码配对授权（代替 --allow）")
	code := fs.String("code", "", "tunnel: 设备连接码（第一次连、需要配对时给）")
	hint := fs.String("hint", "", "tunnel: 已知的服务器地址 ip:port，逗号分隔（相当于邀请里带来的地址）")
	share := fs.String("share", "", "tunnel: 以访客身份打开一条分享链接（# 后面那 26 位），代替 --fp 和 --code")
	web := fs.String("web", "https://signal.hazel.direct/web", "tunnel: 配合 --share，牵线服务收网页请求的地址")
	fallback := fs.String("fallback", "", "tunnel: 兜底网址（直连没通时经它转发）")
	once := fs.Bool("once", false, "proxy: 连上后打印耗时就退出")
	fs.Parse(os.Args[2:])

	id, err := core.LoadOrCreate(*dir)
	must(err)

	switch os.Args[1] {
	case "id":
		fmt.Println(id.Fingerprint())

	case "tunnel": // 和 App 用的是同一段代码：开本机入口，发一个请求触发连接，打印结果
		var at []netip.AddrPort
		if *share != "" {
			*fp, at, err = openShare(*web, *share, id)
			if err != nil {
				log.Fatalf("分享打不开：%v", err)
			}
		}
		t := &core.Tunnel{ID: id, Broker: core.BrokerAddr{Addr: *brokerAddr, FP: *brokerFP}, ServerFP: *fp, Stun: *stun, ForceTCP: *forceTCP, Dir: *dir}
		port, err := t.Start()
		must(err)
		if *code != "" {
			t.SetCode(*code)
		}
		if len(at) > 0 {
			t.AddKnown(at...)
		}
		for _, a := range strings.Split(*hint, ",") {
			if ap, err := netip.ParseAddrPort(a); err == nil {
				t.AddKnown(ap)
			}
		}
		if *fallback != "" {
			must(t.SetFallback(*fallback))
		}
		if *listen != "" { // 固定端口方便脚本用
			ln, err := net.Listen("tcp", *listen)
			must(err)
			go http.Serve(ln, t)
		}
		resp, err := http.Get(fmt.Sprintf("http://127.0.0.1:%d/", port))
		if err == nil {
			resp.Body.Close()
		}
		st := t.Status()
		log.Printf("通道：已连接=%v 方式=%s 路径=%s 本机网络=%s 服务器网络=%s 候选=%d 总计=%d ms（探测 %d，牵线 %d）%s", st.Connected, st.Via, st.Path, st.NAT, st.PeerNAT, st.Cands, st.ConnectMs, st.StunMs, st.LookupMs, st.Err)
		if *once || !st.Connected {
			return
		}
		<-ctx.Done()

	case "serve":
		if *listen == "" {
			*listen = ":17681"
		}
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
		h := &core.Host{
			ID: id, Broker: core.BrokerAddr{Addr: *brokerAddr, FP: *brokerFP}, Upstream: up,
			Allow:  func(d string) bool { return allowed["any"] || allowed[d] },
			Listen: *listen, TCP: *tcpListen, Stun: *stun, Map: *doMap, Logf: log.Printf,
		}
		if *codesFile != "" {
			az := &core.Authz{CodesFile: *codesFile, StateDir: *dir, ServerFP: id.Fingerprint()}
			h.Allow, h.Pair = az.Allowed, az.Pair
		}
		must(h.Run(ctx))

	case "stun": // 最小的探测服务器：告诉来问的人“我看到你的地址是什么”
		if *listen == "" {
			*listen = ":3478"
		}
		pc, err := net.ListenPacket("udp", *listen)
		must(err)
		log.Printf("探测服务器监听 %s", *listen)
		buf := make([]byte, 1500)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			if r := core.StunReply(buf[:n], from.(*net.UDPAddr).AddrPort()); r != nil {
				pc.WriteTo(r, from)
			}
		}

	case "proxy":
		if *listen == "" {
			*listen = "127.0.0.1:18080"
		}
		if (*server == "" && *brokerAddr == "") || *fp == "" {
			log.Fatal("proxy 需要 --fp，以及 --server 或 --broker")
		}
		t0 := time.Now()
		ep, err := core.NewEndpoint(ctx, ":0")
		must(err)
		var mine []netip.AddrPort
		var stunMs, lookupMs int64
		if *stun != "" {
			if ap, ok := probe(ctx, ep, *stun); ok {
				mine = append(mine, ap)
				if *stunOut != "" {
					os.WriteFile(*stunOut, []byte(ap.String()), 0o600)
				}
			}
			stunMs = time.Since(t0).Milliseconds()
		}
		var cands []netip.AddrPort
		if *brokerAddr != "" {
			t1 := time.Now()
			cands, err = core.Lookup(ctx, core.BrokerAddr{Addr: *brokerAddr, FP: *brokerFP}, id, *fp, mine)
			if err != nil {
				log.Fatalf("连接失败: 牵线: %v", err)
			}
			lookupMs = time.Since(t1).Milliseconds()
		} else {
			for _, f := range strings.Split(*server, ",") {
				ua, err := net.ResolveUDPAddr("udp", f)
				must(err)
				ap := ua.AddrPort()
				cands = append(cands, netip.AddrPortFrom(ap.Addr().Unmap(), ap.Port()))
			}
		}
		r, err := ep.DialRace(ctx, cands, id, *fp, time.Duration(*wait)*time.Second)
		if err != nil {
			log.Fatalf("连接失败: %v", err)
		}
		c := r.Client
		log.Printf("已连接：方式=%s 对端端口=%d 候选=%d 握手=%d ms（探测 %d ms，牵线 %d ms，总计 %d ms）",
			r.Via, r.Winner.Port(), len(cands), r.Elapsed.Milliseconds(), stunMs, lookupMs, time.Since(t0).Milliseconds())
		if *once {
			c.Close()
			return
		}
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

func probeQuiet(ctx context.Context, ep *core.Endpoint, stun string) (netip.AddrPort, bool) {
	sa, err := net.ResolveUDPAddr("udp4", stun)
	if err != nil {
		return netip.AddrPort{}, false
	}
	ap, err := ep.Reflexive(ctx, sa)
	return ap, err == nil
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
