package core

import (
	"context"
	"crypto/tls"
	"errors"
	"net"
	"net/http"
	"net/http/httputil"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"time"

	"hazel.direct/net/core/quic"
)

// quicConf：窗口按高码率视频放大（默认窗口在高延迟链路上会限速）。
func quicConf() *quic.Config {
	return &quic.Config{
		HandshakeIdleTimeout: 8 * time.Second,
		// 不用 QUIC 自带的保活：每隔几秒一个包，手机在后台也停不下来。保活和“路径还通不通”由设备一侧
		// 按使用情况自己探（见 session.go 的 watch）：用着的时候探得勤，安静下来就疏，久了干脆断开。
		// 服务器一侧从不主动发包。
		MaxIdleTimeout:             60 * time.Second,
		InitialStreamReceiveWindow: 2 << 20,
		MaxStreamReceiveWindow:     8 << 20,
		// 整条连接的窗口要远大于单条流的：播放器缓冲够了就停下不读（暂停着的、预加载的下一部），
		// 停着的每条流都占着自己那一整份窗口。连接窗口只有两三条流那么大时会被它们占满，
		// 新请求（跳转）一个字节也收不到，要等旧的断开。这个窗口只在读得动时才会自己长，所以一开始就给足
		InitialConnectionReceiveWindow: 96 << 20,
		MaxConnectionReceiveWindow:     128 << 20,
		MaxIncomingStreams:             256,
	}
}

// streamConn 把一条 QUIC 流包成 net.Conn：一条流 = 一条 HTTP/1.1 连接。
// Close 同时取消读方向，对端因此立刻停止发送（拖动时丢弃旧请求靠这个）。
type streamConn struct {
	*quic.Stream
	dev           string // 对端设备指纹（只有服务器一侧填）
	local, remote net.Addr
	once          sync.Once
}

func (c *streamConn) Close() error {
	c.once.Do(func() {
		c.Stream.CancelRead(0)
		c.Stream.Close()
	})
	return nil
}
func (c *streamConn) device() string       { return c.dev }
func (c *streamConn) LocalAddr() net.Addr  { return c.local }
func (c *streamConn) RemoteAddr() net.Addr { return c.remote }

// ---------- 服务器端 ----------

// streamListener 把所有连接上收到的流汇成一个 net.Listener，交给标准 http.Server。
type streamListener struct {
	ch   chan net.Conn
	done chan struct{}
	addr net.Addr
}

func (l *streamListener) Accept() (net.Conn, error) {
	select {
	case c := <-l.ch:
		return c, nil
	case <-l.done:
		return nil, net.ErrClosed
	}
}
func (l *streamListener) Close() error   { return nil }
func (l *streamListener) Addr() net.Addr { return l.addr }

// upstreamProxy 把通道里来的请求转给本机的 Hazel 服务。
func upstreamProxy(upstream *url.URL) *httputil.ReverseProxy {
	rp := &httputil.ReverseProxy{
		// Rewrite 模式会先丢掉对端自带的 X-Forwarded-* / Forwarded 头，再由我们按真实来源填写：
		// 上游据此知道这是远程请求（否则回环地址来的请求会被当成局域网内的访问）。
		Rewrite: func(r *httputil.ProxyRequest) {
			r.SetURL(upstream)
			r.Out.Host = r.In.Host // 上游按 Host 拼播放地址，要保持设备那边看到的本机地址
			for _, h := range []string{"Cf-Connecting-Ip", "X-Real-Ip", "True-Client-Ip"} {
				r.Out.Header.Del(h)
			}
			r.SetXForwarded()
			r.Out.Header.Set("X-Forwarded-Proto", "http")
			r.Out.Header.Set("X-Hazel-Remote", "1")
		},
	}
	rp.FlushInterval = -1 // 立刻转发，不攒包
	rp.Transport = &http.Transport{
		MaxIdleConnsPerHost: 32,
		IdleConnTimeout:     60 * time.Second,
		DisableCompression:  true,
		WriteBufferSize:     64 << 10,
		ReadBufferSize:      256 << 10,
	}
	rp.BufferPool = bigBufs
	return rp
}

// ServeTCP 是 QUIC 走不通时的退路：同样的身份校验（TLS 1.3，双向），同样转给上游，一条 TCP 连接上跑普通的 http/1.1。
func ServeTCP(ctx context.Context, ln net.Listener, tlsConf *tls.Config, upstream *url.URL) error {
	return serveTCP(ctx, ln, tlsConf, upstreamProxy(upstream))
}

func serveTCP(ctx context.Context, ln net.Listener, tlsConf *tls.Config, up http.Handler) error {
	conf := tlsConf.Clone()
	conf.NextProtos = []string{alpnTCP}
	srv := &http.Server{Handler: up, ConnContext: withDevice, ReadHeaderTimeout: 15 * time.Second, IdleTimeout: 90 * time.Second}
	go func() {
		<-ctx.Done()
		srv.Close()
		ln.Close()
	}()
	// 握手在这里自己做，再把连接当普通连接交给 http：标准库见到不认识的协议名会直接关连接。
	sl := &streamListener{ch: make(chan net.Conn), done: make(chan struct{}), addr: ln.Addr()}
	defer close(sl.done)
	go srv.Serve(sl)
	for {
		raw, err := ln.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return nil
			}
			return err
		}
		go func() {
			tc := tls.Server(raw, conf)
			hctx, cancel := context.WithTimeout(ctx, 10*time.Second)
			err := tc.HandshakeContext(hctx)
			cancel()
			if err != nil {
				raw.Close()
				return
			}
			gone := make(chan struct{})
			dev, _ := PeerFingerprint(tc.ConnectionState())
			pc := &closeNotify{Conn: tc, dev: dev, gone: gone}
			go watchRevoked(gone, tc.ConnectionState(), func() { pc.Close() })
			select {
			case sl.ch <- pc:
			case <-sl.done:
				pc.Close()
			}
		}()
	}
}

type plainConn struct{ net.Conn }

// closeNotify 在连接关闭时通知（好让复查的协程退出）。
type closeNotify struct {
	net.Conn
	dev  string
	gone chan struct{}
	once sync.Once
}

func (c *closeNotify) device() string { return c.dev }

func (c *closeNotify) Close() error {
	c.once.Do(func() { close(c.gone) })
	return c.Conn.Close()
}

const alpnTCP = "hazel-tcp/1"

// tcpKeepAlive：系统层的 TCP 保活放得很疏（只为最终发现死连接）；平时靠设备一侧自己探。
const tcpKeepAlive = 2 * time.Minute

// Serve 在 tr 上接受远程连接，把每个请求转给本机的 upstream（现有的 Hazel 服务）。
func Serve(ctx context.Context, tr *quic.Transport, tlsConf *tls.Config, upstream *url.URL) error {
	return serve(ctx, tr, tlsConf, upstreamProxy(upstream), false)
}

// StillAllowed 非空时，已经连着的设备每隔几秒复查一次；不再被允许（连接码被吊销）就立刻断开。
// 握手时的校验只管“能不能连进来”，这里管“连进来之后还能不能留着”。
var StillAllowed func(deviceFP string) bool

func watchRevoked(done <-chan struct{}, st tls.ConnectionState, kick func()) {
	fp, err := PeerFingerprint(st)
	if err != nil {
		return
	}
	t := time.NewTicker(5 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-done:
			return
		case <-t.C:
			if f := StillAllowed; f != nil && !f(fp) {
				kick()
				return
			}
		}
	}
}

// serveOnce 用在批量探测打通的那个端口上：只等一条连接（20 秒内不来就算了），连接结束就返回。
func serveOnce(ctx context.Context, tr *quic.Transport, tlsConf *tls.Config, up http.Handler) error {
	return serve(ctx, tr, tlsConf, up, true)
}

func serve(ctx context.Context, tr *quic.Transport, tlsConf *tls.Config, up http.Handler, once bool) error {
	ln, err := tr.Listen(tlsConf, quicConf())
	if err != nil {
		return err
	}
	defer ln.Close()
	sl := &streamListener{ch: make(chan net.Conn), done: make(chan struct{}), addr: tr.Conn.LocalAddr()}
	defer close(sl.done)

	srv := &http.Server{Handler: up, ConnContext: withDevice, ReadHeaderTimeout: 15 * time.Second}
	go srv.Serve(sl)
	defer srv.Close()

	streams := func(conn *quic.Conn) {
		quic.Tune(conn)
		dev, _ := PeerFingerprint(conn.ConnectionState().TLS)
		go watchRevoked(conn.Context().Done(), conn.ConnectionState().TLS, func() { conn.CloseWithError(1, "revoked") })
		for {
			s, err := conn.AcceptStream(conn.Context())
			if err != nil {
				return
			}
			c := &streamConn{Stream: s, dev: dev, local: conn.LocalAddr(), remote: conn.RemoteAddr()}
			select {
			case sl.ch <- c:
			case <-sl.done:
				c.Close()
				return
			}
		}
	}
	if once {
		actx, cancel := context.WithTimeout(ctx, 20*time.Second)
		conn, err := ln.Accept(actx)
		cancel()
		if err != nil {
			return err
		}
		streams(conn)
		return nil
	}
	for {
		conn, err := ln.Accept(ctx)
		if err != nil {
			if ctx.Err() != nil {
				return nil
			}
			return err
		}
		go streams(conn)
	}
}

// ---------- 客户端 ----------

// Client 是到一台服务器的一条已验证身份的连接。
type Client struct {
	ht     *http.Transport   // QUIC 和普通 TCP 退路用
	rt     http.RoundTripper // 非空时用它（打洞打通的那条 TCP 连接，上面是 HTTP/2）
	remote net.Addr
	done   <-chan struct{}
	closer func() error
	TCP    bool // 走的是 TCP 退路
}

func clientTransport() *http.Transport {
	return &http.Transport{DisableCompression: true, WriteBufferSize: 64 << 10, ReadBufferSize: 256 << 10}
}

// Dial 连接 addr 并校验服务器身份（tlsConf 来自 Identity.ClientTLS）。
func Dial(ctx context.Context, tr *quic.Transport, addr net.Addr, tlsConf *tls.Config) (*Client, error) {
	conn, err := tr.Dial(ctx, addr, tlsConf, quicConf())
	if err != nil {
		if strings.Contains(err.Error(), ErrWrongServer.Error()) {
			return nil, ErrWrongServer
		}
		return nil, err
	}
	c := &Client{remote: conn.RemoteAddr(), done: conn.Context().Done(), closer: func() error { return conn.CloseWithError(0, "bye") }}
	c.ht = clientTransport()
	c.ht.DisableKeepAlives = true // 一个请求一条流；流很便宜，取消语义干净
	c.ht.DialContext = func(ctx context.Context, _, _ string) (net.Conn, error) {
		s, err := conn.OpenStreamSync(ctx)
		if err != nil {
			return nil, err
		}
		return &streamConn{Stream: s, local: conn.LocalAddr(), remote: conn.RemoteAddr()}, nil
	}
	return c, nil
}

// DialTCP 走 TCP 退路：先握一次手确认能连上而且对面确实是那台服务器；之后每个请求用一条连接（空闲的会复用）。
// 取消一个请求 = 关掉它那条连接，所以拖动时不会有旧数据继续流。
func DialTCP(ctx context.Context, addr netip.AddrPort, tlsConf *tls.Config) (*Client, error) {
	conf := tlsConf.Clone()
	conf.NextProtos = []string{alpnTCP}
	dial := func(ctx context.Context) (net.Conn, error) {
		d := &tls.Dialer{NetDialer: &net.Dialer{Timeout: 5 * time.Second, KeepAlive: tcpKeepAlive}, Config: conf}
		c, err := d.DialContext(ctx, "tcp", addr.String())
		if err != nil && strings.Contains(err.Error(), ErrWrongServer.Error()) {
			return nil, ErrWrongServer
		}
		return c, err
	}
	first, err := dial(ctx)
	if err != nil {
		return nil, err
	}
	done := make(chan struct{})
	c := &Client{remote: net.TCPAddrFromAddrPort(addr), done: done, TCP: true}
	c.ht = clientTransport()
	c.ht.MaxIdleConnsPerHost = 4
	c.ht.IdleConnTimeout = 60 * time.Second
	var once sync.Once
	c.ht.DialContext = func(ctx context.Context, _, _ string) (net.Conn, error) {
		var pre net.Conn
		once.Do(func() { pre = first })
		if pre != nil {
			return pre, nil
		}
		return dial(ctx)
	}
	var closeOnce sync.Once
	c.closer = func() error {
		closeOnce.Do(func() { close(done) })
		once.Do(func() { first.Close() })
		return nil
	}
	return c, nil
}

func (c *Client) RemoteAddr() net.Addr  { return c.remote }
func (c *Client) Done() <-chan struct{} { return c.done }
func (c *Client) Close() error {
	if c.ht != nil {
		c.ht.CloseIdleConnections()
	}
	return c.closer()
}

func (c *Client) roundTripper() http.RoundTripper {
	if c.rt != nil {
		return c.rt
	}
	return c.ht
}

// Probe 发一个最小的请求确认通道真的可用。TLS 1.3 里客户端先于服务器完成握手：
// 服务器不认这台设备时，客户端这边看起来已经“连上”了，要等第一个请求才知道被拒。
func (c *Client) Probe(ctx context.Context) error {
	scheme := "http"
	if c.rt != nil {
		scheme = "https"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodHead, scheme+"://hazel/health", nil)
	if err != nil {
		return err
	}
	resp, err := c.roundTripper().RoundTrip(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	return nil
}

// Handler 返回本机代理：播放器和界面请求本机地址，请求经通道到服务器。
// token 非空时要求请求带同样的 ?t= 或 X-Hazel-Local 头（本机其他程序拿不到）。
func (c *Client) Handler(token string) http.Handler { return c.HandlerOnError(token, nil) }

// HandlerOnError 同 Handler；请求因通道本身出错（不是调用方取消）时调用 onErr。
func (c *Client) HandlerOnError(token string, onErr func()) http.Handler {
	rp := &httputil.ReverseProxy{
		Rewrite: func(r *httputil.ProxyRequest) {
			r.Out.URL.Scheme = "http"
			if c.rt != nil {
				r.Out.URL.Scheme = "https" // HTTP/2 的连接只认 https；连接本身早已建好并校验过身份
			}
			r.Out.URL.Host = "hazel"
			r.Out.Host = r.In.Host // 原样带过去：服务器返回的播放地址才会指回本机入口
			r.Out.Header.Del("X-Hazel-Local")
		},
		Transport:     c.roundTripper(),
		FlushInterval: -1,
		BufferPool:    bigBufs,
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			if errors.Is(err, context.Canceled) {
				return
			}
			if onErr != nil {
				onErr()
			}
			w.Header().Set("X-Hazel-Tunnel-Error", "1")
			http.Error(w, "hazel tunnel: "+err.Error(), http.StatusBadGateway)
		},
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if token != "" && !sameFP(r.Header.Get("X-Hazel-Local"), token) {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		rp.ServeHTTP(w, r)
	})
}

// bigBufs：转发用 256 KiB 缓冲，减少高码率下的系统调用次数。
type bufPool struct{ p sync.Pool }

func (b *bufPool) Get() []byte  { return b.p.Get().([]byte) }
func (b *bufPool) Put(x []byte) { b.p.Put(x) }

var bigBufs = &bufPool{p: sync.Pool{New: func() any { return make([]byte, 256<<10) }}}
