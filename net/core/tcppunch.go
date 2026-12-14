package core

import (
	"context"
	"crypto/tls"
	"errors"
	"net"
	"net/http"
	"net/netip"
	"net/url"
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
		dl := net.Dialer{Timeout: 1500 * time.Millisecond, LocalAddr: &net.TCPAddr{Port: localPort}, Control: reuseControl, KeepAlive: 15 * time.Second}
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

// servePunchedTCP 是服务器一侧：打洞，握手，然后在这条连接上服务到它断开。
func servePunchedTCP(ctx context.Context, localPort int, peer netip.AddrPort, tlsConf *tls.Config, upstream *url.URL) error {
	raw, err := punchTCP(ctx, localPort, peer, 8*time.Second)
	if err != nil {
		return err
	}
	defer raw.Close()
	conf := tlsConf.Clone()
	conf.NextProtos = []string{alpnPunch}
	tc := tls.Server(raw, conf)
	hctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	err = tc.HandshakeContext(hctx)
	cancel()
	if err != nil {
		return err
	}
	stop := context.AfterFunc(ctx, func() { raw.Close() })
	defer stop()
	h2Server().ServeConn(plainConn{tc}, &http2.ServeConnOpts{Context: ctx, Handler: upstreamProxy(upstream)})
	return nil
}

// dialPunchedTCP 是设备一侧。
func dialPunchedTCP(ctx context.Context, localPort int, peer netip.AddrPort, tlsConf *tls.Config) (*Client, error) {
	raw, err := punchTCP(ctx, localPort, peer, 8*time.Second)
	if err != nil {
		return nil, err
	}
	conf := tlsConf.Clone()
	conf.NextProtos = []string{alpnPunch}
	tc := tls.Client(raw, conf)
	hctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	err = tc.HandshakeContext(hctx)
	cancel()
	if err != nil {
		raw.Close()
		return nil, err
	}
	tr := &http2.Transport{ReadIdleTimeout: 5 * time.Second, PingTimeout: 5 * time.Second, DisableCompression: true}
	cc, err := tr.NewClientConn(tc)
	if err != nil {
		raw.Close()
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
	return &Client{rt: cc, remote: net.TCPAddrFromAddrPort(peer), done: done, TCP: true,
		closer: func() error { return raw.Close() }}, nil
}

var _ http.RoundTripper = (*http2.ClientConn)(nil)
