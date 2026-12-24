package core

import (
	"context"
	"errors"
	"math/rand/v2"
	"net"
	"net/netip"
	"strings"
	"sync"
	"time"

	"github.com/quic-go/quic-go"
)

// 这一侧所在网络对 UDP 的处理方式，决定打洞该怎么打。
const (
	NATOpen    = "open"    // 外面看到的地址就是本机地址：没有地址转换
	NATEasy    = "easy"    // 不管发给谁，外面看到的都是同一个端口：普通打洞就行
	NATHard    = "hard"    // 每个目的地换一个端口：对方不知道该往哪个端口发，要靠批量探测
	NATBlocked = "blocked" // UDP 探测全无应答：这个网络多半封了 UDP
	NATUnknown = "unknown" // 只有一台探测服务器应答，分不出 easy / hard
)

// NATInfo 是一次探测的结论。
type NATInfo struct {
	Kind  string
	Addr  netip.AddrPort // 外面看到的地址（第一台应答的服务器看到的）
	Ports []uint16       // 各台探测服务器看到的端口，按服务器顺序；没应答的是 0
}

// Classify 用同一个端口同时问几台探测服务器（至少两台、IP 不同才分得出 easy / hard）。
func (e *Endpoint) Classify(ctx context.Context, servers []string) NATInfo {
	ctx, cancel := context.WithTimeout(ctx, 1000*time.Millisecond)
	defer cancel()
	got := make([]netip.AddrPort, len(servers))
	var wg sync.WaitGroup
	for i, s := range servers {
		wg.Add(1)
		go func() {
			defer wg.Done()
			sa, err := net.ResolveUDPAddr("udp4", strings.TrimSpace(s))
			if err != nil {
				return
			}
			if ap, err := e.Reflexive(ctx, sa); err == nil {
				got[i] = ap
			}
		}()
	}
	wg.Wait()
	info := NATInfo{Kind: NATBlocked, Ports: make([]uint16, len(servers))}
	n, same := 0, true
	for i, ap := range got {
		if !ap.IsValid() {
			continue
		}
		info.Ports[i] = ap.Port()
		if n == 0 {
			info.Addr = ap
		} else if ap.Port() != info.Addr.Port() || ap.Addr() != info.Addr.Addr() {
			same = false
		}
		n++
	}
	switch {
	case n == 0:
	case !same:
		info.Kind = NATHard
	case isLocalAddr(info.Addr.Addr()):
		info.Kind = NATOpen
	case n == 1:
		info.Kind = NATUnknown
	default:
		info.Kind = NATEasy
	}
	return info
}

func isLocalAddr(a netip.Addr) bool {
	for _, c := range LocalCandidates(1) {
		if c.Addr() == a {
			return true
		}
	}
	return false
}

// predictPorts：有些 hard 型路由器按固定步长给每个新目的地分端口。两次探测的端口差很小时，
// 猜接下来的几个端口，让对方也朝它们打洞（猜错没有代价）。
func predictPorts(info NATInfo) []netip.AddrPort {
	var ps []int
	for _, p := range info.Ports {
		if p != 0 {
			ps = append(ps, int(p))
		}
	}
	if info.Kind != NATHard || len(ps) < 2 {
		return nil
	}
	lo, hi := ps[0], ps[0]
	for _, p := range ps {
		lo, hi = min(lo, p), max(hi, p)
	}
	step := (hi - lo) / (len(ps) - 1)
	if step < 1 || step > 16 {
		return nil
	}
	var out []netip.AddrPort
	for k := 1; k <= 24; k++ {
		if p := hi + k*step; p < 65536 {
			out = append(out, netip.AddrPortFrom(info.Addr.Addr(), uint16(p)))
		}
		if p := lo - k*step; k <= 4 && p > 1024 {
			out = append(out, netip.AddrPortFrom(info.Addr.Addr(), uint16(p)))
		}
	}
	return out
}

// 批量探测的规模：hard 一侧同时开 sprayOpen 个端口，另一侧朝它的 IP 随机试 sprayProbes 个端口。
// 命中至少一个的概率是 1-(1-开/64512)^试：256 开 + 2048 试 ≈ 99.97%。
const (
	sprayOpen   = 256
	sprayProbes = 2048
	sprayTime   = 4 * time.Second
)

// Spray 朝 ip 的 n 个随机端口各发一个打洞包，在 d 时间内均匀发完。对方是 hard 型时用：
// 它开了很多端口等着，我们碰上其中任何一个，那条路就通了。
func (e *Endpoint) Spray(ctx context.Context, ip netip.Addr, n int, d time.Duration) {
	ping := append(append([]byte{}, punchMark...), punchPing)
	perm := rand.Perm(65536 - 1024)
	if n > len(perm) {
		n = len(perm)
	}
	const burst = 16
	gap := d / time.Duration(n/burst+1)
	for i := 0; i < n; i++ {
		e.Tr.WriteTo(ping, net.UDPAddrFromAddrPort(netip.AddrPortFrom(ip, uint16(1024+perm[i]))))
		if i%burst == burst-1 {
			select {
			case <-time.After(gap):
			case <-ctx.Done():
				return
			}
		}
	}
}

// PunchMany 是 hard 一侧的做法：同时开 n 个端口，每个都朝 targets 发打洞包（于是在自己的路由器上占住 n 个外部端口），
// 等对方的批量探测碰上其中一个。返回第一个收到对端打洞包的端口，以及对端地址；其余端口关闭。
func PunchMany(ctx context.Context, n int, targets []netip.AddrPort, d time.Duration) (*net.UDPConn, netip.AddrPort, error) {
	if len(targets) == 0 {
		return nil, netip.AddrPort{}, errors.New("没有可打洞的公网地址")
	}
	ctx, cancel := context.WithTimeout(ctx, d)
	defer cancel()
	type hit struct {
		pc *net.UDPConn
		ap netip.AddrPort
	}
	win := make(chan hit, 1)
	var socks []*net.UDPConn
	for i := 0; i < n; i++ {
		pc, err := net.ListenUDP("udp", &net.UDPAddr{})
		if err != nil {
			break // 开不了那么多就用已有的
		}
		socks = append(socks, pc)
	}
	if len(socks) == 0 {
		return nil, netip.AddrPort{}, errors.New("开不了端口")
	}
	ping := append(append([]byte{}, punchMark...), punchPing)
	pong := append(append([]byte{}, punchMark...), punchPong)
	for _, pc := range socks {
		go func() {
			buf := make([]byte, 64)
			for {
				k, from, err := pc.ReadFromUDPAddrPort(buf)
				if err != nil {
					return
				}
				if k == len(punchMark)+1 && string(buf[:len(punchMark)]) == string(punchMark) {
					if buf[len(punchMark)] == punchPing {
						pc.WriteToUDPAddrPort(pong, from)
					}
					select {
					case win <- hit{pc, netip.AddrPortFrom(from.Addr().Unmap(), from.Port())}:
					default:
					}
					return
				}
			}
		}()
	}
	closeAll := func(keep *net.UDPConn) {
		for _, pc := range socks {
			if pc != keep {
				pc.Close()
			}
		}
	}
	tick := time.NewTicker(500 * time.Millisecond)
	defer tick.Stop()
	for {
		for _, pc := range socks { // 反复发：既占住端口，也让对方的回包能进来
			for _, t := range targets {
				pc.WriteToUDPAddrPort(ping, t)
			}
		}
		select {
		case h := <-win:
			closeAll(h.pc)
			return h.pc, h.ap, nil
		case <-ctx.Done():
			closeAll(nil)
			return nil, netip.AddrPort{}, errors.New("批量探测没有命中")
		case <-tick.C:
		}
	}
}

// NewEndpointConn 把一个已经打通的 UDP 端口变成 Endpoint（之后 QUIC 就跑在它上面）。
func NewEndpointConn(ctx context.Context, pc net.PacketConn) *Endpoint {
	e := &Endpoint{
		Tr:    &quic.Transport{Conn: pc},
		stun:  map[string]chan netip.AddrPort{},
		seen:  make(chan netip.AddrPort, 64),
		known: map[netip.AddrPort]bool{},
	}
	go e.loop(ctx)
	return e
}

// publicOnly 留下公网地址（批量探测只对公网地址有意义）。
func publicOnly(c []netip.AddrPort) []netip.AddrPort {
	var out []netip.AddrPort
	for _, a := range c {
		if ip := a.Addr(); ip.Is4() && !ip.IsPrivate() && !ip.IsLoopback() && !ip.IsLinkLocalUnicast() {
			out = append(out, a)
		}
	}
	return out
}
