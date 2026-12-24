package core

import (
	"context"
	"errors"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"time"
)

// Host 是服务器一侧的全部：监听、保持外部地址、端口映射、连着牵线服务、配合设备打洞。
type Host struct {
	ID       *Identity
	Broker   BrokerAddr
	Upstream *url.URL // 本机的 Hazel 服务
	Allow    func(deviceFP string) bool
	Member   func(deviceFP string) bool                  // 可空（= Allow）：是不是配过对的。能连、但还不是成员的（拿分享链接来的访客）带着配对证明来，照样给它配对
	Pair     func(deviceFP, proof string) (bool, string) // 可空：没授权的设备带着配对证明来时调用
	Listen   string                                      // UDP，例如 ":17681"
	TCP      string                                      // TCP 退路的监听地址；空 = 不开
	Stun     string                                      // 逗号分隔，至少两台才能判断网络类型
	Map      bool                                        // 向路由器申请端口映射
	Logf     func(format string, a ...any)
	Extra    func() []netip.Addr // 可空：本机网卡上看不到、但设备能用来找到这台服务器的地址（容器里看不到宿主机的局域网 IP）
	OnStatus func(HostStatus)    // 可空：状态有变化时调用
	Web      WebHost             // 可空：浏览器直连（分享的网页）那一层
	// 可空：每个请求先过它（按设备限制能到哪），放行就交给 next
	Gate func(deviceFP string, w http.ResponseWriter, r *http.Request, next http.Handler)

	online bool
	last   HostStatus

	mu             sync.Mutex
	nat            NATInfo
	mapUDP, mapTCP uint16
}

// WebHost 是接浏览器的那一层。它要用到 WebRTC 库，所以单独放在 cmd/hazel-net 里，App 用的网络内核不带它。
type WebHost interface {
	Start(ctx context.Context, conn net.PacketConn, addrs func() WebAddrs) error
	Answer(offer string) string // 浏览器经牵线服务交来的话 → 回话
}

// WebAddrs：浏览器可以从哪些地址找到这台服务器。
type WebAddrs struct {
	Public []netip.AddrPort // 外网看到的地址、路由器上映射的端口
	LAN    []netip.AddrPort // 本机网卡看不到的局域网地址（容器里）
}

// HostStatus 给管理界面看。
type HostStatus struct {
	FP     string `json:"fp"`
	Online bool   `json:"online"`        // 连着牵线服务
	NAT    string `json:"nat,omitempty"` // 所在网络的类型
	Port   int    `json:"port"`
	MapUDP bool   `json:"map_udp,omitempty"` // 路由器上有端口映射
	MapTCP bool   `json:"map_tcp,omitempty"`
}

// notify 持锁调用。
func (h *Host) notify(port int) {
	st := HostStatus{FP: h.ID.Fingerprint(), Online: h.online, NAT: h.nat.Kind, Port: port, MapUDP: h.mapUDP != 0, MapTCP: h.mapTCP != 0}
	if st != h.last && h.OnStatus != nil {
		h.last = st
		go h.OnStatus(st)
	}
}

func (h *Host) logf(f string, a ...any) {
	if h.Logf != nil {
		h.Logf(f, a...)
	}
}

func (h *Host) member(dev string) bool {
	if h.Member != nil {
		return h.Member(dev)
	}
	return h.Allow(dev)
}

// pairLogged：握手里带着配对证明来的设备（没经过牵线服务）。
func (h *Host) pairLogged(device, proof string) (bool, string) {
	if h.Pair == nil {
		return false, ""
	}
	ok, why := h.Pair(device, proof)
	h.logf("直接配对：设备 %s… → %s", device[:6], why)
	return ok, why
}

func (h *Host) Run(ctx context.Context) error {
	ep, err := NewEndpoint(ctx, h.Listen)
	if err != nil {
		return err
	}
	defer ep.Close()
	tlsConf := h.ID.ServerTLS(h.member, func(dev, proof string) (bool, string) {
		if proof != "" {
			if ok, why := h.pairLogged(dev, proof); ok {
				return ok, why
			}
		}
		return h.Allow(dev), "访客"
	})
	StillAllowed = h.Allow
	up := h.handler()
	tcpPort := 0
	if h.TCP != "" {
		ln, err := (&net.ListenConfig{KeepAlive: tcpKeepAlive}).Listen(ctx, "tcp", h.TCP)
		if err != nil {
			return err
		}
		tcpPort = ln.Addr().(*net.TCPAddr).Port
		go serveTCP(ctx, ln, tlsConf, up)
	}
	h.logf("监听 udp :%d tcp :%d → %s", ep.LocalPort(), tcpPort, h.Upstream)
	h.mu.Lock()
	h.notify(ep.LocalPort())
	h.mu.Unlock()

	go func() { // 定期探测：既得到外部地址和网络类型，也让路由器上的映射保持不过期
		prev := ""
		for ctx.Err() == nil {
			if h.Stun != "" {
				n := ep.Classify(ctx, strings.Split(h.Stun, ","))
				h.mu.Lock()
				h.nat = n
				h.notify(ep.LocalPort())
				h.mu.Unlock()
				if n.Kind != prev {
					h.logf("网络类型：%s（各探测服务器看到的端口 %v，本地端口 %d）", n.Kind, n.Ports, ep.LocalPort())
					prev = n.Kind
				}
			}
			select {
			case <-ctx.Done():
			case <-time.After(15 * time.Second):
			}
		}
	}()
	if h.Map {
		keep := func(proto string, port int, dst *uint16) {
			prev := ""
			KeepMapped(ctx, proto, uint16(port), func(m *Mapping, err error) {
				now := "失败"
				h.mu.Lock()
				*dst = 0
				if err == nil {
					*dst, now = m.External, m.Method
				}
				h.notify(ep.LocalPort())
				h.mu.Unlock()
				if now != prev {
					h.logf("端口映射 %s：%s", proto, now)
					prev = now
				}
			})
		}
		go keep("udp", ep.LocalPort(), &h.mapUDP)
		if tcpPort != 0 {
			go keep("tcp", tcpPort, &h.mapTCP)
		}
	}
	go func() {
		for ap := range ep.Seen() {
			kind := "公网"
			if a := ap.Addr(); a.IsPrivate() || a.IsLinkLocalUnicast() || a.IsLoopback() {
				kind = "局域网"
			}
			h.logf("收到对端打洞包，来源=%s，来源端口 %d", kind, ap.Port())
		}
	}()
	go serve(ctx, ep.Masked(), tlsConf, up, false)
	go serve(ctx, ep.Tr, tlsConf, up, false)
	var onWeb func(string) string
	if h.Web != nil {
		err := h.Web.Start(ctx, ep.WebConn(), func() WebAddrs {
			h.mu.Lock()
			nat, mapUDP := h.nat, h.mapUDP
			h.mu.Unlock()
			var a WebAddrs
			if nat.Addr.IsValid() {
				a.Public = append(a.Public, nat.Addr)
				if mapUDP != 0 && mapUDP != nat.Addr.Port() {
					a.Public = append(a.Public, netip.AddrPortFrom(nat.Addr.Addr(), mapUDP))
				}
			}
			if h.Extra != nil {
				for _, ip := range h.Extra() {
					a.LAN = append(a.LAN, netip.AddrPortFrom(ip, uint16(ep.LocalPort())))
				}
			}
			return a
		})
		if err != nil {
			h.logf("浏览器直连没有启用：%v", err)
		} else {
			onWeb = h.Web.Answer
		}
	}

	sprays := make(chan struct{}, 2) // 同时最多帮两台设备做批量探测
	AnnounceOffer(ctx, h.Broker, h.ID, func(device string, o Offer) (Offer, bool) {
		if !h.member(device) {
			ok, why := false, "没有配对证明"
			if h.Pair != nil && o.Pair != "" {
				ok, why = h.Pair(device, o.Pair)
			}
			if !ok && h.Allow(device) {
				ok, why = true, "访客"
			}
			h.logf("牵线：未授权设备 %s… → %s", device[:6], why)
			if !ok {
				return Offer{}, false
			}
		}
		h.mu.Lock()
		nat, mapUDP, mapTCP := h.nat, h.mapUDP, h.mapTCP
		h.mu.Unlock()
		mine := Offer{NAT: nat.Kind, UDP: LocalCandidates(ep.LocalPort())}
		if tcpPort != 0 {
			mine.TCP = LocalCandidates(tcpPort)
		}
		if h.Extra != nil {
			for _, ip := range h.Extra() {
				mine.UDP = append(mine.UDP, netip.AddrPortFrom(ip, uint16(ep.LocalPort())))
				if tcpPort != 0 {
					mine.TCP = append(mine.TCP, netip.AddrPortFrom(ip, uint16(tcpPort)))
				}
			}
		}
		if nat.Addr.IsValid() {
			mine.UDP = append([]netip.AddrPort{nat.Addr}, mine.UDP...)
			if mapUDP != 0 && mapUDP != nat.Addr.Port() {
				mine.UDP = append(mine.UDP, netip.AddrPortFrom(nat.Addr.Addr(), mapUDP))
			}
			if mapTCP != 0 {
				mine.TCP = append([]netip.AddrPort{netip.AddrPortFrom(nat.Addr.Addr(), mapTCP)}, mine.TCP...)
			}
		}
		how := "普通打洞"
		go ep.Punch(ctx, o.UDP, 20*time.Second)
		switch {
		case len(o.Hard) > 0 && nat.Kind != NATHard:
			// 设备是 hard 型：它开了一批端口，朝它的 IP 批量探测
			how = "批量探测（设备会换端口）"
			go func() {
				select {
				case sprays <- struct{}{}:
					defer func() { <-sprays }()
				case <-ctx.Done():
					return
				}
				for _, ip := range o.Hard {
					ep.Spray(ctx, ip, sprayProbes, sprayTime)
				}
			}()
		case nat.Kind == NATHard && o.NAT != NATHard && o.NAT != NATBlocked && nat.Addr.IsValid():
			// 我是 hard 型：开一批端口朝设备打洞，等设备的批量探测碰上其中一个，然后就在那个端口上接它的连接
			how = "开一批端口等设备探测（本机会换端口）"
			mine.Hard = []netip.Addr{nat.Addr.Addr()}
			go func() {
				pc, _, err := PunchMany(ctx, sprayOpen, publicOnly(o.UDP), sprayTime+3*time.Second)
				if err != nil {
					h.logf("批量探测：没有命中")
					return
				}
				e2 := NewEndpointConn(ctx, pc)
				defer e2.Close()
				serveOnce(ctx, e2.Tr, tlsConf, up)
			}()
		case nat.Kind == NATHard && o.NAT == NATHard:
			how = "两边都会换端口，打洞多半不通"
		}
		if o.Obs.IsValid() && o.bport != 0 && (o.NAT == NATBlocked || o.NAT == "") {
			// 设备那边 UDP 不通：两边同时发起 TCP 连接
			how += " + TCP 打洞"
			go func() {
				if err := servePunchedTCP(ctx, o.bport, o.Obs, tlsConf, up, nat.Kind == NATHard); err != nil {
					h.logf("TCP 打洞：没有连上（%v）", errShort(err))
				}
			}()
		}
		h.logf("牵线：设备来连（设备网络 %s，本机网络 %s，设备候选 %d 个）→ %s", orq(o.NAT), orq(nat.Kind), len(o.UDP), how)
		return mine, true
	}, onWeb, func(on bool) {
		h.logf("牵线服务在线=%v", on)
		h.mu.Lock()
		h.online = on
		h.notify(ep.LocalPort())
		h.mu.Unlock()
	})
	return nil
}

func orq(s string) string {
	if s == "" {
		return "?"
	}
	return s
}

// errShort 去掉错误里的地址（日志里不留对端 IP）。
func errShort(err error) string {
	var op *net.OpError
	if errors.As(err, &op) && op.Err != nil {
		return op.Op + ": " + op.Err.Error()
	}
	return err.Error()
}
