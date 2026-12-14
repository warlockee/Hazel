package core

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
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
	Dir      string // 非空：把上次得到的服务器地址记在这个目录里，下次先直接试（牵线服务连不上时也能用）
	NoReport bool   // 不向牵线服务报告连接结果

	pmu      sync.Mutex
	proof    string // 配对证明；内存里一份，Dir 里一份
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
	Via       string `json:"via,omitempty"`  // direct | punch | spray | tcp | tcp-punch | tcp-spray
	Path      string `json:"path,omitempty"` // lan | wan
	ConnectMs int64  `json:"connect_ms,omitempty"`
	StunMs    int64  `json:"stun_ms,omitempty"`
	LookupMs  int64  `json:"lookup_ms,omitempty"`
	Cands     int    `json:"cands,omitempty"`
	NAT       string `json:"nat,omitempty"`      // 本机所在网络的类型
	PeerNAT   string `json:"peer_nat,omitempty"` // 服务器所在网络的类型
	Connects  int    `json:"connects"`           // 累计连上过几次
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
	ctx, cancel := context.WithTimeout(ctx, 14*time.Second)
	defer cancel()
	st := TunnelStatus{Connects: t.stat.Connects}
	fail := func(err error) (http.Handler, error) {
		st.Err = err.Error()
		t.stat = st
		t.report(st)
		return nil, err
	}
	t0 := time.Now()
	ep, err := NewEndpoint(context.Background(), ":0")
	if err != nil {
		return fail(err)
	}
	// 三件事同时进行：直接试上次记下的地址；探测自己的外部地址；连牵线服务。
	// 记下的地址能通（同一局域网、VPN、服务器有公网入口）就不必等牵线，牵线服务连不上也不要紧。
	type rr struct {
		r   *DialResult
		err error
	}
	results := make(chan rr, 2)
	racing := 0
	if ku, kt := t.loadKnown(); len(ku)+len(kt) > 0 {
		racing++
		go func() {
			r, err := t.race(ctx, ep, ku, kt)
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
			nat = ep.Classify(ctx, strings.Split(t.Stun, ","))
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
				r, err := t.race(ctx, ep, l.srv.UDP, l.srv.TCP)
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
					if x.r.Ep != nil {
						x.r.Ep.Close()
					}
				}
			}
		}(racing)
	}
	st.Connected, st.Via, st.ConnectMs = true, r.Via, time.Since(t0).Milliseconds()
	st.Path = "wan"
	if r.Winner.Addr().IsPrivate() || r.Winner.Addr().IsLinkLocalUnicast() || r.Winner.Addr().IsLoopback() {
		st.Path = "lan"
	}
	st.Connects++
	t.report(st)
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

// ---------- 记住服务器的地址 ----------

type knownAddrs struct {
	UDP []string `json:"udp"`
	TCP []string `json:"tcp"`
}

func (t *Tunnel) knownPath() string {
	return filepath.Join(t.Dir, "known-"+t.ServerFP+".json")
}

func (t *Tunnel) loadKnown() (udp, tcp []netip.AddrPort) {
	if t.Dir == "" {
		return
	}
	b, err := os.ReadFile(t.knownPath())
	if err != nil {
		return
	}
	var k knownAddrs
	if json.Unmarshal(b, &k) != nil {
		return
	}
	return parseCands(k.UDP), parseCands(k.TCP)
}

func (t *Tunnel) saveKnown(udp, tcp []netip.AddrPort) {
	if t.Dir == "" {
		return
	}
	b, _ := json.Marshal(knownAddrs{fmtCands(udp), fmtCands(tcp)})
	os.WriteFile(t.knownPath(), b, 0o600)
}

// dialHard：本机是 hard 型时的打法，见 PunchMany。
func (t *Tunnel) dialHard(ctx context.Context, targets []netip.AddrPort) (*DialResult, error) {
	t0 := time.Now()
	pc, peer, err := PunchMany(ctx, sprayOpen, targets, sprayTime+3*time.Second)
	if err != nil {
		return nil, err
	}
	ep := NewEndpointConn(context.Background(), pc)
	dctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	c, err := Dial(dctx, ep.Tr, net.UDPAddrFromAddrPort(peer), t.ID.ClientTLS(t.ServerFP))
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
	p := PairProof(code, t.ServerFP, t.ID.Fingerprint())
	t.pmu.Lock()
	t.proof = p
	t.pmu.Unlock()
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
		}
	}
	return t.proof
}
