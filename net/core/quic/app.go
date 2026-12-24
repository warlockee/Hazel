//go:build app

package quic

import "github.com/quic-go/quic-go"

type (
	Transport = quic.Transport
	Config    = quic.Config
	Conn      = quic.Conn
	Stream    = quic.Stream
)

func Tune(*Conn) {}
