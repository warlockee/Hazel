// Package web 让浏览器直接连到这台服务器（WebRTC），用来看别人分享的片子、在网页里管理分享。
//
// 链接里有服务器指纹、一个编号和一个密钥。浏览器用密钥给自己的连接信息签名，经牵线服务转过来；这里核对签名，
// 回话也用同一个密钥签名。牵线服务既看不到密钥，也没法冒充任何一头。
// 连上以后浏览器像访问普通网站一样要东西，这里转给本机的 Hazel 服务；能看什么由服务端按分享决定。
package web

import (
	"bufio"
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"math/rand/v2"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/webrtc/v4"

	"hazel.direct/net/core"
)

const (
	chunk    = 16 << 10  // 一帧多大：各家浏览器都收得下
	minFly   = 160 << 10 // 路上至少放这么多（刚连上、还不知道这条路多快时也是它）
	maxFly   = 6 << 20
	headRoom = 8 << 20 // 开头和跳转后放开跑的量，之后按上限走
	perPeer  = 6 << 20 // 每个人一秒最多这么多（约 50 Mbps）：看片够了，别把主人家的上行撞出丢包
	maxHoles = 60      // 一次最多接受这么多份连接信息
	maxPeers = 64
)

// Access 说明一个编号对应的密钥，以及它是不是访客。
type Access struct {
	Secret string
	Guest  bool
	Max    int // 同时最多几个人在看（访客）；0 = 不限
}

// Server 接浏览器的那一层。
type Server struct {
	FP       string
	Upstream *url.URL
	// Lookup 按编号找密钥：s:<分享编号> 或 c:<连接码编号>。随时可能被收回，连着的也会定期再问
	Lookup func(id string) (Access, bool)
	// GuestBps 所有访客加起来一秒最多多少字节；0 = 不限
	GuestBps func() float64
	// Guest 把一台设备（App）记成某条分享的访客，见 who.go；false = 记不下了
	Guest func(device, id string) bool
	Logf  func(string, ...any)

	api    *webrtc.API
	conn   net.PacketConn
	addrs  func() core.WebAddrs
	ctx    context.Context
	cl     *http.Client
	mu     sync.Mutex
	peers  map[*peer]bool
	rooms  map[string]*room // 一起看，见 room.go
	speeds map[string]speed // 网页编号 → 上一条连接量到的速度：重连以后接着用，不从零爬
	guests bucket
	knocks chan struct{}
}

func (s *Server) Start(ctx context.Context, conn net.PacketConn, addrs func() core.WebAddrs) error {
	s.ctx, s.conn, s.addrs, s.peers, s.knocks = ctx, conn, addrs, map[*peer]bool{}, make(chan struct{}, 2)
	mux := oneAddr{ice.NewUDPMuxDefault(ice.UDPMuxParams{UDPConn: conn})}
	se := webrtc.SettingEngine{}
	se.SetSCTPMaxReceiveBufferSize(1 << 20)
	// 丢了包、重发的那个又丢了：默认等 1 秒、2 秒、4 秒……越等越久，网页两秒半没声音就当断线重连了。跨洋丢包的线上实测，不翻倍就不再误断
	se.SetSCTPRTOMin(300 * time.Millisecond)
	se.SetSCTPRTOMax(time.Second)
	se.SetSCTPMinCwnd(1 << 20)      // 路上放多少由 pace 管，别让它自带的那套（慢启动、丢一个包减半）再卡一道
	se.SetSCTPFastRtxWnd(256 << 10) // 丢了的一次补齐；默认一次只补一个包
	se.SetICEUDPMux(mux)
	se.SetInterfaceFilter(func(n string) bool { return !virtualIf.MatchString(n) })
	se.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4, webrtc.NetworkTypeUDP6})
	se.SetICETimeouts(5*time.Second, 12*time.Second, 2*time.Second)
	s.api = webrtc.NewAPI(webrtc.WithSettingEngine(se))
	s.cl = &http.Client{Transport: &http.Transport{MaxIdleConnsPerHost: 32, IdleConnTimeout: 60 * time.Second, DisableCompression: true}}
	go s.sweep()
	go s.tidyRooms()
	return nil
}

var virtualIf = regexp.MustCompile(`^(docker|br-|veth|virbr|vmnet|vbox|tun|tap|tailscale|wg|utun|zt)`)

func mac(secret string, parts ...string) string {
	m := hmac.New(sha256.New, []byte(secret))
	m.Write([]byte(strings.Join(parts, "\n")))
	return hex.EncodeToString(m.Sum(nil))
}

type offer struct {
	ID    string   `json:"id"`
	Sid   string   `json:"sid"` // 同一个网页重连时不变：旧的那条马上作废，不当成又来了一个人
	SDPs  []string `json:"sdps"`
	Knock string   `json:"knock"` // 非空：我这边每个目的地换端口，请朝这个地址批量敲门
	Mac   string   `json:"mac"`
	Why   string   `json:"why"` // 重连的原因，只给日志看
}

var whyRe = regexp.MustCompile(`^[a-z]{1,10}$`)

func reject(why string) string { return `{"err":"` + why + `"}` }

// oneAddr：所有网卡共用一个端口时，IPv4、IPv6 各只报一个地址（系统默认出口的那个），其余的由 addCands 写进回话。
// 不这样的话 pion 给每张网卡各建一个候选，却共用同一条收包队列，回包随机落到其中一个头上、和发出去的对不上，
// 网卡多的机器（装了 Docker、虚拟机）要试好几秒才碰对。
type oneAddr struct{ *ice.UDPMuxDefault }

func (m oneAddr) GetListenAddresses() (out []net.Addr) {
	all := m.UDPMuxDefault.GetListenAddresses()
	for _, to := range []string{"192.0.2.1:9", "[2001:4860:4860::8888]:9"} {
		v4 := to[0] != '['
		var ip net.IP
		if c, err := net.Dial("udp", to); err == nil { // UDP 的「连接」只查路由表，不发包
			ip = c.LocalAddr().(*net.UDPAddr).IP
			c.Close()
		} else if !v4 {
			continue // 没有 IPv6 出口
		}
		for _, a := range all {
			if u, ok := a.(*net.UDPAddr); ok && (u.IP.To4() != nil) == v4 && (ip == nil || u.IP.Equal(ip)) {
				out = append(out, u)
				break
			}
		}
	}
	if len(out) == 0 {
		return all
	}
	return out
}

// Answer 处理浏览器交来的一份连接信息。平时就一份；浏览器那头的路由器给每个目的地换端口（很多手机网络是这样）时，
// 它一次开几十个口子、交来几十份，这头往它的公网地址批量敲门——敲中其中一个口子现在用的端口，自家路由器就放它进来了。
func (s *Server) Answer(raw string) string {
	if a, ok := s.who(raw); ok {
		return a
	}
	var o offer
	if json.Unmarshal([]byte(raw), &o) != nil || len(o.SDPs) == 0 || len(o.SDPs) > maxHoles || len(o.Sid) > 64 || len(o.Sid) < 8 {
		return reject("bad")
	}
	ac, ok := s.Lookup(o.ID)
	if !ok {
		return reject("expired")
	}
	if !hmac.Equal([]byte(o.Mac), []byte(mac(ac.Secret, append([]string{"hazel-web/1", s.FP[:min(len(s.FP), 10)], o.ID, o.Sid, o.Knock}, o.SDPs...)...))) {
		return reject("denied")
	}
	s.mu.Lock()
	all, same := map[string]bool{}, map[string]bool{}
	for p := range s.peers {
		if p.up.Load() && p.sid != o.Sid {
			all[p.sid] = true
			if p.id == o.ID {
				same[p.sid] = true
			}
		}
	}
	s.mu.Unlock()
	if len(all) >= maxPeers || (ac.Max > 0 && len(same) >= ac.Max) {
		return reject("busy")
	}
	g := &group{}
	g.won = make(chan struct{})
	sdps := make([]string, len(o.SDPs))
	errs := make(chan error, len(o.SDPs))
	for i, sdp := range o.SDPs {
		go func() {
			ans, err := s.accept(&o, ac, sdp, g)
			sdps[i] = ans
			errs <- err
		}()
	}
	for range o.SDPs {
		if err := <-errs; err != nil {
			g.close(nil)
			s.Logf("浏览器：连接信息不对（%v）", err)
			return reject("bad")
		}
	}
	time.AfterFunc(25*time.Second, func() { g.expire() }) // 没用上的口子不留着
	if ip, err := netip.ParseAddr(o.Knock); err == nil && ip.Is4() && !ip.IsPrivate() && !ip.IsLoopback() && !ip.IsMulticast() && !ip.IsLinkLocalUnicast() {
		go s.knock(ip, g)
	}
	b, _ := json.Marshal(map[string]any{"sdps": sdps, "mac": mac(ac.Secret, append([]string{"hazel-web-answer/1", o.Mac}, sdps...)...)})
	return string(b)
}

// group 是同一次来连的那些口子：通了一个，其余的关掉。
type group struct {
	mu    sync.Mutex
	peers []*peer
	win   *peer
	won   chan struct{}
}

func (g *group) close(win *peer) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.win != nil {
		return
	}
	if win != nil {
		g.win = win
		close(g.won)
	}
	for _, p := range g.peers {
		if p != win {
			go p.close()
		}
	}
}

func (g *group) expire() {
	g.mu.Lock()
	none := g.win == nil
	g.mu.Unlock()
	if none {
		g.close(nil)
	}
}

func (s *Server) knock(ip netip.Addr, g *group) {
	select {
	case s.knocks <- struct{}{}:
		defer func() { <-s.knocks }()
	default: // 同时最多帮两个人敲
		return
	}
	ports, t0 := rand.Perm(65536-1024), time.Now()
	tick := time.NewTicker(10 * time.Millisecond)
	defer tick.Stop()
	for i := 0; i < len(ports) && time.Since(t0) < 9*time.Second; {
		select {
		case <-g.won:
			s.Logf("浏览器：批量敲门 %d 下打通（%d ms）", i, time.Since(t0).Milliseconds())
			return
		case <-s.ctx.Done():
			return
		case <-tick.C:
			for k := 0; k < 15 && i < len(ports); k++ { // 一秒 1500 下
				s.conn.WriteTo([]byte{0}, net.UDPAddrFromAddrPort(netip.AddrPortFrom(ip, uint16(1024+ports[i]))))
				i++
			}
		}
	}
	s.Logf("浏览器：批量敲门没有打通")
}

func (s *Server) accept(o *offer, ac Access, sdp string, g *group) (string, error) {
	pc, err := s.api.NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		return "", err
	}
	p := &peer{s: s, pc: pc, id: o.ID, sid: o.Sid, guest: ac.Guest, reqs: map[uint32]*req{}}
	p.ctx, p.stop = context.WithCancel(s.ctx)
	p.heard.Store(time.Now().UnixMilli())
	g.mu.Lock()
	g.peers = append(g.peers, p)
	g.mu.Unlock()
	s.mu.Lock()
	s.peers[p] = true
	s.mu.Unlock()
	t0 := time.Now()
	pc.OnConnectionStateChange(func(st webrtc.PeerConnectionState) {
		switch st {
		case webrtc.PeerConnectionStateConnected:
			if p.up.Swap(true) {
				return
			}
			g.close(p)
			s.mu.Lock()
			for q := range s.peers {
				if q != p && q.sid == p.sid && q.id == p.id && q.up.Load() {
					go q.close() // 同一个网页换了网络重新连上来
				}
			}
			s.mu.Unlock()
			p.born = time.Now()
			why := ""
			if whyRe.MatchString(o.Why) {
				why = "，重连：" + o.Why
			}
			s.Logf("浏览器：连上了（%s，%d ms%s）", kind(p.guest), time.Since(t0).Milliseconds(), why)
		case webrtc.PeerConnectionStateFailed, webrtc.PeerConnectionStateClosed:
			p.close()
		}
	})
	pc.OnDataChannel(func(dc *webrtc.DataChannel) {
		if dc.Label() == "sync" {
			p.openSync(dc)
			return
		}
		if dc.Label() == "state" {
			p.down.Store(dc)
			return
		}
		if dc.Label() != "http" || p.data != nil {
			return
		}
		p.data = dc
		p.fly.Store(minFly)
		go p.measure(p.s.recall(p.sid))
		dc.OnMessage(func(m webrtc.DataChannelMessage) { p.onMsg(m.Data) })
		dc.OnClose(p.close)
	})
	if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: sdp}); err != nil {
		p.close()
		return "", err
	}
	ans, err := pc.CreateAnswer(nil)
	if err != nil {
		p.close()
		return "", err
	}
	done := webrtc.GatheringCompletePromise(pc)
	if err := pc.SetLocalDescription(ans); err != nil {
		p.close()
		return "", err
	}
	select {
	case <-done:
	case <-time.After(time.Second):
	}
	return addCands(pc.LocalDescription().SDP, s.addrs()), nil
}

func kind(guest bool) string {
	if guest {
		return "访客"
	}
	return "成员"
}

// addCands 补上本机网卡看不到的地址：外网地址、路由器映射的端口、容器外面的局域网地址。
func addCands(sdp string, a core.WebAddrs) string {
	var b strings.Builder
	n := 0
	add := func(ap netip.AddrPort, typ string, prio int) {
		if !ap.IsValid() || strings.Contains(sdp, fmt.Sprintf(" %s %d typ", ap.Addr(), ap.Port())) {
			return
		}
		n++
		tail := ""
		if typ == "srflx" {
			tail = " raddr 0.0.0.0 rport 0"
		}
		fmt.Fprintf(&b, "a=candidate:9%d 1 udp %d %s %d typ %s%s\r\n", n, prio-n, ap.Addr(), ap.Port(), typ, tail)
	}
	for _, x := range a.LAN {
		add(x, "host", 2130706431)
	}
	for _, x := range a.Public {
		add(x, "srflx", 1694498815)
	}
	if i := strings.Index(sdp, "a=end-of-candidates"); i >= 0 {
		return sdp[:i] + b.String() + sdp[i:]
	}
	return sdp + b.String()
}

// sweep：走了的人收拾掉；分享被停、连接码被吊销，连着的也马上断开。
func (s *Server) sweep() {
	t := time.NewTicker(2 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-s.ctx.Done():
			return
		case <-t.C:
		}
		s.mu.Lock()
		list := make([]*peer, 0, len(s.peers))
		for p := range s.peers {
			list = append(list, p)
		}
		s.mu.Unlock()
		for _, p := range list {
			if !p.up.Load() {
				continue
			}
			_, ok := s.Lookup(p.id)
			if !ok || time.Now().UnixMilli()-p.heard.Load() > 45_000 { // 切到后台的网页一分钟才醒一次表，别急着当它走了
				p.close()
			}
		}
	}
}

// ── 一个浏览器 ──

type peer struct {
	s     *Server
	pc    *webrtc.PeerConnection
	id    string
	sid   string
	guest bool
	data  *webrtc.DataChannel
	sync  *webrtc.DataChannel
	down  atomic.Pointer[webrtc.DataChannel] // 一起看的状态走这条，不排队（见 room.go）
	ctx   context.Context
	stop  context.CancelFunc
	up    atomic.Bool
	heard atomic.Int64
	once  sync.Once

	mu   sync.Mutex
	reqs map[uint32]*req
	bkt  bucket
	sent atomic.Int64 // 交给通道的
	born time.Time
	pace speed        // 这条路现在的样子（拿着 mu 读写）
	fly  atomic.Int64 // 路上该放多少：跟着这条路实测的速度和往返时间走
}

type req struct {
	credit int64
	more   chan struct{}
	cancel context.CancelFunc
}

func (p *peer) close() {
	p.once.Do(func() {
		p.stop()
		p.s.mu.Lock()
		delete(p.s.peers, p)
		p.s.mu.Unlock()
		p.s.leaveRoom(p)
		p.s.remember(p)
		go p.pc.Close()
	})
}

type message struct {
	ID     uint32 `json:"id"`
	Path   string `json:"path"`
	Method string `json:"method"`
	Range  string `json:"range"`
	Lang   string `json:"lang"`
	Body   string `json:"body"`
	Credit int64  `json:"credit"`
	Abort  bool   `json:"abort"`
	Ping   int64  `json:"ping"`
}

// 请求：{id, path, …, credit} / {id, credit}（还要这么多）/ {id, abort} / {ping}。
// 回：先一段 JSON 头，再一串 [编号][数据]，最后一个只有编号的空帧
func (p *peer) onMsg(b []byte) {
	p.heard.Store(time.Now().UnixMilli())
	var m message
	if len(b) > 64<<10 || json.Unmarshal(b, &m) != nil {
		return
	}
	if m.Ping != 0 {
		p.data.SendText(fmt.Sprintf(`{"pong":%d}`, m.Ping))
		return
	}
	p.mu.Lock()
	q := p.reqs[m.ID]
	if q == nil {
		if m.Path != "" && len(p.reqs) < 64 {
			ctx, cancel := context.WithCancel(p.ctx)
			q = &req{credit: m.Credit, more: make(chan struct{}, 1), cancel: cancel}
			p.reqs[m.ID] = q
			go p.serve(ctx, &m, q)
		}
		p.mu.Unlock()
		return
	}
	defer p.mu.Unlock()
	if m.Abort {
		q.cancel()
		return
	}
	q.credit += m.Credit
	select {
	case q.more <- struct{}{}:
	default:
	}
}

var passHeaders = []string{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Cache-Control", "Retry-After"}

func (p *peer) serve(ctx context.Context, m *message, q *req) {
	defer func() {
		q.cancel()
		p.mu.Lock()
		delete(p.reqs, m.ID)
		p.mu.Unlock()
	}()
	head := func(status int, h map[string]string) {
		b, _ := json.Marshal(map[string]any{"id": m.ID, "status": status, "headers": h})
		p.data.SendText(string(b))
	}
	end := func() {
		var e [4]byte
		binary.BigEndian.PutUint32(e[:], m.ID)
		p.data.Send(e[:])
	}
	// 只转这两类：带会话的地址，和登录。别的（设置页、管理页）不从浏览器这条路给
	path, _, _ := strings.Cut(m.Path, "?")
	ok := strings.HasPrefix(path, "/k/") || path == "/api/edge/request"
	if p.guest { // 访客连登录也不给：只有他那条分享名下的地址
		ok = strings.HasPrefix(path, "/k/s-"+strings.TrimPrefix(p.id, "s:")+"-")
	}
	if !ok || strings.Contains(path, "..") {
		head(403, nil)
		end()
		return
	}
	method := http.MethodGet
	var body io.Reader
	if m.Method == http.MethodPost {
		method, body = m.Method, strings.NewReader(m.Body)
	}
	r, err := http.NewRequestWithContext(ctx, method, strings.TrimRight(p.s.Upstream.String(), "/")+m.Path, body)
	if err != nil {
		head(400, nil)
		end()
		return
	}
	r.Header.Set("X-Hazel-Remote", "1")
	r.Header.Set("X-Hazel-Web", p.id)
	r.Header.Set("X-Forwarded-For", "web-"+p.sid)
	if m.Range != "" {
		r.Header.Set("Range", m.Range)
	}
	if m.Lang != "" {
		r.Header.Set("Accept-Language", m.Lang)
	}
	if body != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	resp, err := p.s.cl.Do(r)
	if err != nil {
		if ctx.Err() == nil {
			head(502, nil)
			end()
		}
		return
	}
	defer resp.Body.Close()
	h := map[string]string{}
	for _, k := range passHeaders {
		if v := resp.Header.Get(k); v != "" {
			h[k] = v
		}
	}
	head(resp.StatusCode, h)
	src := bufio.NewReaderSize(resp.Body, 256<<10)
	buf := make([]byte, 4+chunk)
	binary.BigEndian.PutUint32(buf, m.ID)
	for {
		n, err := io.ReadFull(src, buf[4:])
		if n > 0 && !p.push(ctx, q, buf[:4+n]) {
			return
		}
		if err == io.EOF || err == io.ErrUnexpectedEOF {
			break
		}
		if err != nil { // 上游断了：不发收尾帧，浏览器那头会按「没收完」处理
			head(502, map[string]string{"X-Broken": "1"})
			return
		}
	}
	end()
}

// push 发一帧：等对方说还要、等余额、等路上腾出地方。
func (p *peer) push(ctx context.Context, q *req, b []byte) bool {
	n := int64(len(b) - 4)
	for {
		p.mu.Lock()
		ok := q.credit > 0
		if ok {
			q.credit -= n
		}
		p.mu.Unlock()
		if ok {
			break
		}
		select {
		case <-q.more:
		case <-ctx.Done():
			return false
		}
	}
	wait := p.bkt.take(float64(n), perPeer)
	if p.guest {
		if lim := p.s.GuestBps(); lim > 0 {
			wait = max(wait, p.s.guests.take(float64(n), lim))
		}
	}
	if wait > 0 {
		select {
		case <-time.After(wait):
		case <-ctx.Done():
			return false
		}
	}
	for int64(p.data.BufferedAmount()) > p.fly.Load() {
		select {
		case <-time.After(time.Millisecond):
		case <-ctx.Done():
			return false
		}
	}
	if ctx.Err() != nil || p.data.Send(bytes.Clone(b)) != nil {
		return false
	}
	p.sent.Add(int64(len(b)))
	return true
}

// speed：一条路多快（字节 / 毫秒）、往返多少毫秒
type speed struct {
	best, rtt float64
	at        time.Time
}

func (s *Server) recall(sid string) speed {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.speeds[sid]
}

// remember 连接结束：速度留给它重连时用，再记一行这次看得怎么样——有人说慢，就看这一行
func (s *Server) remember(p *peer) {
	if p.born.IsZero() {
		return
	}
	p.mu.Lock()
	v := p.pace
	p.mu.Unlock()
	secs := time.Since(p.born).Seconds()
	s.Logf("浏览器：断开（%s，连了 %.0f 秒，传了 %.1f MB，最快 %.0f Mbps，往返 %.0f ms）", kind(p.guest), secs, float64(p.sent.Load())/1e6, v.best*8/1000, v.rtt)
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.speeds == nil {
		s.speeds = map[string]speed{}
	}
	for k, x := range s.speeds {
		if time.Since(x.at) > 5*time.Minute {
			delete(s.speeds, k)
		}
	}
	if v.best > 0 && len(s.speeds) < 1000 {
		s.speeds[p.sid] = v
	}
}

// bucket 限速：先给一段余额放开跑，用完按每秒上限走。返回要等多久。
type bucket struct {
	mu  sync.Mutex
	tok float64
	at  time.Time
}

func (k *bucket) take(n, bps float64) time.Duration {
	k.mu.Lock()
	defer k.mu.Unlock()
	t, top := time.Now(), math.Min(headRoom, bps*2)
	if k.at.IsZero() {
		k.tok = top
	} else {
		k.tok = math.Min(top, k.tok+t.Sub(k.at).Seconds()*bps)
	}
	k.at = t
	if k.tok -= n; k.tok >= 0 {
		return 0
	}
	return time.Duration(-k.tok / bps * 1e9)
}

// pace 边传边量：对方确认了多少（交出去的 − 还排着的）就是这条路的速度；路上只放「一个往返送得完的量」再多一点。
// 放多了会排在瓶颈那里，后面的请求都得跟着等（拖一下进度条，新位置的数据排在旧的后面）。
func (p *peer) measure(was speed) {
	type sample struct{ at, acked float64 }
	var hist []sample
	var rates []float64
	rtt, tick := 0.0, time.NewTicker(25*time.Millisecond)
	if was.best > 0 { // 重连：先按上次的一半放，几十毫秒后就换成这条路自己量到的
		rates = append(rates, was.best/2)
		p.fly.Store(int64(math.Min(maxFly, math.Max(minFly, was.best/2*was.rtt*1.5+48<<10))))
	}
	defer tick.Stop()
	for n := 0; ; n++ {
		select {
		case <-p.ctx.Done():
			return
		case <-tick.C:
		}
		if n%8 == 0 {
			for _, st := range p.pc.GetStats() {
				if c, ok := st.(webrtc.SCTPTransportStats); ok && c.SmoothedRoundTripTime > 0 {
					if r := c.SmoothedRoundTripTime * 1000; rtt == 0 || r < rtt {
						rtt = r
					} else {
						rtt += (r - rtt) * 0.002
					}
				}
			}
		}
		if rtt == 0 {
			continue
		}
		t, acked := float64(time.Now().UnixMicro())/1000, float64(p.sent.Load())-float64(p.data.BufferedAmount())
		hist = append(hist, sample{t, acked})
		span := math.Max(rtt, 50)
		for len(hist) > 2 && t-hist[1].at > span {
			hist = hist[1:]
		}
		if d := t - hist[0].at; d >= span*0.8 {
			rates = append(rates, (acked-hist[0].acked)/d)
			if len(rates) > 60 {
				rates = rates[1:]
			}
		}
		best := 0.0
		for _, r := range rates {
			best = math.Max(best, r)
		}
		p.fly.Store(int64(math.Min(maxFly, math.Max(minFly, best*rtt*1.5+48<<10))))
		p.mu.Lock()
		p.pace = speed{best: best, rtt: rtt, at: time.Now()}
		p.mu.Unlock()
	}
}
