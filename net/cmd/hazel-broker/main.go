// hazel-broker：牵线服务。只转交地址，不碰媒体数据，不落盘任何用户信息。
package main

import (
	"context"
	"flag"
	"log"
	"net"
	"os"
	"os/signal"
	"syscall"
	"time"

	"hazel.direct/net/broker"
	"hazel.direct/net/core"
)

func main() {
	dir := flag.String("dir", "./broker-id", "身份密钥目录")
	listen := flag.String("listen", ":443", "TCP 监听地址")
	flag.Parse()
	id, err := core.LoadOrCreate(*dir)
	if err != nil {
		log.Fatal(err)
	}
	ln, err := net.Listen("tcp", *listen)
	if err != nil {
		log.Fatal(err)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	log.Printf("牵线服务指纹 %s，监听 %s", id.Fingerprint(), ln.Addr())
	b := broker.New()
	go b.LogStats(ctx, 10*time.Minute)
	if err := b.Serve(ctx, ln, id); err != nil {
		log.Fatal(err)
	}
}
