package core

import (
	"context"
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

	mu   sync.Mutex
	ep   *Endpoint
	cur  *Client
	h    http.Handler
	stat TunnelStatus
	ln   net.Listener
}

// TunnelStatus 给界面和诊断用。
type TunnelStatus struct {
	Connected bool   `json:"connected"`
	Via       string `json:"via,omitempty"`  // direct | punch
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
	var mine []netip.AddrPort
	if t.Stun != "" {
		if sa, err := net.ResolveUDPAddr("udp4", t.Stun); err == nil {
			if ap, err := ep.Reflexive(ctx, sa); err == nil {
				mine = append(mine, ap)
			}
		}
		st.StunMs = time.Since(t0).Milliseconds()
	}
	t1 := time.Now()
	cands, err := Lookup(ctx, t.Broker, t.ID, t.ServerFP, mine)
	st.LookupMs = time.Since(t1).Milliseconds()
	if err != nil {
		ep.Close()
		return fail(err)
	}
	st.Cands = len(cands)
	if len(cands) == 0 {
		ep.Close()
		return fail(errors.New("服务器没有给出可连的地址"))
	}
	r, err := ep.DialRace(ctx, cands, t.ID, t.ServerFP, 8*time.Second)
	if err != nil {
		ep.Close()
		return fail(err)
	}
	st.Connected, st.Via, st.ConnectMs = true, r.Via, time.Since(t0).Milliseconds()
	st.Path = "wan"
	if r.Winner.Addr().IsPrivate() || r.Winner.Addr().IsLinkLocalUnicast() {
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
