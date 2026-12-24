package core

import (
	"bytes"
	"context"
	"crypto/rand"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"testing"
	"time"
)

func TestMaskRoundTrip(t *testing.T) {
	for n := 1; n < 1500; n += 37 {
		b := make([]byte, n)
		rand.Read(b)
		p := maskTo(make([]byte, 2048), b, uint64(n)*7919)
		if looksQUIC(p) || bytes.Contains(p, b) && n > 8 {
			t.Fatal("还看得出原来的样子")
		}
		if got, ok := unmask(append([]byte(nil), p...)); !ok || !bytes.Equal(got, b) {
			t.Fatalf("%d 字节拆不回来", n)
		}
		p[len(p)-1]++
		if _, ok := unmask(p[:len(p)-1]); ok {
			t.Fatal("截断的不该认")
		}
	}
	dtls := append([]byte{0x17, 0xfe, 0xfd, 0, 1, 0, 0, 0, 0, 0, 9, 0, 40}, make([]byte, 40)...)
	if _, ok := unmask(dtls); ok {
		t.Fatal("浏览器来的真 DTLS 包不是我们的")
	}
}

// 换了外形的连接和原来的在服务器同一个端口上都能用；路上掐断一切 QUIC 时，换了外形的照样通
func TestMaskedDial(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.ServeContent(w, r, "a", time.Time{}, bytes.NewReader(bytes.Repeat([]byte("0123456789abcdef"), 1<<19)))
	}))
	defer up.Close()
	u, _ := url.Parse(up.URL)
	srv, dev := maskID(t), maskID(t)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	ep, err := NewEndpoint(ctx, "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	conf := srv.ServerTLS(func(d string) bool { return d == dev.Fingerprint() })
	h := &Host{Upstream: u}
	go serve(ctx, ep.Masked(), conf, h.handler(), false)
	go serve(ctx, ep.Tr, conf, h.handler(), false)
	// 中间人：看见长得像 QUIC 的就扔
	mid, _ := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	back, _ := net.DialUDP("udp", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: ep.LocalPort()})
	defer mid.Close()
	defer back.Close()
	peer := make(chan *net.UDPAddr, 1)
	go func() {
		b, known := make([]byte, 2048), false
		for {
			n, from, err := mid.ReadFromUDP(b)
			if err != nil {
				return
			}
			if !known {
				known = true
				peer <- from
			}
			if !looksQUIC(b[:n]) {
				back.Write(b[:n])
			}
		}
	}()
	go func() {
		to := <-peer
		b := make([]byte, 2048)
		for {
			n, err := back.Read(b)
			if err != nil {
				return
			}
			if !looksQUIC(b[:n]) {
				mid.WriteToUDP(b[:n], to)
			}
		}
	}()
	get := func(c *Client) string {
		s := httptest.NewServer(c.HandlerOnError("", func() {}))
		defer s.Close()
		r, err := http.Get(s.URL)
		if err != nil {
			return err.Error()
		}
		n, _ := io.Copy(io.Discard, r.Body)
		return fmt.Sprint(r.StatusCode, n)
	}
	at := func(p int) netip.AddrPort { return netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(p)) }
	for _, c := range []struct {
		name   string
		masked bool
		port   int
		ok     bool
	}{{"原来的", false, ep.LocalPort(), true}, {"换外形", true, ep.LocalPort(), true}, {"掐 QUIC、换外形", true, mid.LocalAddr().(*net.UDPAddr).Port, true}} {
		var e *Endpoint
		if c.masked {
			e, _ = NewMaskedEndpoint(ctx)
		} else {
			e, _ = NewEndpoint(ctx, "127.0.0.1:0")
		}
		r, err := e.DialRace(ctx, []netip.AddrPort{at(c.port)}, dev, srv.Fingerprint(), 4*time.Second)
		if (err == nil) != c.ok {
			t.Fatalf("%s：%v", c.name, err)
		}
		if got := get(r.Client); got != "200 8388608" {
			t.Fatalf("%s：%s", c.name, got)
		}
		r.Client.Close()
		e.Close()
	}
}

func BenchmarkMask(b *testing.B) {
	in, out := make([]byte, 1280), make([]byte, 2048)
	b.SetBytes(1280)
	for i := range b.N {
		maskTo(out, in, uint64(i))
	}
}

func maskID(t *testing.T) *Identity {
	id, err := LoadOrCreate(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return id
}
