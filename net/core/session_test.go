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
	"os"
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

// QUIC 完全不通（服务器不给 UDP 候选）时，TCP 退路要能用，而且同样校验双方身份、同样支持取消。
func TestTCPFallback(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	mk := func() *core.Identity {
		id, err := core.LoadOrCreate(t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		return id
	}
	bid, srv, dev, stranger := mk(), mk(), mk(), mk()
	gone := make(chan struct{}, 4)
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/slow" {
			w.WriteHeader(200)
			w.(http.Flusher).Flush()
			<-r.Context().Done()
			gone <- struct{}{}
			return
		}
		fmt.Fprint(w, "ok")
	}))
	defer up.Close()
	upURL, _ := url.Parse(up.URL)
	bln, _ := net.Listen("tcp", "127.0.0.1:0")
	go broker.New().Serve(ctx, bln, bid)
	ba := core.BrokerAddr{Addr: bln.Addr().String(), FP: bid.Fingerprint()}
	tln, _ := net.Listen("tcp", "127.0.0.1:0")
	go core.ServeTCP(ctx, tln, srv.ServerTLS(func(d string) bool { return d == dev.Fingerprint() }), upURL)
	tcpAddr := netip.MustParseAddrPort(tln.Addr().String())
	online := make(chan bool, 2)
	go core.Announce(ctx, ba, srv, func(d string, c []netip.AddrPort) ([]netip.AddrPort, bool) {
		return []netip.AddrPort{netip.MustParseAddrPort("127.0.0.1:9")}, true // UDP 候选是死的
	}, func(on bool) {
		if on {
			online <- true
		}
	}, func() []netip.AddrPort { return []netip.AddrPort{tcpAddr} })
	<-online

	tun := &core.Tunnel{ID: dev, Broker: ba, ServerFP: srv.Fingerprint()}
	port, _ := tun.Start()
	defer tun.Close()
	t0 := time.Now()
	resp, err := http.Get(fmt.Sprintf("http://127.0.0.1:%d/x", port))
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	st := tun.Status()
	if string(b) != "ok" || st.Via != "tcp" {
		t.Fatalf("应经 TCP 退路连上：%q %+v", b, st)
	}
	t.Logf("TCP 退路接管用时 %v（其中先让 QUIC 试 1.2 秒）", time.Since(t0).Round(time.Millisecond))

	// 取消要传到上游
	rctx, rcancel := context.WithCancel(ctx)
	req, _ := http.NewRequestWithContext(rctx, "GET", fmt.Sprintf("http://127.0.0.1:%d/slow", port), nil)
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	rcancel()
	resp.Body.Close()
	select {
	case <-gone:
	case <-time.After(3 * time.Second):
		t.Fatal("取消没有传到上游")
	}

	// 陌生设备：握手就被拒
	bad := &core.Tunnel{ID: stranger, Broker: ba, ServerFP: srv.Fingerprint(), ForceTCP: true}
	bp, _ := bad.Start()
	defer bad.Close()
	resp, err = http.Get(fmt.Sprintf("http://127.0.0.1:%d/x", bp))
	if err != nil {
		t.Fatal(err)
	}
	b, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode == 200 {
		t.Fatalf("陌生设备不应连上：%q", b)
	}
}

// 配对时牵线服务可用；之后牵线服务没了（比如只剩 VPN / 局域网这条路），凭记下的地址仍然要能连上。
func TestConnectsWithoutBrokerUsingKnownAddrs(t *testing.T) {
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
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, "ok") }))
	defer up.Close()
	upURL, _ := url.Parse(up.URL)
	bctx, bcancel := context.WithCancel(ctx)
	bln, _ := net.Listen("tcp", "127.0.0.1:0")
	go broker.New().Serve(bctx, bln, bid)
	ba := core.BrokerAddr{Addr: bln.Addr().String(), FP: bid.Fingerprint()}
	ep, err := core.NewEndpoint(ctx, "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go core.Serve(ctx, ep.Tr, srv.ServerTLS(func(d string) bool { return d == dev.Fingerprint() }), upURL)
	online := make(chan bool, 4)
	go core.Announce(ctx, ba, srv, func(d string, c []netip.AddrPort) ([]netip.AddrPort, bool) {
		return []netip.AddrPort{netip.MustParseAddrPort(fmt.Sprintf("127.0.0.1:%d", ep.LocalPort()))}, true
	}, func(on bool) {
		if on {
			online <- true
		}
	})
	<-online
	dir := t.TempDir()
	get := func(tun *core.Tunnel) (int, core.TunnelStatus) {
		port, _ := tun.Start()
		defer tun.Close()
		resp, err := http.Get(fmt.Sprintf("http://127.0.0.1:%d/x", port))
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode, tun.Status()
	}
	if code, st := get(&core.Tunnel{ID: dev, Broker: ba, ServerFP: srv.Fingerprint(), Dir: dir}); code != 200 {
		t.Fatalf("第一次应经牵线连上 %+v", st)
	}
	bcancel() // 牵线服务消失
	bln.Close()
	time.Sleep(100 * time.Millisecond)
	t0 := time.Now()
	code, st := get(&core.Tunnel{ID: dev, Broker: ba, ServerFP: srv.Fingerprint(), Dir: dir})
	if code != 200 || !st.Connected {
		t.Fatalf("没有牵线服务时应凭记下的地址连上 %d %+v", code, st)
	}
	t.Logf("没有牵线服务：%v 连上", time.Since(t0).Round(time.Millisecond))
	// 没记过地址的设备：连不上，而且要报错而不是卡死
	if code, _ := get(&core.Tunnel{ID: dev, Broker: ba, ServerFP: srv.Fingerprint(), Dir: t.TempDir()}); code == 200 {
		t.Fatal("没有牵线、也没记过地址，不该连上")
	}
}

// 配对授权：没有连接码的设备连不上、也问不到地址；有码的设备配对一次后凭密钥就能连；吊销连接码后立刻失效。
func TestPairingWithAccessCode(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	mk := func() *core.Identity {
		id, err := core.LoadOrCreate(t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		return id
	}
	bid, srv, dev, stranger := mk(), mk(), mk(), mk()
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, "ok") }))
	defer up.Close()
	upURL, _ := url.Parse(up.URL)
	bln, _ := net.Listen("tcp", "127.0.0.1:0")
	go broker.New().Serve(ctx, bln, bid)
	ba := core.BrokerAddr{Addr: bln.Addr().String(), FP: bid.Fingerprint()}

	sdir := t.TempDir()
	codes := sdir + "/codes.json"
	write := func(revoked bool) {
		os.WriteFile(codes, []byte(fmt.Sprintf(`{"codes":[{"code":"ABCD2345WXYZ","name":"手机","revoked":%v}]}`, revoked)), 0o600)
		os.Chtimes(codes, time.Now(), time.Now().Add(time.Duration(time.Now().UnixNano()%1000)*time.Second))
	}
	write(false)
	az := &core.Authz{CodesFile: codes, StateDir: sdir, ServerFP: srv.Fingerprint()}
	h := &core.Host{ID: srv, Broker: ba, Upstream: upURL, Allow: az.Allowed, Pair: az.Pair, Listen: "127.0.0.1:0", Logf: t.Logf}
	go h.Run(ctx)
	time.Sleep(300 * time.Millisecond)

	try := func(id *core.Identity, dir, code string) int {
		tun := &core.Tunnel{ID: id, Broker: ba, ServerFP: srv.Fingerprint(), Dir: dir, NoReport: true}
		port, _ := tun.Start()
		defer tun.Close()
		if code != "" {
			tun.SetCode(code)
		}
		resp, err := http.Get(fmt.Sprintf("http://127.0.0.1:%d/x", port))
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	ddir := t.TempDir()
	if c := try(stranger, t.TempDir(), ""); c == 200 {
		t.Fatal("没有连接码的设备不该连上")
	}
	if c := try(stranger, t.TempDir(), "AAAA-BBBB-CCCC"); c == 200 {
		t.Fatal("连接码不对不该连上")
	}
	if c := try(dev, ddir, "abcd-2345-wxyz"); c != 200 { // 大小写、横线不敏感
		t.Fatalf("带正确连接码应配对成功，得到 %d", c)
	}
	os.Remove(ddir + "/pair-" + srv.Fingerprint())
	if c := try(dev, ddir, ""); c != 200 {
		t.Fatalf("配对过的设备之后不带码也应能连，得到 %d", c)
	}
	// 留一条连着的通道，吊销后它应在几秒内被服务器断开
	live := &core.Tunnel{ID: dev, Broker: ba, ServerFP: srv.Fingerprint(), Dir: ddir, NoReport: true}
	lp, _ := live.Start()
	defer live.Close()
	if resp, err := http.Get(fmt.Sprintf("http://127.0.0.1:%d/x", lp)); err != nil || resp.StatusCode != 200 {
		t.Fatal("连着的通道应可用")
	}
	write(true) // 管理员吊销
	time.Sleep(8 * time.Second)
	if st := live.Status(); st.Connected {
		t.Fatalf("吊销后已有的连接应被断开 %+v", st)
	}
	if c := try(dev, ddir, ""); c == 200 {
		t.Fatal("连接码吊销后不该再连上（记下的地址也不行）")
	}
}
