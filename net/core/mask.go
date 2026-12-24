package core

// 换个外形：有的网络（2026-12 国内实测）会随机掐断长得像 QUIC 的 UDP 流——28 次只连上 4 次，连上的传两三 MB 也会断；
// 网页看片走的 WebRTC 在同一条路上连传几分钟都没事。所以走外网时，把 QUIC 包套上 WebRTC 数据包（DTLS 记录）的外形再发：
//
//	[0x17 类型][0xFE 0xFD 版本][纪元 2 字节][序号 6 字节][长度 2 字节] [4 字节记号][原来的包，和序号算出来的流异或]
//
// 这不是加密：里面本来就是 QUIC（TLS 1.3，双方按指纹互认），安全性不靠它。局域网里不用，照旧走能成批收发的那条快路。

import (
	"context"
	"encoding/binary"
	"math/rand/v2"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"

	"github.com/quic-go/quic-go"
)

const maskHead = 13 + 4

func mix(x uint64) uint64 { // splitmix64
	x += 0x9e3779b97f4a7c15
	x = (x ^ x>>30) * 0xbf58476d1ce4e5b9
	x = (x ^ x>>27) * 0x94d049bb133111eb
	return x ^ x>>31
}

func maskXor(b []byte, seq uint64) {
	k := mix(seq ^ 0x68617a656c)
	for ; len(b) >= 8; b = b[8:] {
		binary.LittleEndian.PutUint64(b, binary.LittleEndian.Uint64(b)^k)
		k = k*0x5851f42d4c957f2d + 0x14057b7ef767814f
	}
	for i := range b {
		b[i] ^= byte(k >> (8 * i))
	}
}

// maskTo 把 b 套好写进 out（要有 len(b)+maskHead 这么大），返回套好的那一段。
func maskTo(out, b []byte, seq uint64) []byte {
	out = out[:len(b)+maskHead]
	seq &= 1<<48 - 1
	out[0], out[1], out[2] = 0x17, 0xfe, 0xfd
	binary.BigEndian.PutUint64(out[3:], 1<<48|seq)
	binary.BigEndian.PutUint16(out[11:], uint16(len(b)+4))
	binary.BigEndian.PutUint32(out[13:], uint32(mix(seq^0x6d61726b)))
	copy(out[maskHead:], b)
	maskXor(out[maskHead:], seq)
	return out
}

// unmask 就地拆开；不是套过的返回 false（浏览器来的真 DTLS 包也长这样，靠记号分）。
func unmask(b []byte) ([]byte, bool) {
	if len(b) <= maskHead || b[0] != 0x17 || b[1] != 0xfe || b[2] != 0xfd || int(binary.BigEndian.Uint16(b[11:])) != len(b)-13 {
		return nil, false
	}
	seq := binary.BigEndian.Uint64(b[3:]) & (1<<48 - 1)
	if binary.BigEndian.Uint32(b[13:]) != uint32(mix(seq^0x6d61726b)) {
		return nil, false
	}
	b = b[maskHead:]
	maskXor(b, seq)
	return b, true
}

func looksQUIC(b []byte) bool { return len(b) > 0 && b[0]&0x40 != 0 }

var maskBufs = sync.Pool{New: func() any { b := make([]byte, 2048); return &b }}

// maskConn 是设备那头的套接字：发出去的 QUIC 包都套上，收进来的套过的拆开；探测、打洞的小包原样。
type maskConn struct {
	net.PacketConn
	seq atomic.Uint64
	off atomic.Bool // 对面不认：改回原样发
}

func newMaskConn(pc net.PacketConn) *maskConn {
	c := &maskConn{PacketConn: pc}
	c.seq.Store(rand.Uint64())
	return c
}

func (c *maskConn) WriteTo(b []byte, to net.Addr) (int, error) {
	if !looksQUIC(b) || c.off.Load() || len(b) > 2048-maskHead {
		return c.PacketConn.WriteTo(b, to)
	}
	p := maskBufs.Get().(*[]byte)
	defer maskBufs.Put(p)
	if _, err := c.PacketConn.WriteTo(maskTo(*p, b, c.seq.Add(1)), to); err != nil {
		return 0, err
	}
	return len(b), nil
}

func (c *maskConn) ReadFrom(b []byte) (int, net.Addr, error) {
	n, from, err := c.PacketConn.ReadFrom(b)
	if err == nil {
		if in, ok := unmask(b[:n]); ok {
			n = copy(b, in)
		}
	}
	return n, from, err
}

func (c *maskConn) SetReadBuffer(n int) error {
	if x, ok := c.PacketConn.(interface{ SetReadBuffer(int) error }); ok {
		return x.SetReadBuffer(n)
	}
	return nil
}

func (c *maskConn) SetWriteBuffer(n int) error {
	if x, ok := c.PacketConn.(interface{ SetWriteBuffer(int) error }); ok {
		return x.SetWriteBuffer(n)
	}
	return nil
}

// NewMaskedEndpoint 开一个收发都换了外形的端口（设备走外网用）。
func NewMaskedEndpoint(ctx context.Context) (*Endpoint, error) {
	pc, err := net.ListenUDP("udp", nil)
	if err != nil {
		return nil, err
	}
	return NewEndpointConn(ctx, newMaskConn(pc)), nil
}

// outside 问一声这个口子在外网的地址；问不到给空的
func (e *Endpoint) outside(ctx context.Context, stun string) netip.AddrPort {
	if e == nil {
		return netip.AddrPort{}
	}
	ctx, cancel := context.WithTimeout(ctx, time.Second)
	defer cancel()
	sa, err := net.ResolveUDPAddr("udp4", stun)
	if err != nil {
		return netip.AddrPort{}
	}
	a, _ := e.Reflexive(ctx, sa)
	return a
}

// maskSide 是服务器那头：套过的包和别的一样从共用的端口来（quic-go 当成非 QUIC 包交出来），拆开交给单独的一层 QUIC；
// 回去的包套好再从同一个端口发。
type maskSide struct {
	e    *Endpoint
	in   chan webPacket
	done chan struct{}
	once sync.Once
	seq  atomic.Uint64
}

// Masked 给出接「换了外形」的连接用的那一层；一个端口只要一次。
func (e *Endpoint) Masked() *quic.Transport {
	m := &maskSide{e: e, in: make(chan webPacket, 4096), done: make(chan struct{})}
	m.seq.Store(rand.Uint64())
	e.mu.Lock()
	e.mask = m
	e.mu.Unlock()
	return &quic.Transport{Conn: m}
}

func (m *maskSide) give(b []byte, from *net.UDPAddr) {
	select {
	case m.in <- webPacket{append([]byte(nil), b...), &net.UDPAddr{IP: from.IP, Port: from.Port, Zone: from.Zone}}:
	default: // 收不过来就丢，QUIC 自己会重发
	}
}

func (m *maskSide) ReadFrom(b []byte) (int, net.Addr, error) {
	select {
	case p := <-m.in:
		return copy(b, p.b), p.from, nil
	case <-m.done:
		return 0, nil, net.ErrClosed
	}
}

func (m *maskSide) WriteTo(b []byte, to net.Addr) (int, error) {
	p := maskBufs.Get().(*[]byte)
	defer maskBufs.Put(p)
	if _, err := m.e.Tr.WriteTo(maskTo(*p, b, m.seq.Add(1)), to); err != nil {
		return 0, err
	}
	return len(b), nil
}
func (m *maskSide) Close() error                       { m.once.Do(func() { close(m.done) }); return nil }
func (m *maskSide) LocalAddr() net.Addr                { return m.e.Tr.Conn.LocalAddr() }
func (m *maskSide) SetDeadline(t time.Time) error      { return m.SetReadDeadline(t) }
func (m *maskSide) SetWriteDeadline(t time.Time) error { return nil }

// SetReadDeadline：quic-go 收摊时靠它把 ReadFrom 叫醒
func (m *maskSide) SetReadDeadline(t time.Time) error {
	if !t.IsZero() && !t.After(time.Now()) {
		m.Close()
	}
	return nil
}

// isWAN：外网地址才换外形；局域网、VPN 里照旧
func isWAN(a netip.AddrPort) bool {
	ip := a.Addr().Unmap()
	return !(ip.IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast() || (ip.Is4() && ip.As4()[0] == 100 && ip.As4()[1]&0xc0 == 64))
}

func wanOnly(c []netip.AddrPort) (out []netip.AddrPort) {
	for _, a := range c {
		if isWAN(a) {
			out = append(out, a)
		}
	}
	return
}
