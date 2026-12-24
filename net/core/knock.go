package core

// 打洞用的敲门包：就是标准的 STUN Binding 请求 / 应答，事务号的头四个字节是我们的记号。
//
// 一定要用标准的：国内有的网络会看一条 UDP 流的头几个包，见到 STUN（通话软件都这么开头）就放行，
// 认不出来的过了五个包就整条掐断——和里面跑什么无关。2026-12-24 在国内两台机器上对照量过：
// 以前用自己定义的小包敲门，App 从国内连家里 28 次只连上 4 次，连上的传两三 MB 也断；先来一个 STUN，150 个包一个不少。

import (
	"crypto/rand"
	"encoding/binary"
	"net"
	"net/netip"
	"time"
)

var knockMark = [4]byte{'H', 'Z', 'P', '1'}

// knockEvery：连着、用着的时候隔这么久再敲一次，路上那些看流的设备忘了也能再认出来
const knockEvery = 5 * time.Second

func knockPing() []byte {
	b := make([]byte, 20)
	binary.BigEndian.PutUint16(b, 0x0001)
	binary.BigEndian.PutUint32(b[4:], stunMagic)
	copy(b[8:], knockMark[:])
	rand.Read(b[12:])
	return b
}

// isKnock：是不是敲门包；ping = 对方在敲（要应一声），否则是对方的应答。
func isKnock(b []byte) (ping, ok bool) {
	if len(b) < 20 || binary.BigEndian.Uint32(b[4:]) != stunMagic || [4]byte(b[8:12]) != knockMark {
		return false, false
	}
	t := binary.BigEndian.Uint16(b)
	return t == 0x0001, t == 0x0001 || t == 0x0101
}

// knock 朝一个地址敲一下。
func (e *Endpoint) knock(to net.Addr) { e.Tr.WriteTo(knockPing(), to) }

// keepKnocking：直连用着的时候定时敲一下对面；歇了一阵又用起来，也先敲。
func (t *Tunnel) keepKnocking() {
	t.mu.Lock()
	ep, c := t.ep, t.cur
	t.mu.Unlock()
	if ep == nil || c == nil {
		return
	}
	ua, ok := c.remote.(*net.UDPAddr)
	if !ok {
		return // 走的是 TCP
	}
	now, last := time.Now().UnixNano(), t.knocked.Load()
	if now-last < int64(knockEvery) || !t.knocked.CompareAndSwap(last, now) {
		return
	}
	ep.knock(ua)
}

func unmapped(a netip.AddrPort) netip.AddrPort { return netip.AddrPortFrom(a.Addr().Unmap(), a.Port()) }
