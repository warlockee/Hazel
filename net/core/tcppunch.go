package core

import (
	"context"
	"crypto/tls"
	"errors"
	"math/rand/v2"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"time"

	"golang.org/x/net/http2"
)

// TCP 打洞：设备所在的网络封了 UDP 时用。
// 两边连牵线服务用的都是 TCP，牵线服务看得到各自“外面的地址”。两边再用同一个本地端口同时朝对方的那个地址发起连接：
// 各自的路由器都认为这是自己人发起的连接，于是两个方向的握手包对穿，连成一条。连上之后设备当 TLS 客户端，
// 身份校验和别的路径完全一样；上面跑 HTTP/2，所以一条连接可以并行很多请求，取消一个请求不影响连接。
const alpnPunch = "hazel-h2/1"

// punchTCP 在 d 时间内反复从本地端口 localPort 连 peer，直到连上。
func punchTCP(ctx context.Context, localPort int, peer netip.AddrPort, d time.Duration) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(ctx, d)
	defer cancel()
	var last error = errors.New("超时")
	for ctx.Err() == nil {
		dl := net.Dialer{Timeout: 1500 * time.Millisecond, LocalAddr: &net.TCPAddr{Port: localPort}, Control: reuseControl, KeepAlive: tcpKeepAlive}
		c, err := dl.DialContext(ctx, "tcp4", peer.String())
		if err == nil {
			return c, nil
		}
		last = err
		select {
		case <-ctx.Done():
		case <-time.After(150 * time.Millisecond):
		}
	}
	return nil, last
}

func h2Server() *http2.Server {
	return &http2.Server{MaxConcurrentStreams: 64, MaxUploadBufferPerStream: 4 << 20, MaxUploadBufferPerConnection: 16 << 20, IdleTimeout: 0, ReadIdleTimeout: 10 * time.Second, PingTimeout: 10 * time.Second}
}

// 两步走：先按“对方的端口不会变”直接对穿（plainPunch 这么久）；不行再做 TCP 版的批量探测。
const plainPunch = 1500 * time.Millisecond

// tcpOpenMany 是“会换端口”那一侧的做法：从 n 个不同的本地端口同时连 peer，于是在自己的路由器上占住 n 个外部端口，
// 等对方的批量探测碰上其中一个（碰上时两个方向的握手包对穿，那条连接就建成了）。
// 每条建成的连接交给 accept；它返回 true 就是要这条，其余的全部放弃。
func tcpOpenMany(ctx context.Context, n int, peer netip.AddrPort, d time.Duration, accept func(net.Conn) bool) bool {
	ctx, cancel := context.WithTimeout(ctx, d)
	defer cancel()
	won := make(chan bool, n)
	for i := 0; i < n; i++ {
		go func() {
			dl := net.Dialer{Control: reuseControl, KeepAlive: tcpKeepAlive}
			c, err := dl.DialContext(ctx, "tcp4", peer.String())
			if err != nil {
				won <- false
				return
			}
			if ctx.Err() != nil || !accept(c) {
				c.Close()
				won <- false
				return
			}
			won <- true
		}()
	}
	for i := 0; i < n; i++ {
		if <-won {
			return true
		}
	}
	return false
}

// tcpSpray 是另一侧：从 localPort 出发，朝 ip 的 n 个随机端口发起连接，分批进行。
func tcpSpray(ctx context.Context, localPort int, ip netip.Addr, n int, d time.Duration, accept func(net.Conn) bool) bool {
	ctx, cancel := context.WithTimeout(ctx, d)
	defer cancel()
	perm := rand.Perm(65536 - 1024)
	const batch = 256
	per := d / time.Duration(n/batch+1)
	won := make(chan bool, n)
	sent, done := 0, 0
	for i := 0; i < n && ctx.Err() == nil; i++ {
		port := uint16(1024 + perm[i])
		sent++
		go func() {
			dl := net.Dialer{Timeout: per + time.Second, LocalAddr: &net.TCPAddr{Port: localPort}, Control: reuseControl, KeepAlive: tcpKeepAlive}
			c, err := dl.DialContext(ctx, "tcp4", netip.AddrPortFrom(ip, port).String())
			if err != nil {
				won <- false
				return
			}
			if ctx.Err() != nil || !accept(c) {
				c.Close()
				won <- false
				return
			}
			won <- true
		}()
		if i%batch == batch-1 { // 一批发完歇一下；歇的时候有连上的就立刻收工
			pause := time.After(per)
		wait:
			for {
				select {
				case ok := <-won:
					done++
					if ok {
						return true
					}
				case <-pause:
					break wait
				case <-ctx.Done():
					break wait
				}
			}
		}
	}
	for ; done < sent; done++ {
		if <-won {
			return true
		}
	}
	return false
}

func tlsServerOn(ctx context.Context, raw net.Conn, tlsConf *tls.Config) (*tls.Conn, error) {
	conf := tlsConf.Clone()
	conf.NextProtos = []string{alpnPunch}
	tc := tls.Server(raw, conf)
	hctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	return tc, tc.HandshakeContext(hctx)
}

func serveH2(ctx context.Context, raw net.Conn, tc *tls.Conn, up http.Handler) {
	defer raw.Close()
	stop := context.AfterFunc(ctx, func() { raw.Close() })
	defer stop()
	gone := make(chan struct{})
	defer close(gone)
	go watchRevoked(gone, tc.ConnectionState(), func() { raw.Close() })
	dev, _ := PeerFingerprint(tc.ConnectionState())
	h2Server().ServeConn(plainConn{tc}, &http2.ServeConnOpts{Context: context.WithValue(ctx, deviceKey{}, dev), Handler: up})
}

// servePunchedTCP 是服务器一侧：打洞，握手，然后在这条连接上服务到它断开。
// iAmHard：本机所在的网络会换端口（按 UDP 探测的结论推断 TCP 也一样），决定批量探测时谁开端口、谁探测。
func servePunchedTCP(ctx context.Context, localPort int, peer netip.AddrPort, tlsConf *tls.Config, up http.Handler, iAmHard bool) error {
	plain := plainPunch
	if iAmHard { // 已知本机会换端口：对方按看到的端口来连肯定不中，直接进批量探测
		plain = 0
	}
	if raw, err := punchTCP(ctx, localPort, peer, plain); err == nil {
		tc, err := tlsServerOn(ctx, raw, tlsConf)
		if err != nil {
			raw.Close()
			return err
		}
		serveH2(ctx, raw, tc, up)
		return nil
	}
	accept := func(raw net.Conn) bool {
		tc, err := tlsServerOn(ctx, raw, tlsConf)
		if err != nil {
			return false
		}
		go serveH2(ctx, raw, tc, up)
		return true
	}
	ok := false
	if iAmHard {
		ok = tcpOpenMany(ctx, sprayOpen, peer, sprayTime+4*time.Second, accept)
	} else {
		ok = tcpSpray(ctx, localPort, peer.Addr(), sprayProbes, sprayTime+2*time.Second, accept)
	}
	if !ok {
		return errors.New("直接对穿和批量探测都没有连上")
	}
	return nil
}

// dialPunchedTCP 是设备一侧。peerHard：服务器所在的网络会换端口。
func dialPunchedTCP(ctx context.Context, localPort int, peer netip.AddrPort, tlsConf *tls.Config, peerHard bool) (*Client, string, error) {
	conf := tlsConf.Clone()
	conf.NextProtos = []string{alpnPunch}
	mk := func(raw net.Conn) (*Client, error) {
		tc := tls.Client(raw, conf)
		hctx, cancel := context.WithTimeout(ctx, 6*time.Second)
		err := tc.HandshakeContext(hctx)
		cancel()
		if err != nil {
			return nil, err
		}
		tr := &http2.Transport{ReadIdleTimeout: 5 * time.Second, PingTimeout: 5 * time.Second, DisableCompression: true}
		cc, err := tr.NewClientConn(tc)
		if err != nil {
			return nil, err
		}
		done := make(chan struct{})
		go func() { // 连接断了要让上层知道（好重连）
			t := time.NewTicker(time.Second)
			defer t.Stop()
			for range t.C {
				if st := cc.State(); st.Closed || st.Closing {
					close(done)
					return
				}
			}
		}()
		return &Client{rt: cc, remote: raw.RemoteAddr(), done: done, TCP: true, closer: func() error { return raw.Close() }}, nil
	}
	plain := plainPunch
	if peerHard {
		plain = 0
	}
	if raw, err := punchTCP(ctx, localPort, peer, plain); err == nil {
		c, err := mk(raw)
		if err != nil {
			raw.Close()
			if strings.Contains(err.Error(), ErrWrongServer.Error()) {
				return nil, "", ErrWrongServer
			}
			return nil, "", err
		}
		return c, "tcp-punch", nil
	}
	var mu sync.Mutex
	var got *Client
	accept := func(raw net.Conn) bool {
		c, err := mk(raw)
		if err != nil {
			return false
		}
		mu.Lock()
		defer mu.Unlock()
		if got != nil {
			return false
		}
		got = c
		return true
	}
	ok := false
	if peerHard {
		ok = tcpSpray(ctx, localPort, peer.Addr(), sprayProbes, sprayTime+2*time.Second, accept)
	} else {
		ok = tcpOpenMany(ctx, sprayOpen, peer, sprayTime+4*time.Second, accept)
	}
	if !ok {
		return nil, "", errors.New("TCP 打洞：直接对穿和批量探测都没有连上")
	}
	return got, "tcp-spray", nil
}

var _ http.RoundTripper = (*http2.ClientConn)(nil)
