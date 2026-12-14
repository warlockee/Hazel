package core

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"testing"
	"time"
)

// 本机入口的监听被收走（手机后台久了会这样）：在同一个端口上自己重开。
func TestLoopbackEntryReopensOnSamePort(t *testing.T) {
	id, err := LoadOrCreate(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	tun := &Tunnel{ID: id, Broker: BrokerAddr{Addr: "127.0.0.1:9", FP: id.Fingerprint()}, ServerFP: id.Fingerprint(), NoReport: true}
	port, err := tun.Start()
	if err != nil {
		t.Fatal(err)
	}
	defer tun.Close()
	reach := func() bool {
		c := http.Client{Timeout: 2 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
		resp, err := c.Get(fmt.Sprintf("http://127.0.0.1:%d/x", port))
		if err != nil {
			return false
		}
		resp.Body.Close()
		return true // 连不上服务器会回 502，但入口本身是通的
	}
	if !reach() {
		t.Fatal("入口应可达")
	}
	for i := 0; i < 3; i++ {
		tun.mu.Lock()
		tun.ln.Close() // 相当于系统把端口收走
		tun.mu.Unlock()
		ok := false
		for j := 0; j < 30 && !ok; j++ {
			time.Sleep(50 * time.Millisecond)
			ok = reach()
		}
		if !ok {
			t.Fatalf("第 %d 次：入口没有在原端口上重开", i+1)
		}
	}
	tun.Revive() // 入口好好的：不应该动它
	if !reach() {
		t.Fatal("Revive 之后入口应仍可达")
	}
	tun.Close()
	time.Sleep(300 * time.Millisecond)
	if reach() {
		t.Fatal("Close 之后入口不应再重开")
	}
}

// 没有请求的时候不留着连接（不让手机为保活包一直醒着）；再来请求自动重连。
func TestIdleConnectionIsClosedAndReopened(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	srv, _ := LoadOrCreate(t.TempDir())
	dev, _ := LoadOrCreate(t.TempDir())
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, "ok") }))
	defer up.Close()
	upURL, _ := url.Parse(up.URL)
	ep, err := NewEndpoint(ctx, "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go Serve(ctx, ep.Tr, srv.ServerTLS(func(string) bool { return true }), upURL)
	tun := &Tunnel{ID: dev, Broker: BrokerAddr{Addr: "127.0.0.1:9", FP: srv.Fingerprint()}, ServerFP: srv.Fingerprint(), Dir: t.TempDir(), NoReport: true, IdleClose: 600 * time.Millisecond}
	port, _ := tun.Start()
	defer tun.Close()
	tun.AddKnown(netip.MustParseAddrPort(fmt.Sprintf("127.0.0.1:%d", ep.LocalPort())))
	get := func() int {
		resp, err := http.Get(fmt.Sprintf("http://127.0.0.1:%d/x", port))
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	if get() != 200 || !tun.Status().Connected {
		t.Fatal("应连上")
	}
	time.Sleep(300 * time.Millisecond)
	if get() != 200 || tun.Status().Connects != 1 {
		t.Fatal("还在用的连接不该断")
	}
	time.Sleep(1500 * time.Millisecond)
	if st := tun.Status(); st.Connected {
		t.Fatalf("闲置后应断开 %+v", st)
	}
	if get() != 200 || tun.Status().Connects != 2 {
		t.Fatalf("再来请求应自动重连 %+v", tun.Status())
	}
}
