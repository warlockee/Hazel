package core

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httputil"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Tunnel 是 App 里“到某一台服务器”的本机入口：监听回环地址，请求来了才去连，
// 连接断了（换网络、服务器重启）下一个请求会自动重连。每次重连都用新的 UDP 端口。
type Tunnel struct {
	ID       *Identity
	Broker   BrokerAddr
	ServerFP string
	Stun     string // host:port；空 = 不探测（只能连公网可达或同一局域网的服务器）
	Dir      string // 非空：把上次得到的服务器地址记在这个目录里，下次先直接试（牵线服务连不上时也能用）
	NoReport bool   // 不向牵线服务报告连接结果
	// 多久没有请求就断开直连；0 = 默认（50 秒）
	IdleClose time.Duration

	kmu      sync.Mutex // 护着 known-*.json
	pmu      sync.Mutex
	proof    string // 配对证明；内存里一份，Dir 里一份
	ForceTCP bool   // 测试用：不试 QUIC，只走 TCP 退路

	mu        sync.Mutex
	att       *attempt // 正在进行的建连（同一时间只有一个）
	attCancel context.CancelFunc
	failAt    time.Time    // 上次直连失败的时间
	active    atomic.Int32 // 正在处理的请求数
	lastAct   atomic.Int64 // 最近一次活动（请求开始 / 结束、有数据过来）
	lastOK    atomic.Int64 // 最近一次确认路径是通的
	pingNow   chan struct{}
	keep      *keepTiming // 测试用：覆盖节奏
	fails     int         // 连续失败次数
	closed    bool
	route     string // 建连时本机的出口地址
	routeAt   time.Time
	fb        http.Handler
	fbURL     string
	fbUsed    bool
	ep        *Endpoint
	cur       *Client
	h         http.Handler
	stat      TunnelStatus
	ln        net.Listener

	wmu    sync.Mutex
	warm   *tls.Conn // 提前建好的牵线连接（握手是建连里最慢的一步）
	warmAt time.Time
}

// Warm 提前和牵线服务握好手，留给接下来 40 秒内的第一次连接用。可以随时调，不阻塞。
func (t *Tunnel) Warm() {
	go func() {
		t.wmu.Lock()
		fresh := t.warm != nil && time.Since(t.warmAt) < 20*time.Second
		t.wmu.Unlock()
		if fresh {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		c, err := t.Broker.dial(ctx, t.ID)
		if err != nil {
			return
		}
		t.wmu.Lock()
		old := t.warm
		t.warm, t.warmAt = c, time.Now()
		t.wmu.Unlock()
		if old != nil {
			old.Close()
		}
		// 没被用上就关掉：留着一条空闲连接，手机的网络模块会被它的保活包不停唤醒
		time.AfterFunc(warmKeep, func() {
			t.wmu.Lock()
			if t.warm == c {
				t.warm = nil
				c.Close()
			}
			t.wmu.Unlock()
		})
	}()
}

// brokerConn 取一条牵线连接：有新鲜的预热连接就用它，否则现建。
func (t *Tunnel) brokerConn(ctx context.Context) (*tls.Conn, error) {
	t.wmu.Lock()
	c, at := t.warm, t.warmAt
	t.warm = nil
	t.wmu.Unlock()
	if c != nil {
		if time.Since(at) < warmKeep {
			return c, nil
		}
		c.Close()
	}
	return t.Broker.dial(ctx, t.ID)
}

// TunnelStatus 给界面和诊断用。
type TunnelStatus struct {
	Connected bool   `json:"connected"`
	Via       string `json:"via,omitempty"`  // direct | punch | spray | tcp | tcp-punch | tcp-spray
	Path      string `json:"path,omitempty"` // lan | wan
	ConnectMs int64  `json:"connect_ms,omitempty"`
	StunMs    int64  `json:"stun_ms,omitempty"`
	LookupMs  int64  `json:"lookup_ms,omitempty"`
	Cands     int    `json:"cands,omitempty"`
	NAT       string `json:"nat,omitempty"`      // 本机所在网络的类型
	PeerNAT   string `json:"peer_nat,omitempty"` // 服务器所在网络的类型
	Connects  int    `json:"connects"`           // 累计连上过几次
	Fallback  bool   `json:"fallback,omitempty"` // 直连还没通，请求正经由服务器的网址转发
	Err       string `json:"err,omitempty"`
}

// Start 在回环地址上开始监听，返回端口。不发起任何网络连接。
func (t *Tunnel) Start() (int, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, err
	}
	t.ln = ln
	t.pingNow = make(chan struct{}, 1)
	port := ln.Addr().(*net.TCPAddr).Port
	go t.serveLoop(ln, port)
	t.Warm()
	return port, nil
}

// serveLoop 守着本机入口。手机上 App 切到后台久了，系统会把监听的端口收走：
// 这时在同一个端口上重新监听（App 那边记着这个端口，播放地址里也有它）。
func (t *Tunnel) serveLoop(ln net.Listener, port int) {
	for {
		http.Serve(ln, t)
		for i := 0; ; i++ {
			t.mu.Lock()
			closed := t.closed
			t.mu.Unlock()
			if closed {
				return
			}
			l2, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port))
			if err == nil {
				t.mu.Lock()
				if t.closed {
					t.mu.Unlock()
					l2.Close()
					return
				}
				t.ln, ln = l2, l2
				t.mu.Unlock()
				break
			}
			time.Sleep(min(100*time.Millisecond<<min(i, 5), 2*time.Second))
		}
	}
}

// Revive 在 App 回到前台时调：本机入口连不上了就重开，顺便把牵线连接预热好。
func (t *Tunnel) Revive() {
	t.mu.Lock()
	ln := t.ln
	t.mu.Unlock()
	if ln == nil {
		return
	}
	if c, err := net.DialTimeout("tcp", ln.Addr().String(), 300*time.Millisecond); err == nil {
		c.Close()
	} else {
		ln.Close() // serveLoop 会在同一个端口上重开
	}
	t.Warm()
}

func (t *Tunnel) Status() TunnelStatus {
	t.mu.Lock()
	defer t.mu.Unlock()
	s := t.stat
	if t.cur != nil {
		select {
		case <-t.cur.Done():
			s.Connected = false
		default:
		}
	}
	s.Fallback = !s.Connected && t.fbUsed
	return s
}

func (t *Tunnel) Close() {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.closed = true
	if t.ln != nil {
		t.ln.Close()
	}
	t.wmu.Lock()
	if t.warm != nil {
		t.warm.Close()
		t.warm = nil
	}
	t.wmu.Unlock()
	if t.attCancel != nil {
		t.attCancel()
	}
	t.dropLocked()
}

func (t *Tunnel) dropLocked() {
	if t.cur != nil {
		t.cur.Close()
		t.cur = nil
	}
	if t.ep != nil {
		t.ep.Close()
		t.ep = nil
	}
	t.stat.Connected = false
}

// Reset 丢掉当前连接（比如系统通知网络变了），下一个请求会重连。
func (t *Tunnel) Reset() {
	t.mu.Lock()
	t.dropLocked()
	if t.attCancel != nil {
		t.attCancel() // 旧网络上的建连不要了
	}
	t.failAt, t.fails = time.Time{}, 0
	t.mu.Unlock()
}

// ErrRejected：找到了服务器，但它不接受这台设备（没配对过、连接码不对或已被吊销）。
var ErrRejected = errors.New("服务器没有接受这台设备")

type attempt struct {
	done chan struct{}
	t0   time.Time
	bg   bool // 后台重试（之前失败过）：请求不等它
	h    http.Handler
	err  error
}

const (
	warmKeep      = 40 * time.Second // 预热的牵线连接留这么久
	connectBudget = 14 * time.Second
	fallbackWait  = 2500 * time.Millisecond // 有网址兜底时，请求最多等直连这么久
	retryDirect   = 45 * time.Second        // 走兜底期间，隔这么久在后台再试一次直连；每失败一次间隔加倍
	retryMax      = 15 * time.Minute
)

// handler 返回可用的连接；没有就在后台建连（同一时间只有一个建连，请求都等它的结果）。
// 设了兜底网址时：请求最多等 fallbackWait，直连还没通就先经网址转发；建连在后台继续，通了之后的请求走直连。
func (t *Tunnel) handler(ctx context.Context) (http.Handler, error) {
	t.mu.Lock()
	if t.cur != nil {
		select {
		case <-t.cur.Done():
			t.dropLocked()
		default:
			if !t.routeChangedLocked() {
				h := t.h
				t.mu.Unlock()
				return h, nil
			}
			// 设备换了网络（Wi-Fi ↔ 蜂窝、开关 VPN）：旧连接不等它超时，直接重连
			t.dropLocked()
			t.failAt, t.fails = time.Time{}, 0
		}
	}
	if t.cur == nil && !t.failAt.IsZero() && t.routeChangedLocked() {
		t.failAt, t.fails = time.Time{}, 0 // 换了网络：不等退避，马上再试直连
	}
	fb := t.fallbackLocked()
	a := t.att
	if a == nil && (fb == nil || time.Since(t.failAt) > t.retryAfterLocked()) {
		actx, cancel := context.WithTimeout(context.Background(), connectBudget)
		a = &attempt{done: make(chan struct{}), t0: time.Now(), bg: fb != nil && !t.failAt.IsZero()}
		t.att, t.attCancel = a, cancel
		go func() {
			a.h, a.err = t.connect(actx)
			t.mu.Lock()
			if t.att == a {
				t.att, t.attCancel = nil, nil
			}
			if a.err != nil {
				t.failAt = time.Now()
				t.fails++
				t.route, t.routeAt = routeIP(), time.Now()
			} else {
				t.failAt, t.fails = time.Time{}, 0
			}
			t.mu.Unlock()
			cancel()
			close(a.done)
		}()
	}
	t.mu.Unlock()
	use := func() (http.Handler, error) {
		t.mu.Lock()
		t.fbUsed = true
		t.mu.Unlock()
		return fb, nil
	}
	if a == nil {
		return use()
	}
	var limit <-chan time.Time
	if fb != nil {
		// 只有头一次建连值得等一等（多数情况几百毫秒就通）；后台重试、已经等够了的，直接走网址
		left := fallbackWait - time.Since(a.t0)
		if a.bg || left <= 0 {
			select {
			case <-a.done:
				if a.err == nil {
					return a.h, nil
				}
			default:
			}
			return use()
		}
		tm := time.NewTimer(left)
		defer tm.Stop()
		limit = tm.C
	}
	select {
	case <-a.done:
		if a.err != nil && fb != nil {
			return use()
		}
		return a.h, a.err
	case <-limit:
		return use()
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

// SetFallback 设置兜底网址（服务器的 http/https 地址；空 = 不要）：直连打不通时请求经它转发，
// 这样接入直连不会让原来能用的连接变得不能用。会话令牌在请求里，走哪条路都一样有效。
func (t *Tunnel) SetFallback(raw string) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if raw == t.fbURL {
		return nil
	}
	t.fb, t.fbURL, t.fbUsed = nil, "", false
	if raw == "" {
		return nil
	}
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return errors.New("兜底网址不正确")
	}
	rp := &httputil.ReverseProxy{
		Rewrite: func(r *httputil.ProxyRequest) {
			r.SetURL(u)
			r.Out.Host = u.Host
			// 告诉服务器“返回的播放地址请指回本机入口”，这样直连通了以后后续请求能换到直连上
			r.Out.Header.Set("X-Hazel-Base", "http://"+r.In.Host)
		},
		Transport:     fallbackTransport(),
		FlushInterval: -1,
		BufferPool:    bigBufs,
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			if errors.Is(err, context.Canceled) {
				return
			}
			w.Header().Set("X-Hazel-Tunnel-Error", "1")
			http.Error(w, "hazel fallback: "+err.Error(), http.StatusBadGateway)
		},
	}
	t.fb, t.fbURL = rp, raw
	return nil
}

func fallbackTransport() *http.Transport {
	return &http.Transport{
		Proxy:               http.ProxyFromEnvironment,
		ForceAttemptHTTP2:   true,
		MaxIdleConnsPerHost: 16,
		IdleConnTimeout:     60 * time.Second,
		DisableCompression:  true,
		DialContext:         (&net.Dialer{Timeout: 8 * time.Second, KeepAlive: 30 * time.Second}).DialContext,
		TLSHandshakeTimeout: 8 * time.Second,
		ReadBufferSize:      256 << 10,
	}
}

// 保活和探活的节奏。QUIC 自带的保活关掉了（见 quicConf），由这里按使用情况来：
//   - 最近有流量：隔 pingBusy 探一次（有数据在流就不用探），路径断了几秒内发现；
//   - 安静下来：隔 pingQuiet 探一次，只为不让连接和路由器上的映射过期；
//   - 没有请求超过 idleClose，或者安静超过 quietMax（比如暂停着放在后台）：断开，
//     手机不必再为它醒着。下一个请求会重连，凭记下的地址很快。
type keepTiming struct {
	tick, pingBusy, pingQuiet, busyWindow, idleClose, quietMax, pingWait time.Duration
}

var defaultTiming = keepTiming{
	tick: time.Second, pingBusy: 5 * time.Second, pingQuiet: 25 * time.Second, busyWindow: 30 * time.Second,
	idleClose: 50 * time.Second, quietMax: 5 * time.Minute, pingWait: 4 * time.Second,
}

func (t *Tunnel) timing() keepTiming {
	k := defaultTiming
	if t.keep != nil {
		k = *t.keep
	}
	if t.IdleClose > 0 {
		k.idleClose = t.IdleClose
		k.tick = min(k.tick, t.IdleClose/5)
	}
	return k
}

func (t *Tunnel) touch(ok bool) {
	now := time.Now().UnixNano()
	t.lastAct.Store(now)
	if ok {
		t.lastOK.Store(now)
	}
}

// watch 守着一条已连上的直连，见 keepTiming。
func (t *Tunnel) watch(c *Client) {
	k := t.timing()
	tk := time.NewTicker(k.tick)
	defer tk.Stop()
	drop := func() {
		t.mu.Lock()
		if t.cur == c {
			t.dropLocked()
		}
		t.mu.Unlock()
	}
	for {
		select {
		case <-c.Done():
			return
		case <-tk.C:
		case <-t.pingNow:
		}
		now := time.Now()
		quiet := now.Sub(time.Unix(0, t.lastAct.Load()))
		if (t.active.Load() == 0 && quiet >= k.idleClose) || quiet >= k.quietMax {
			drop()
			return
		}
		every := k.pingQuiet
		if quiet < k.busyWindow {
			every = k.pingBusy
		}
		if now.Sub(time.Unix(0, t.lastOK.Load())) < every {
			continue
		}
		ctx, cancel := context.WithTimeout(context.Background(), k.pingWait)
		err := c.Probe(ctx)
		cancel()
		if err != nil { // 路径断了：丢掉这条连接，挂在上面的请求随之结束，下一个请求重连
			drop()
			return
		}
		t.lastOK.Store(time.Now().UnixNano())
	}
}

// actWriter 记下“有数据从服务器过来”：既算活动，也证明路径是通的。
type actWriter struct {
	http.ResponseWriter
	t *Tunnel
}

func (w *actWriter) Write(b []byte) (int, error) {
	n, err := w.ResponseWriter.Write(b)
	if n > 0 {
		w.t.touch(true)
	}
	return n, err
}
func (w *actWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }
func (w *actWriter) Flush()                      { http.NewResponseController(w.ResponseWriter).Flush() }

func (t *Tunnel) retryAfterLocked() time.Duration {
	d := retryDirect
	for i := 1; i < t.fails && d < retryMax; i++ {
		d *= 2
	}
	return min(d, retryMax)
}

// routeIP：系统现在往外发包会用的本机地址（不真的发包）。用来发现“换了网络”。
func routeIP() string {
	c, err := net.Dial("udp4", "192.0.2.1:9")
	if err != nil {
		return ""
	}
	defer c.Close()
	return c.LocalAddr().(*net.UDPAddr).IP.String()
}

// routeChangedLocked：和建连时相比，本机的出口地址变了没有。一秒内不重复查。
func (t *Tunnel) routeChangedLocked() bool {
	if time.Since(t.routeAt) < time.Second {
		return false
	}
	t.routeAt = time.Now()
	return routeIP() != t.route
}

func (t *Tunnel) fallbackLocked() http.Handler {
	if t.fb == nil {
		return nil
	}
	return t.fb
}

// connect 建一条到服务器的连接（最多 connectBudget）。不持锁，结束时才把结果写进 t。
func (t *Tunnel) connect(ctx context.Context) (http.Handler, error) {
	t.mu.Lock()
	connects := t.stat.Connects
	t.mu.Unlock()
	st := TunnelStatus{Connects: connects}
	fail := func(err error) (http.Handler, error) {
		st.Err = err.Error()
		t.mu.Lock()
		t.stat = st
		t.mu.Unlock()
		t.report(st)
		return nil, err
	}
	t0 := time.Now()
	ep, err := NewEndpoint(context.Background(), ":0")
	if err != nil {
		return fail(err)
	}
	// 走外网先用换了外形的口子（mask.go），它一秒没通再用原来的；局域网直接用原来的
	em, _ := NewMaskedEndpoint(context.Background())
	if em != nil {
		ep.hold = t0.Add(maskFirst)
		defer func() {
			if ep != em { // 没用上它
				em.Close()
			}
		}()
	}
	// 三件事同时进行：直接试上次记下的地址；探测自己的外部地址；连牵线服务。
	// 记下的地址能通（同一局域网、VPN、服务器有公网入口）就不必等牵线，牵线服务连不上也不要紧。
	type rr struct {
		r   *DialResult
		err error
	}
	results := make(chan rr, 2)
	racing := 0
	t.pairProof() // 握手里要带配对证明：先从磁盘载入
	if ku, kt := t.loadKnown(); len(ku)+len(kt) > 0 {
		racing++
		go func() {
			r, err := t.race(ctx, ep, em, ku, kt)
			results <- rr{r, err}
		}()
	}
	type look struct {
		srv            Offer
		nat            NATInfo
		err            error
		stunMs, lookMs int64
	}
	lch := make(chan look, 1)
	go func() {
		type bc struct {
			c   *tls.Conn
			err error
		}
		bch := make(chan bc, 1)
		go func() {
			c, err := t.brokerConn(ctx)
			bch <- bc{c, err}
		}()
		var stunMs int64
		var nat NATInfo
		mine := Offer{UDP: LocalCandidates(ep.LocalPort()), Pair: t.pairProof()}
		if t.Stun != "" {
			stun := strings.Split(t.Stun, ",")
			out := make(chan netip.AddrPort, 1)
			go func() { out <- em.outside(ctx, stun[0]) }() // 那个口子的外网地址也要告诉服务器，它才好朝这边打洞
			nat = ep.Classify(ctx, stun)
			if a := <-out; a.IsValid() {
				mine.UDP = append(mine.UDP, a)
			}
			mine.NAT = nat.Kind
			if nat.Addr.IsValid() {
				mine.UDP = append([]netip.AddrPort{nat.Addr}, mine.UDP...)
				mine.UDP = append(mine.UDP, predictPorts(nat)...)
			}
			if nat.Kind == NATHard {
				mine.Hard = []netip.Addr{nat.Addr.Addr()}
			}
			stunMs = time.Since(t0).Milliseconds()
		}
		if ctx.Err() != nil { // 已经凭记下的地址连上了：不必再打扰服务器
			lch <- look{err: ctx.Err(), nat: nat, stunMs: stunMs}
			return
		}
		if t.ForceTCP { // 测试：装作这边 UDP 不通
			nat.Kind, mine.NAT, mine.Hard = NATBlocked, NATBlocked, nil
		}
		b := <-bch
		if b.err != nil {
			lch <- look{err: b.err, nat: nat, stunMs: stunMs}
			return
		}
		t1 := time.Now()
		o, err := lookupOn(b.c, t.ServerFP, mine)
		if err != nil && !errors.Is(err, ErrOffline) && !errors.Is(err, ErrDenied) {
			// 预热的连接可能已经被对面关掉：现建一条再问一次
			var c2 *tls.Conn
			if c2, err = t.Broker.dial(ctx, t.ID); err == nil {
				o, err = lookupOn(c2, t.ServerFP, mine)
			}
		}
		lch <- look{o, nat, err, stunMs, time.Since(t1).Milliseconds()}
	}()
	var r *DialResult
	var lastErr error
	lookPending := true
	for r == nil && (racing > 0 || lookPending) {
		select {
		case x := <-results:
			racing--
			if x.err == nil {
				r = x.r
			} else if lastErr == nil || errors.Is(x.err, ErrWrongServer) {
				lastErr = x.err
			}
		case l := <-lch:
			lookPending = false
			st.StunMs, st.LookupMs, st.NAT = l.stunMs, l.lookMs, l.nat.Kind
			if l.err != nil {
				lastErr = l.err // 牵线这条路不通：还可以等直接试的结果
				continue
			}
			st.NAT, st.PeerNAT = l.nat.Kind, l.srv.NAT
			st.Cands = len(l.srv.UDP) + len(l.srv.TCP)
			if st.Cands == 0 {
				lastErr = errors.New("服务器没有给出可连的地址")
				continue
			}
			t.saveKnown(l.srv.UDP, l.srv.TCP)
			racing++
			go func() {
				r, err := t.race(ctx, ep, em, l.srv.UDP, l.srv.TCP)
				results <- rr{r, err}
			}()
			if l.srv.Obs.IsValid() && l.srv.bport != 0 && (l.nat.Kind == NATBlocked || t.ForceTCP) {
				// 这边 UDP 不通：两边同时发起 TCP 连接
				racing++
				go func() {
					t0 := time.Now()
					c, via, err := dialPunchedTCP(ctx, l.srv.bport, l.srv.Obs, t.ID.ClientTLS(t.ServerFP), l.srv.NAT == NATHard)
					if err != nil {
						results <- rr{nil, err}
						return
					}
					results <- rr{&DialResult{Client: c, Winner: l.srv.Obs, Via: via, Elapsed: time.Since(t0)}, nil}
				}()
			}
			switch {
			case t.ForceTCP:
			case l.nat.Kind == NATHard && l.srv.NAT != NATHard:
				// 我是 hard 型：开一批端口朝服务器打洞，等服务器的批量探测碰上其中一个
				racing++
				go func() {
					r, err := t.dialHard(ctx, publicOnly(l.srv.UDP))
					results <- rr{r, err}
				}()
			case len(l.srv.Hard) > 0 && l.nat.Kind != NATHard:
				// 服务器是 hard 型：它开了一批端口，我朝它的 IP 批量探测；碰上后对方的包会到，竞速那边会接着拨
				for _, ip := range l.srv.Hard {
					go ep.Spray(ctx, ip, sprayProbes, sprayTime)
				}
			}
		}
	}
	if r == nil {
		ep.Close()
		if st.NAT == NATHard && st.PeerNAT == NATHard {
			lastErr = fmt.Errorf("两边的路由器都会给每个目的地换端口，无法打洞（%v）", lastErr)
		}
		return fail(lastErr)
	}
	if r.Ep != nil { // 走的是批量探测打通的那个端口
		ep.Close()
		ep = r.Ep
	}
	if racing > 0 { // 另一路晚到的不要了
		go func(n int) {
			for ; n > 0; n-- {
				if x := <-results; x.err == nil {
					x.r.Client.Close()
					if x.r.Ep != nil && x.r.Ep != em {
						x.r.Ep.Close()
					}
				}
			}
		}(racing)
	}
	pctx, pcancel := context.WithTimeout(ctx, 4*time.Second)
	perr := r.Client.Probe(pctx)
	pcancel()
	if perr != nil {
		r.Client.Close()
		ep.Close()
		return fail(fmt.Errorf("%w（%v）", ErrRejected, perr))
	}
	st.Connected, st.Via, st.ConnectMs = true, r.Via, time.Since(t0).Milliseconds()
	st.Path = "wan"
	if r.Winner.Addr().IsPrivate() || r.Winner.Addr().IsLinkLocalUnicast() || r.Winner.Addr().IsLoopback() {
		st.Path = "lan"
	}
	st.Connects++
	if r.Winner.IsValid() && (r.Via == "direct" || r.Via == "punch" || r.Via == "mask" || r.Via == "tcp") {
		t.AddKnown(r.Winner)
	}
	t.report(st)
	c := r.Client
	t.mu.Lock()
	defer t.mu.Unlock()
	if ctx.Err() != nil { // 建连期间被 Reset（网络变了）：这条不要
		c.Close()
		ep.Close()
		return nil, ctx.Err()
	}
	t.ep, t.cur, t.stat, t.fbUsed = ep, c, st, false
	t.route, t.routeAt = routeIP(), time.Now()
	t.touch(true)
	go t.watch(c)
	t.h = c.HandlerOnError("", func() { // 这条连接出过错：丢掉，下一个请求重连
		go func() {
			t.mu.Lock()
			if t.cur == c {
				t.dropLocked()
			}
			t.mu.Unlock()
		}()
	})
	return t.h, nil
}

func (t *Tunnel) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	t.active.Add(1)
	t.touch(false)
	defer func() {
		t.touch(false)
		t.active.Add(-1)
	}()
	if time.Since(time.Unix(0, t.lastOK.Load())) > 8*time.Second {
		select { // 有一阵没确认过路径了：让 watch 马上探一次，断了能尽快发现
		case t.pingNow <- struct{}{}:
		default:
		}
	}
	w = &actWriter{w, t}
	h, err := t.handler(r.Context())
	if err != nil {
		w.Header().Set("X-Hazel-Tunnel-Error", "1")
		http.Error(w, "hazel tunnel: "+err.Error(), http.StatusBadGateway)
		return
	}
	h.ServeHTTP(w, r)
}

// tcpHeadStart：QUIC 先跑这么久还没通，才开始同时试 TCP 退路（QUIC 通常 100 多毫秒就通）。
const tcpHeadStart = 1200 * time.Millisecond

// maskFirst：走外网时，换了外形的口子先跑这么久，还没通才用原来的样子
const maskFirst = 1500 * time.Millisecond

// race 让 QUIC（直达 + 打洞）和 TCP 退路竞速，先通的胜出，后到的关掉。
func (t *Tunnel) race(ctx context.Context, ep, em *Endpoint, udp, tcp []netip.AddrPort) (*DialResult, error) {
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	type res struct {
		r   *DialResult
		err error
	}
	n := 0
	ch := make(chan res, 3+len(tcp))
	if wan := wanOnly(udp); em != nil && len(wan) > 0 && !t.ForceTCP {
		n++
		go func() {
			r, err := em.DialRace(ctx, wan, t.ID, t.ServerFP, 8*time.Second)
			if err == nil {
				r.Ep, r.Via = em, "mask"
			}
			ch <- res{r, err}
		}()
	}
	if len(udp) > 0 && !t.ForceTCP {
		n++
		go func() {
			r, err := ep.DialRace(ctx, udp, t.ID, t.ServerFP, 8*time.Second)
			ch <- res{r, err}
		}()
	}
	if len(tcp) > 0 {
		n += len(tcp)
		wait := tcpHeadStart
		if n == len(tcp) {
			wait = 0
		}
		for _, a := range tcp {
			go func() {
				select {
				case <-time.After(wait):
				case <-ctx.Done():
					ch <- res{nil, ctx.Err()}
					return
				}
				t0 := time.Now()
				c, err := DialTCP(ctx, a, t.ID.ClientTLS(t.ServerFP))
				if err != nil {
					ch <- res{nil, err}
					return
				}
				ch <- res{&DialResult{Client: c, Winner: a, Via: "tcp", Elapsed: time.Since(t0)}, nil}
			}()
		}
	}
	var last error = errors.New("没有候选地址")
	for i := 0; i < n; i++ {
		x := <-ch
		if x.err == nil {
			cancel()
			go func(left int) { // 后到的不要了
				for ; left > 0; left-- {
					if y := <-ch; y.err == nil {
						y.r.Client.Close()
					}
				}
			}(n - i - 1)
			return x.r, nil
		}
		last = x.err
		if errors.Is(x.err, ErrWrongServer) {
			break
		}
	}
	cancel()
	return nil, last
}

// ---------- 记住服务器的地址 ----------

type knownAddrs struct {
	UDP  []string `json:"udp"`
	TCP  []string `json:"tcp"`
	Good []string `json:"good,omitempty"` // 连通过的地址和邀请里带来的地址：UDP、TCP 都试，不随牵线结果清掉
}

const maxGood = 6

func (t *Tunnel) knownPath() string {
	return filepath.Join(t.Dir, "known-"+t.ServerFP+".json")
}

func (t *Tunnel) readKnown() (k knownAddrs) {
	if t.Dir == "" {
		return
	}
	if b, err := os.ReadFile(t.knownPath()); err == nil {
		json.Unmarshal(b, &k)
	}
	return
}

func (t *Tunnel) writeKnown(k knownAddrs) {
	if t.Dir == "" {
		return
	}
	b, _ := json.Marshal(k)
	os.MkdirAll(t.Dir, 0o700)
	os.WriteFile(t.knownPath(), b, 0o600)
}

func (t *Tunnel) loadKnown() (udp, tcp []netip.AddrPort) {
	t.kmu.Lock()
	k := t.readKnown()
	t.kmu.Unlock()
	good := parseCands(k.Good)
	return append(append([]netip.AddrPort{}, good...), parseCands(k.UDP)...), append(good, parseCands(k.TCP)...)
}

func (t *Tunnel) saveKnown(udp, tcp []netip.AddrPort) {
	t.kmu.Lock()
	defer t.kmu.Unlock()
	k := t.readKnown()
	k.UDP, k.TCP = fmtCands(udp), fmtCands(tcp)
	t.writeKnown(k)
}

// AddKnown 记下几个“服务器多半在这儿”的地址（邀请里带来的，或刚连通的）。之后每次连接都会先直接试它们，
// 不依赖牵线服务。最近的排最前，最多留 maxGood 个。
func (t *Tunnel) AddKnown(addrs ...netip.AddrPort) {
	t.kmu.Lock()
	defer t.kmu.Unlock()
	k := t.readKnown()
	good := fmtCands(addrs)
	for _, g := range k.Good {
		dup := false
		for _, a := range good {
			dup = dup || a == g
		}
		if !dup && len(good) < maxGood {
			good = append(good, g)
		}
	}
	if strings.Join(good, ",") == strings.Join(k.Good, ",") {
		return
	}
	k.Good = good
	t.writeKnown(k)
}

// dialHard：本机是 hard 型时的打法，见 PunchMany。
func (t *Tunnel) dialHard(ctx context.Context, targets []netip.AddrPort) (*DialResult, error) {
	t0 := time.Now()
	pc, peer, err := PunchMany(ctx, sprayOpen, targets, sprayTime+3*time.Second)
	if err != nil {
		return nil, err
	}
	mc := newMaskConn(pc) // 先换个外形，三秒没通再用原来的样子
	ep := NewEndpointConn(context.Background(), mc)
	var c *Client
	for _, off := range []bool{false, true} {
		mc.off.Store(off)
		dctx, cancel := context.WithTimeout(ctx, 3*time.Second)
		c, err = Dial(dctx, ep.Tr, net.UDPAddrFromAddrPort(peer), t.ID.ClientTLS(t.ServerFP))
		cancel()
		if err == nil {
			break
		}
	}
	if err != nil {
		ep.Close()
		return nil, err
	}
	return &DialResult{Client: c, Winner: peer, Via: "spray", Elapsed: time.Since(t0), Ep: ep}, nil
}

// report 把结果（不含任何地址）告诉牵线服务，后台做，不影响连接。
func (t *Tunnel) report(st TunnelStatus) {
	if t.NoReport || st.LookupMs == 0 && st.NAT == "" { // 没走到牵线那一步（比如凭记下的地址直接连上）就不报
		return
	}
	res := "fail"
	if st.Connected {
		res = "ok/" + st.Via + "/" + st.Path
	}
	stat := fmt.Sprintf("%s dev=%s srv=%s", res, orq(st.NAT), orq(st.PeerNAT))
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		Report(ctx, t.Broker, t.ID, stat)
	}()
}

// SetCode 记下“我知道这个连接码”的证明（不保存连接码本身）。服务器不认识这台设备时靠它配对。
func (t *Tunnel) SetCode(code string) {
	t.SetProof(PairProof(code, t.ServerFP, t.ID.Fingerprint()))
}

// SetProof 直接记下配对证明（已登录的设备可以向服务器要一份，不必再输连接码）。
func (t *Tunnel) SetProof(p string) {
	if len(p) != 40 || p == t.pairProof() {
		return
	}
	t.pmu.Lock()
	t.proof = p
	t.pmu.Unlock()
	t.ID.SetProof(t.ServerFP, p)
	if t.Dir != "" {
		os.WriteFile(filepath.Join(t.Dir, "pair-"+t.ServerFP), []byte(p), 0o600)
	}
	t.Reset() // 之前被拒过的话，下一个请求带着证明重连
}

func (t *Tunnel) pairProof() string {
	t.pmu.Lock()
	defer t.pmu.Unlock()
	if t.proof == "" && t.Dir != "" {
		if b, err := os.ReadFile(filepath.Join(t.Dir, "pair-"+t.ServerFP)); err == nil && len(b) == 40 {
			t.proof = string(b)
			t.ID.SetProof(t.ServerFP, t.proof)
		}
	}
	return t.proof
}
