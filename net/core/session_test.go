package core_test

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"strings"
	"testing"
	"time"

	"hazel.direct/net/broker"
	"hazel.direct/net/core"
)

// 整条链路：设备 → 本机入口 → 牵线 → QUIC → 服务器 → 上游。上游看到的请求头决定它把请求当成局域网还是远程。
func TestTunnelEndToEndAndReconnect(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	mk := func() *core.Identity {
		id, err := core.LoadOrCreate(t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		return id
	}
	bid, srv, dev := mk(), mk(), mk()
	var sawHost, sawXFF, sawSpoof string
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		sawHost, sawXFF, sawSpoof = r.Host, r.Header.Get("X-Forwarded-For"), r.Header.Get("Cf-Connecting-Ip")
		fmt.Fprintf(w, "http://%s/play", r.Host)
	}))
	defer up.Close()
	upURL, _ := url.Parse(up.URL)

	bln, _ := net.Listen("tcp", "127.0.0.1:0")
	go broker.New().Serve(ctx, bln, bid)
	ba := core.BrokerAddr{Addr: bln.Addr().String(), FP: bid.Fingerprint()}

	startServer := func() (context.CancelFunc, *core.Endpoint) {
		sctx, scancel := context.WithCancel(ctx)
		ep, err := core.NewEndpoint(sctx, "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		go core.Serve(sctx, ep.Tr, srv.ServerTLS(func(d string) bool { return d == dev.Fingerprint() }), upURL)
		online := make(chan bool, 2)
		go core.Announce(sctx, ba, srv, func(d string, c []netip.AddrPort) ([]netip.AddrPort, bool) {
			if d != dev.Fingerprint() {
				return nil, false
			}
			return []netip.AddrPort{netip.MustParseAddrPort(fmt.Sprintf("127.0.0.1:%d", ep.LocalPort()))}, true
		}, func(on bool) {
			if on {
				online <- true
			}
		})
		select {
		case <-online:
		case <-time.After(3 * time.Second):
			t.Fatal("服务器没连上牵线服务")
		}
		return func() { scancel(); ep.Close() }, ep
	}
	stop, _ := startServer()

	tun := &core.Tunnel{ID: dev, Broker: ba, ServerFP: srv.Fingerprint()}
	port, err := tun.Start()
	if err != nil {
		t.Fatal(err)
	}
	defer tun.Close()
	base := fmt.Sprintf("http://127.0.0.1:%d", port)
	get := func() (int, string) {
		req, _ := http.NewRequest("GET", base+"/x", nil)
		req.Header.Set("X-Forwarded-For", "192.168.1.5") // 设备伪造“我在局域网”
		req.Header.Set("Cf-Connecting-Ip", "192.168.1.6")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		b, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, string(b)
	}
	code, body := get()
	if code != 200 || body != base+"/play" {
		t.Fatalf("上游应按设备看到的本机地址拼链接：%d %q", code, body)
	}
	if sawHost != fmt.Sprintf("127.0.0.1:%d", port) {
		t.Fatalf("Host 应原样到达上游，得到 %q", sawHost)
	}
	if sawXFF == "" || strings.Contains(sawXFF, "192.168.1.5") || sawSpoof != "" {
		t.Fatalf("来源头必须由服务器一侧填写、伪造的要丢掉：XFF=%q CF=%q", sawXFF, sawSpoof)
	}
	if st := tun.Status(); !st.Connected || st.Connects != 1 {
		t.Fatalf("状态不对 %+v", st)
	}

	// 服务器重启（换了端口）：下一个请求应自动重连
	stop()
	time.Sleep(300 * time.Millisecond)
	stop2, _ := startServer()
	defer stop2()
	deadline := time.Now().Add(15 * time.Second)
	for {
		code, _ = get()
		if code == 200 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("重连失败，最后状态 %+v", tun.Status())
		}
		time.Sleep(200 * time.Millisecond)
	}
	if st := tun.Status(); st.Connects < 2 {
		t.Fatalf("应记录到重连 %+v", st)
	}
}
