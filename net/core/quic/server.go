//go:build !app

// Package quic：QUIC 库分两份用，协议一样、互通。服务器（默认）用 github.com/apernet/quic-go——多了换拥塞控制的口子，
// 走外网时换成 BBR（见 ../bbr）；App（编译时带 -tags app）用原来的 quic-go：片子是服务器发的，App 用不着，也不必多带几个库。
package quic

import (
	"net"

	"github.com/apernet/quic-go"

	"hazel.direct/net/core/bbr"
)

type (
	Transport = quic.Transport
	Config    = quic.Config
	Conn      = quic.Conn
	Stream    = quic.Stream
)

// Tune：对面在外网，换成 BBR。局域网里自带的就好。
func Tune(c *Conn) {
	u, ok := c.RemoteAddr().(*net.UDPAddr)
	if !ok || u.IP.IsPrivate() || u.IP.IsLoopback() || u.IP.IsLinkLocalUnicast() {
		return
	}
	c.SetCongestionControl(bbr.NewBbrSender(bbr.DefaultClock{}, min(c.InitialPacketSize(), bbr.GetInitialPacketSize(u)), bbr.ProfileStandard))
}
