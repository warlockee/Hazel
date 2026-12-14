package core

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"net"
	"net/netip"
	"time"

	"github.com/quic-go/quic-go"
)

const stunMagic = 0x2112A442

// Reflexive 用与 QUIC 相同的 UDP 端口向 STUN 服务器询问“外面看到我的地址是什么”。
// STUN 包首字节的高两位是 0，quic-go 会把它当作非 QUIC 包交给 ReadNonQUICPacket。
func Reflexive(ctx context.Context, tr *quic.Transport, server net.Addr) (netip.AddrPort, error) {
	req := make([]byte, 20)
	binary.BigEndian.PutUint16(req[0:], 0x0001) // Binding Request
	binary.BigEndian.PutUint32(req[4:], stunMagic)
	rand.Read(req[8:20])
	buf := make([]byte, 1500)
	for try := 0; try < 3; try++ {
		if _, err := tr.WriteTo(req, server); err != nil {
			return netip.AddrPort{}, err
		}
		rctx, cancel := context.WithTimeout(ctx, 700*time.Millisecond)
		for {
			n, _, err := tr.ReadNonQUICPacket(rctx, buf)
			if err != nil {
				break
			}
			if ap, ok := parseStun(buf[:n], req[8:20]); ok {
				cancel()
				return ap, nil
			}
		}
		cancel()
		if ctx.Err() != nil {
			return netip.AddrPort{}, ctx.Err()
		}
	}
	return netip.AddrPort{}, errors.New("STUN 无应答")
}

func parseStun(b, tid []byte) (netip.AddrPort, bool) {
	if len(b) < 20 || binary.BigEndian.Uint16(b[0:]) != 0x0101 || string(b[8:20]) != string(tid) {
		return netip.AddrPort{}, false
	}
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
