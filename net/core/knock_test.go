package core

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"testing"
	"time"
)

func TestKnockIsStun(t *testing.T) {
	q := knockPing()
	if ping, ok := isKnock(q); !ok || !ping || len(q) != 20 || binary.BigEndian.Uint16(q) != 1 {
		t.Fatal("敲门要是标准的 STUN 请求")
	}
	from := netip.MustParseAddrPort("203.0.113.7:4321")
	a := StunReply(q, from)
	if ping, ok := isKnock(a); !ok || ping {
		t.Fatal("应答也认得")
	}
	if got, ok := parseStun(a); !ok || got != from {
		t.Fatal("应答里带着看到的地址", got)
	}
	q[8] = 'x' // 浏览器来的 STUN 不是我们的
	if _, ok := isKnock(q); ok {
		t.Fatal("别人的不能认成我们的")
	}
}

// 照着国内量到的样子造一段路：一条流的头五个包里没有 STUN，之后就整条掐断。连上、传 8 MB、歇一会儿再传，都要通
func TestThroughPickyMiddlebox(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.ServeContent(w, r, "a", time.Time{}, bytes.NewReader(bytes.Repeat([]byte("0123456789abcdef"), 1<<19)))
	}))
	defer up.Close()
	u, _ := url.Parse(up.URL)
	srv, dev := knockID(t), knockID(t)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	ep, err := NewEndpoint(ctx, "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go Serve(ctx, ep.Tr, srv.ServerTLS(func(d string) bool { return d == dev.Fingerprint() }), u)
	mid, _ := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	back, _ := net.DialUDP("udp", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: ep.LocalPort()})
	defer mid.Close()
	defer back.Close()
	mid.SetReadBuffer(4 << 20)
	back.SetReadBuffer(4 << 20)
	peer, cut := make(chan *net.UDPAddr, 1), 0
	go func() {
		b, n, stun := make([]byte, 2048), 0, false
		for {
			k, from, err := mid.ReadFromUDP(b)
			if err != nil {
				return
			}
			if n == 0 {
				peer <- from
			}
			if n++; k >= 20 && binary.BigEndian.Uint32(b[4:]) == stunMagic && n <= 5 {
				stun = true
			}
			if n > 5 && !stun {
				cut++
				continue
			}
			back.Write(b[:k])
		}
	}()
	go func() {
		to, b := <-peer, make([]byte, 2048)
		for {
			k, err := back.Read(b)
			if err != nil {
				return
			}
			mid.WriteToUDP(b[:k], to)
		}
	}()
	tun := &Tunnel{ID: dev, ServerFP: srv.Fingerprint(), Broker: BrokerAddr{Addr: "127.0.0.1:9", FP: srv.Fingerprint()}, NoReport: true, Dir: t.TempDir()}
	defer tun.Close()
	tun.AddKnown(mid.LocalAddr().(*net.UDPAddr).AddrPort())
	s := httptest.NewServer(tun)
	defer s.Close()
	for i := range 2 {
		r, err := http.Get(s.URL + "/a")
		if err != nil {
			t.Fatal(err)
		}
		n, _ := io.Copy(io.Discard, r.Body)
		if r.StatusCode != 200 || n != 8<<20 {
			t.Fatalf("第 %d 次：%d，%d 字节，掐了 %d 个包", i+1, r.StatusCode, n, cut)
		}
		time.Sleep(300 * time.Millisecond)
	}
}

func knockID(t *testing.T) *Identity {
	id, err := LoadOrCreate(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return id
}
