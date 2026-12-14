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
	"net/url"
	"os"
	"os/signal"
	"strings"
	"time"

	"github.com/quic-go/quic-go"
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
	server := fs.String("server", "", "proxy: 服务器地址 host:port")
	fp := fs.String("fp", "", "proxy: 服务器指纹")
	stun := fs.String("stun", "", "同一端口上做一次 STUN 探测，例如 stun.cloudflare.com:3478")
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
		tr := transport(*listen)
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
		log.Printf("监听 udp %s → %s", tr.Conn.LocalAddr(), up)
		if *stun != "" {
			go probe(ctx, tr, *stun)
		}
		must(core.Serve(ctx, tr, id.ServerTLS(func(d string) bool { return allowed["any"] || allowed[d] }), up))

	case "proxy":
		if *listen == "" {
			*listen = "127.0.0.1:18080"
		}
		if *server == "" || *fp == "" {
			log.Fatal("proxy 需要 --server 和 --fp")
		}
		tr := transport(":0")
		if *stun != "" {
			probe(ctx, tr, *stun)
		}
		addr, err := net.ResolveUDPAddr("udp", *server)
		must(err)
		t0 := time.Now()
		c, err := core.Dial(ctx, tr, addr, id.ClientTLS(*fp))
		must(err)
		log.Printf("设备指纹 %s", id.Fingerprint())
		log.Printf("已连接 %s，握手 %d ms", c.RemoteAddr(), time.Since(t0).Milliseconds())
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

func transport(addr string) *quic.Transport {
	ua, err := net.ResolveUDPAddr("udp", addr)
	must(err)
	pc, err := net.ListenUDP("udp", ua)
	must(err)
	return &quic.Transport{Conn: pc}
}

func probe(ctx context.Context, tr *quic.Transport, stun string) {
	sa, err := net.ResolveUDPAddr("udp4", stun)
	if err != nil {
		log.Printf("STUN: %v", err)
		return
	}
	ap, err := core.Reflexive(ctx, tr, sa)
	if err != nil {
		log.Printf("STUN: %v", err)
		return
	}
	lp := tr.Conn.LocalAddr().(*net.UDPAddr).Port
	log.Printf("STUN: 外部端口 %d，本地端口 %d，端口保持=%v（地址不打印）", ap.Port(), lp, int(ap.Port()) == lp)
}

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}
