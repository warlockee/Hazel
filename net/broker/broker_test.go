package broker

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"testing"
	"time"

	"hazel.direct/net/core"
)

func ident(t *testing.T) *core.Identity {
	id, err := core.LoadOrCreate(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return id
}

func TestBrokerIntroducesOnlyAuthorizedDevices(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	bid, srv, dev, stranger := ident(t), ident(t), ident(t), ident(t)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go New().Serve(ctx, ln, bid)
	ba := core.BrokerAddr{Addr: ln.Addr().String(), FP: bid.Fingerprint()}
	srvCand := netip.MustParseAddrPort("203.0.113.7:17681")
	devCand := netip.MustParseAddrPort("198.51.100.9:40000")
	gotDev := make(chan []netip.AddrPort, 1)
	online := make(chan bool, 4)
	go core.Announce(ctx, ba, srv, func(d string, c []netip.AddrPort) ([]netip.AddrPort, bool) {
		if d != dev.Fingerprint() {
			return nil, false
		}
		gotDev <- c
		return []netip.AddrPort{srvCand}, true
	}, func(on bool) { online <- on })
	select {
	case <-online:
	case <-time.After(3 * time.Second):
		t.Fatal("服务器没连上牵线服务")
	}
	t0 := time.Now()
	got, err := core.Lookup(ctx, ba, dev, srv.Fingerprint(), []netip.AddrPort{devCand})
	if err != nil || len(got) != 1 || got[0] != srvCand {
		t.Fatalf("已授权设备应拿到地址: %v %v", got, err)
	}
	t.Logf("一次牵线用时 %d ms", time.Since(t0).Milliseconds())
	if c := <-gotDev; len(c) != 1 || c[0] != devCand {
		t.Fatalf("服务器应收到设备的候选地址: %v", c)
	}
	if _, err := core.Lookup(ctx, ba, stranger, srv.Fingerprint(), nil); !errors.Is(err, core.ErrDenied) {
		t.Fatalf("陌生设备应被拒绝且拿不到地址，得到 %v", err)
	}
	if _, err := core.Lookup(ctx, ba, dev, stranger.Fingerprint(), nil); !errors.Is(err, core.ErrOffline) {
		t.Fatalf("不在线的服务器应报离线，得到 %v", err)
	}
	if _, err := core.Lookup(ctx, core.BrokerAddr{Addr: ba.Addr, FP: stranger.Fingerprint()}, dev, srv.Fingerprint(), nil); err == nil {
		t.Fatal("牵线服务指纹不符必须拒绝")
	}
}
