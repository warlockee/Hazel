package core

import (
	"context"
	"crypto/tls"
	"errors"
	"net"
	"net/http"
	"net/netip"
	"sync"
	"time"
)

// Tunnel 是 App 里“到某一台服务器”的本机入口：监听回环地址，请求来了才去连，
// 连接断了（换网络、服务器重启）下一个请求会自动重连。每次重连都用新的 UDP 端口。
type Tunnel struct {
	ID       *Identity
	Broker   BrokerAddr
	ServerFP string
	Stun     string // host:port；空 = 不探测（只能连公网可达或同一局域网的服务器）
	ForceTCP bool   // 测试用：不试 QUIC，只走 TCP 退路

	mu   sync.Mutex
	ep   *Endpoint
	cur  *Client
	h    http.Handler
	stat TunnelStatus
	ln   net.Listener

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
	}()
}

// brokerConn 取一条牵线连接：有新鲜的预热连接就用它，否则现建。
func (t *Tunnel) brokerConn(ctx context.Context) (*tls.Conn, error) {
	t.wmu.Lock()
	c, at := t.warm, t.warmAt
	t.warm = nil
	t.wmu.Unlock()
	if c != nil {
		if time.Since(at) < 40*time.Second {
			return c, nil
		}
		c.Close()
	}
	return t.Broker.dial(ctx, t.ID)
}

// TunnelStatus 给界面和诊断用。
type TunnelStatus struct {
	Connected bool   `json:"connected"`
	Via       string `json:"via,omitempty"`  // direct | punch | tcp
	Path      string `json:"path,omitempty"` // lan | wan
	ConnectMs int64  `json:"connect_ms,omitempty"`
	StunMs    int64  `json:"stun_ms,omitempty"`
	LookupMs  int64  `json:"lookup_ms,omitempty"`
	Cands     int    `json:"cands,omitempty"`
	Connects  int    `json:"connects"` // 累计连上过几次
	Err       string `json:"err,omitempty"`
}

// Start 在回环地址上开始监听，返回端口。不发起任何网络连接。
func (t *Tunnel) Start() (int, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, err
	}
	t.ln = ln
	go http.Serve(ln, t)
	t.Warm()
	return ln.Addr().(*net.TCPAddr).Port, nil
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
	return s
}

func (t *Tunnel) Close() {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.ln != nil {
		t.ln.Close()
	}
	t.wmu.Lock()
	if t.warm != nil {
		t.warm.Close()
		t.warm = nil
	}
	t.wmu.Unlock()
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
	t.mu.Unlock()
}

// handler 返回可用的连接；没有就现连。持锁期间只有一个连接尝试在进行，其余请求排队等它的结果。
func (t *Tunnel) handler(ctx context.Context) (http.Handler, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.cur != nil {
		select {
		case <-t.cur.Done():
			t.dropLocked()
		default:
			return t.h, nil
		}
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	st := TunnelStatus{Connects: t.stat.Connects}
	fail := func(err error) (http.Handler, error) {
		st.Err = err.Error()
		t.stat = st
		return nil, err
	}
	t0 := time.Now()
	ep, err := NewEndpoint(context.Background(), ":0")
	if err != nil {
		return fail(err)
	}
	// 探测自己的外部地址和连牵线服务同时进行
	type bc struct {
		c   *tls.Conn
		err error
	}
	bch := make(chan bc, 1)
	go func() {
		c, err := t.brokerConn(ctx)
		bch <- bc{c, err}
	}()
	var mine []netip.AddrPort
	if t.Stun != "" {
		if sa, err := net.ResolveUDPAddr("udp4", t.Stun); err == nil {
			sctx, scancel := context.WithTimeout(ctx, 1500*time.Millisecond)
			if ap, err := ep.Reflexive(sctx, sa); err == nil {
				mine = append(mine, ap)
			}
			scancel()
		}
		st.StunMs = time.Since(t0).Milliseconds()
	}
	b := <-bch
	if b.err != nil {
		ep.Close()
		return fail(b.err)
	}
	t1 := time.Now()
	cands, tcands, err := lookupOn(b.c, t.ServerFP, mine)
	if err != nil && !errors.Is(err, ErrOffline) && !errors.Is(err, ErrDenied) {
		// 预热的连接可能已经被对面关掉：现建一条再问一次
		var c2 *tls.Conn
		if c2, err = t.Broker.dial(ctx, t.ID); err == nil {
			cands, tcands, err = lookupOn(c2, t.ServerFP, mine)
		}
	}
	st.LookupMs = time.Since(t1).Milliseconds()
	if err != nil {
		ep.Close()
		return fail(err)
	}
	st.Cands = len(cands) + len(tcands)
	if st.Cands == 0 {
		ep.Close()
		return fail(errors.New("服务器没有给出可连的地址"))
	}
	r, err := t.race(ctx, ep, cands, tcands)
	if err != nil {
		ep.Close()
		return fail(err)
	}
	st.Connected, st.Via, st.ConnectMs = true, r.Via, time.Since(t0).Milliseconds()
	st.Path = "wan"
	if r.Winner.Addr().IsPrivate() || r.Winner.Addr().IsLinkLocalUnicast() || r.Winner.Addr().IsLoopback() {
		st.Path = "lan"
	}
	st.Connects++
	c := r.Client
	t.ep, t.cur, t.stat = ep, c, st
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

// race 让 QUIC（直达 + 打洞）和 TCP 退路竞速，先通的胜出，后到的关掉。
func (t *Tunnel) race(ctx context.Context, ep *Endpoint, udp, tcp []netip.AddrPort) (*DialResult, error) {
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	type res struct {
		r   *DialResult
		err error
	}
	n := 0
	ch := make(chan res, 2+len(tcp))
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
