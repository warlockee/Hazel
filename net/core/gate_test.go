package core

import (
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"testing"
	"time"

	"golang.org/x/net/http2"
)

// 三条路（QUIC、TCP、打洞打通的 TCP）上，Gate 都知道请求是哪台设备发的，也都拦得住。
func TestGateKnowsTheDevice(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	srv, _ := LoadOrCreate(t.TempDir())
	dev, _ := LoadOrCreate(t.TempDir())
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, "ok") }))
	defer up.Close()
	u, _ := url.Parse(up.URL)
	h := &Host{Upstream: u, Gate: func(d string, w http.ResponseWriter, r *http.Request, next http.Handler) {
		w.Header().Set("X-Dev", d)
		if r.URL.Path == "/no" {
			w.WriteHeader(403)
			return
		}
		next.ServeHTTP(w, r)
	}}
	conf := srv.ServerTLS(func(string) bool { return true })
	check := func(how, scheme string, rt http.RoundTripper) {
		t.Helper()
		for p, want := range map[string]int{"/yes": 200, "/no": 403} {
			req, _ := http.NewRequest("GET", scheme+"://hazel"+p, nil)
			resp, err := rt.RoundTrip(req)
			if err != nil {
				t.Fatalf("%s：%v", how, err)
			}
			io.Copy(io.Discard, resp.Body)
			resp.Body.Close()
			if resp.StatusCode != want || resp.Header.Get("X-Dev") != dev.Fingerprint() {
				t.Errorf("%s %s：%d，认出设备=%v", how, p, resp.StatusCode, resp.Header.Get("X-Dev") == dev.Fingerprint())
			}
		}
	}
	dctx, dcancel := context.WithTimeout(ctx, 8*time.Second)
	defer dcancel()

	tr := udp(t)
	go serve(ctx, tr, conf, h.handler(), false)
	c, err := Dial(dctx, udp(t), tr.Conn.LocalAddr(), dev.ClientTLS(srv.Fingerprint()))
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	check("QUIC", "http", c.roundTripper())

	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	go serveTCP(ctx, ln, conf, h.handler())
	c2, err := DialTCP(dctx, netip.MustParseAddrPort(ln.Addr().String()), dev.ClientTLS(srv.Fingerprint()))
	if err != nil {
		t.Fatal(err)
	}
	defer c2.Close()
	check("TCP", "http", c2.roundTripper())

	ln2, _ := net.Listen("tcp", "127.0.0.1:0")
	defer ln2.Close()
	go func() {
		raw, err := ln2.Accept()
		if err != nil {
			return
		}
		if tc, err := tlsServerOn(ctx, raw, conf); err == nil {
			serveH2(ctx, raw, tc, h.handler())
		}
	}()
	cc := dev.ClientTLS(srv.Fingerprint())
	cc.NextProtos = []string{alpnPunch}
	tc, err := tls.Dial("tcp", ln2.Addr().String(), cc)
	if err != nil {
		t.Fatal(err)
	}
	defer tc.Close()
	h2, err := (&http2.Transport{}).NewClientConn(tc)
	if err != nil {
		t.Fatal(err)
	}
	check("TCP 打洞", "https", h2)
}
