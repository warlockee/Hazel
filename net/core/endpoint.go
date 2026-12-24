package core

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"net"
	"net/netip"
	"sync"
	"time"

	"github.com/quic-go/quic-go"
)

const stunMagic = 0x2112A442

// 打洞包：首字节高两位为 0（quic-go 据此当作非 QUIC 包），后面是固定标记。
// 它不携带任何秘密，只用来在两边的 NAT 上打开通路；身份校验全在随后的 QUIC 握手里。
var punchMark = []byte{0x00, 'H', 'Z', 'P', '1'}

const (
	punchPing = 1
	punchPong = 2
)

// Endpoint 是一个本地 UDP 端口：QUIC、STUN 探测、打洞包都走它。
type Endpoint struct {
	Tr *quic.Transport

	mu    sync.Mutex
	stun  map[string]chan netip.AddrPort
	hold  time.Time           // 在这之前不朝外网地址拨：先让换了外形的那个口子试（见 mask.go）
	seen  chan netip.AddrPort // 收到过打洞包的对端地址（实际观察到的，可能与对方自报的不同）
	known map[netip.AddrPort]bool
	mask  *maskSide // 非空：也接换了外形的连接（见 mask.go）
	web   *webConn  // 非空：浏览器直连（WebRTC）也走这个端口
}

// webConn 把同一个 UDP 端口借给浏览器直连用：WebRTC 的包（STUN 请求、DTLS）首字节高两位都是 0，quic-go 会当成非 QUIC 包交出来，
// loop 认完自己的探测和打洞包，剩下的都给它。这样用户不用多开一个端口，局域网里（容器映射的就是这个端口）也连得上
type webConn struct {
	e    *Endpoint
	in   chan webPacket
	done chan struct{}
	once sync.Once
}

type webPacket struct {
	b    []byte
	from *net.UDPAddr
}

// WebConn 给浏览器直连那一层用的连接；一个端口只借一次。
func (e *Endpoint) WebConn() net.PacketConn {
	c := &webConn{e: e, in: make(chan webPacket, 1024), done: make(chan struct{})}
	e.mu.Lock()
	e.web = c
	e.mu.Unlock()
	return c
}

func (c *webConn) ReadFrom(b []byte) (int, net.Addr, error) {
	select {
	case p := <-c.in:
		return copy(b, p.b), p.from, nil
	case <-c.done:
		return 0, nil, net.ErrClosed
	}
}
func (c *webConn) WriteTo(b []byte, to net.Addr) (int, error) { return c.e.Tr.WriteTo(b, to) }
func (c *webConn) Close() error                               { c.once.Do(func() { close(c.done) }); return nil }
func (c *webConn) LocalAddr() net.Addr                        { return c.e.Tr.Conn.LocalAddr() }
func (c *webConn) SetDeadline(time.Time) error                { return nil }
func (c *webConn) SetReadDeadline(time.Time) error            { return nil }
func (c *webConn) SetWriteDeadline(time.Time) error           { return nil }

// NewEndpoint 绑定 addr（如 ":17681" 或 ":0"）并开始分拣非 QUIC 包。
func NewEndpoint(ctx context.Context, addr string) (*Endpoint, error) {
	ua, err := net.ResolveUDPAddr("udp", addr)
	if err != nil {
		return nil, err
	}
	pc, err := net.ListenUDP("udp", ua)
	if err != nil {
		return nil, err
	}
	e := &Endpoint{
		Tr:    &quic.Transport{Conn: pc},
		stun:  map[string]chan netip.AddrPort{},
		seen:  make(chan netip.AddrPort, 64),
		known: map[netip.AddrPort]bool{},
	}
	go e.loop(ctx)
	return e, nil
}

func (e *Endpoint) LocalPort() int { return e.Tr.Conn.LocalAddr().(*net.UDPAddr).Port }

func (e *Endpoint) Close() error {
	e.Tr.Close()
	return e.Tr.Conn.Close()
}

func (e *Endpoint) loop(ctx context.Context) {
	buf := make([]byte, 2048)
	for {
		n, from, err := e.Tr.ReadNonQUICPacket(ctx, buf)
		if err != nil {
			return
		}
		b := buf[:n]
		ua, ok := from.(*net.UDPAddr)
		if !ok {
			continue
		}
		e.mu.Lock()
		mask := e.mask
		e.mu.Unlock()
		if mask != nil {
			if in, ok := unmask(b); ok {
				mask.give(in, ua)
				continue
			}
		}
		ap := ua.AddrPort()
		ap = netip.AddrPortFrom(ap.Addr().Unmap(), ap.Port())
		switch {
		case len(b) == len(punchMark)+1 && string(b[:len(punchMark)]) == string(punchMark):
			if b[len(punchMark)] == punchPing {
				e.Tr.WriteTo(append(append([]byte{}, punchMark...), punchPong), ua)
			}
			e.mu.Lock()
			first := !e.known[ap]
			e.known[ap] = true
			e.mu.Unlock()
			if first {
				select {
				case e.seen <- ap:
				default:
				}
			}
		case len(b) >= 20 && binary.BigEndian.Uint16(b) == 0x0101:
			e.mu.Lock()
			ch := e.stun[string(b[8:20])]
			e.mu.Unlock()
			if ch != nil {
				if got, ok := parseStun(b); ok {
					select {
					case ch <- got:
					default:
					}
				}
				continue
			}
			e.toWeb(b, ua)
		default:
			e.toWeb(b, ua)
		}
	}
}

func (e *Endpoint) toWeb(b []byte, from *net.UDPAddr) {
	e.mu.Lock()
	w := e.web
	e.mu.Unlock()
	if w == nil {
		return
	}
	ip := from.IP
	if v4 := ip.To4(); v4 != nil {
		ip = v4 // 双栈套接字给的 IPv4 来源写成 ::ffff:x.x.x.x，WebRTC 那层会当成 IPv6，对不上号
	}
	select {
	case w.in <- webPacket{append([]byte(nil), b...), &net.UDPAddr{IP: ip, Port: from.Port, Zone: from.Zone}}:
	default: // 收不过来就丢，上层会重发
	}
}

// Seen 给出收到过打洞包的对端地址：能收到，说明这条路径至少单向已通。
func (e *Endpoint) Seen() <-chan netip.AddrPort { return e.seen }

// Reflexive 询问 STUN 服务器“外面看到我的地址是什么”，用的就是 QUIC 的那个端口。
func (e *Endpoint) Reflexive(ctx context.Context, server net.Addr) (netip.AddrPort, error) {
	req := make([]byte, 20)
	binary.BigEndian.PutUint16(req[0:], 0x0001)
	binary.BigEndian.PutUint32(req[4:], stunMagic)
	rand.Read(req[8:20])
	ch := make(chan netip.AddrPort, 1)
	e.mu.Lock()
	e.stun[string(req[8:20])] = ch
	e.mu.Unlock()
	defer func() {
		e.mu.Lock()
		delete(e.stun, string(req[8:20]))
		e.mu.Unlock()
	}()
	for try := 0; try < 6; try++ {
		if _, err := e.Tr.WriteTo(req, server); err != nil {
			return netip.AddrPort{}, err
		}
		select {
		case ap := <-ch:
			return ap, nil
		case <-time.After(200 * time.Millisecond):
		case <-ctx.Done():
			return netip.AddrPort{}, ctx.Err()
		}
	}
	return netip.AddrPort{}, errors.New("STUN 无应答")
}

// Punch 在 d 时间内反复向 addrs 发打洞包：前 2 秒每 50 毫秒一次，之后每 500 毫秒一次。
func (e *Endpoint) Punch(ctx context.Context, addrs []netip.AddrPort, d time.Duration) {
	ping := append(append([]byte{}, punchMark...), punchPing)
	start := time.Now()
	for time.Since(start) < d && ctx.Err() == nil {
		for _, a := range addrs {
			e.Tr.WriteTo(ping, net.UDPAddrFromAddrPort(a))
		}
		gap := 50 * time.Millisecond
		if time.Since(start) > 2*time.Second {
			gap = 500 * time.Millisecond
		}
		select {
		case <-time.After(gap):
		case <-ctx.Done():
		}
	}
}

func parseStun(b []byte) (netip.AddrPort, bool) {
	tid := b[8:20]
	for i := 20; i+4 <= len(b); {
		t, l := binary.BigEndian.Uint16(b[i:]), int(binary.BigEndian.Uint16(b[i+2:]))
		v := b[i+4:]
		if l > len(v) {
			break
		}
		v = v[:l]
		if t == 0x0020 && l >= 8 { // XOR-MAPPED-ADDRESS
			port := binary.BigEndian.Uint16(v[2:]) ^ uint16(stunMagic>>16)
			if v[1] == 0x01 {
				var a [4]byte
				binary.BigEndian.PutUint32(a[:], binary.BigEndian.Uint32(v[4:])^stunMagic)
				return netip.AddrPortFrom(netip.AddrFrom4(a), port), true
			}
			if v[1] == 0x02 && l >= 20 {
				var a [16]byte
				key := append(binary.BigEndian.AppendUint32(nil, stunMagic), tid...)
				for k := range a {
					a[k] = v[4+k] ^ key[k]
				}
				return netip.AddrPortFrom(netip.AddrFrom16(a), port), true
			}
		}
		i += 4 + l + (4-l%4)%4
	}
	return netip.AddrPort{}, false
}

// DialResult 记录一次竞速的结果，供诊断用。
type DialResult struct {
	Client  *Client
	Winner  netip.AddrPort
	Via     string // "direct" = 直接拨通候选地址；"punch" = 先收到对端打洞包再拨通
	Elapsed time.Duration
	Ep      *Endpoint // 非空：连接跑在这个新端口上（批量探测打通的），调用方负责关
}

// DialRace 同时尝试所有候选：一边发打洞包，一边对每个候选（以及实际观察到的对端地址）发起 QUIC 握手，
// 第一条握手完成且身份校验通过的胜出。
func (e *Endpoint) DialRace(ctx context.Context, cands []netip.AddrPort, id *Identity, serverFP string, wait time.Duration) (*DialResult, error) {
	ctx, cancel := context.WithTimeout(ctx, wait)
	defer cancel()
	start := time.Now()
	go e.Punch(ctx, cands, wait)

	type res struct {
		c   *Client
		ap  netip.AddrPort
		via string
		err error
	}
	out := make(chan res, 32)
	tried := map[netip.AddrPort]bool{}
	pending := 0
	dial := func(ap netip.AddrPort, via string) {
		if tried[ap] {
			return
		}
		tried[ap] = true
		pending++
		go func() {
			if d := time.Until(e.hold); d > 0 && isWAN(ap) {
				select {
				case <-time.After(d):
				case <-ctx.Done():
					out <- res{nil, ap, via, ctx.Err()}
					return
				}
			}
			c, err := Dial(ctx, e.Tr, net.UDPAddrFromAddrPort(ap), id.ClientTLS(serverFP))
			out <- res{c, ap, via, err}
		}()
	}
	for _, a := range cands {
		dial(a, "direct")
	}
	var lastErr error = errors.New("没有候选地址")
	for {
		select {
		case ap := <-e.seen:
			// 对端的包到了：洞已经打开。此前对同一地址的握手可能还在等 1 秒重传，这里无法加速它，
			// 但如果这是一个新地址（对端经过了会换端口的 NAT），立刻拨它。
			dial(ap, "punch")
		case r := <-out:
			pending--
			if r.err == nil {
				cancelOthers := func() {
					for pending > 0 {
						if x := <-out; x.err == nil {
							x.c.Close()
						}
						pending--
					}
				}
				go cancelOthers()
				return &DialResult{Client: r.c, Winner: r.ap, Via: r.via, Elapsed: time.Since(start)}, nil
			}
			lastErr = r.err
			if errors.Is(r.err, ErrWrongServer) {
				return nil, r.err
			}
		case <-ctx.Done():
			return nil, lastErr
		}
	}
}

// StunReply 给一个 STUN Binding 请求生成应答（XOR-MAPPED-ADDRESS = from）；不是这种请求返回 nil。
func StunReply(req []byte, from netip.AddrPort) []byte {
	if len(req) < 20 || binary.BigEndian.Uint16(req) != 0x0001 || binary.BigEndian.Uint32(req[4:]) != stunMagic {
		return nil
	}
	ip := from.Addr().Unmap()
	out := make([]byte, 20, 44)
	binary.BigEndian.PutUint16(out[0:], 0x0101)
	binary.BigEndian.PutUint32(out[4:], stunMagic)
	copy(out[8:20], req[8:20])
	port := from.Port() ^ uint16(stunMagic>>16)
	if ip.Is4() {
		a := ip.As4()
		out = append(out, 0x00, 0x20, 0x00, 0x08, 0x00, 0x01, byte(port>>8), byte(port))
		out = binary.BigEndian.AppendUint32(out, binary.BigEndian.Uint32(a[:])^stunMagic)
	} else {
		a := ip.As16()
		key := append(binary.BigEndian.AppendUint32(nil, stunMagic), req[8:20]...)
		out = append(out, 0x00, 0x20, 0x00, 0x14, 0x00, 0x02, byte(port>>8), byte(port))
		for k := range a {
			out = append(out, a[k]^key[k])
		}
	}
	binary.BigEndian.PutUint16(out[2:], uint16(len(out)-20))
	return out
}
