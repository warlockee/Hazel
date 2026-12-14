package core

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"time"

	"github.com/huin/goupnp/dcps/internetgateway2"
	"github.com/jackpal/gateway"
)

// 自动端口映射：请家用路由器把一个外部端口转到本机（NAT-PMP，不行再试 UPnP）。
// 映射成功只说明路由器答应了，不说明外面真能连进来（上面可能还有一层运营商 NAT），
// 所以映射出的地址只作为一个候选参加竞速，不作为“可达”的结论。

// Mapping 是一条已经申请到的映射。
type Mapping struct {
	Proto    string // "udp" | "tcp"
	Internal uint16
	External uint16
	Method   string // "nat-pmp" | "upnp"
	Lifetime time.Duration
}

const mapLifetime = 2 * time.Hour

// MapPort 申请一条映射，优先要和内部端口相同的外部端口。
func MapPort(ctx context.Context, proto string, port uint16) (*Mapping, error) {
	m, err1 := natpmpMap(ctx, proto, port)
	if err1 == nil {
		return m, nil
	}
	m, err2 := upnpMap(ctx, proto, port)
	if err2 == nil {
		return m, nil
	}
	return nil, fmt.Errorf("nat-pmp: %v；upnp: %v", err1, err2)
}

func natpmpMap(ctx context.Context, proto string, port uint16) (*Mapping, error) {
	gw, err := gateway.DiscoverGateway()
	if err != nil {
		return nil, err
	}
	c, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: gw, Port: 5351})
	if err != nil {
		return nil, err
	}
	defer c.Close()
	op := byte(1)
	if proto == "tcp" {
		op = 2
	}
	req := make([]byte, 12)
	req[1] = op
	binary.BigEndian.PutUint16(req[4:], port)
	binary.BigEndian.PutUint16(req[6:], port)
	binary.BigEndian.PutUint32(req[8:], uint32(mapLifetime/time.Second))
	buf := make([]byte, 64)
	for wait := 250 * time.Millisecond; wait <= time.Second; wait *= 2 {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		c.SetDeadline(time.Now().Add(wait))
		if _, err := c.Write(req); err != nil {
			return nil, err
		}
		n, err := c.Read(buf)
		if err != nil {
			continue
		}
		if n < 16 || buf[1] != op+128 {
			return nil, errors.New("答复格式不对")
		}
		if rc := binary.BigEndian.Uint16(buf[2:]); rc != 0 {
			return nil, fmt.Errorf("路由器拒绝（结果码 %d）", rc)
		}
		return &Mapping{Proto: proto, Internal: port, External: binary.BigEndian.Uint16(buf[10:]), Method: "nat-pmp",
			Lifetime: time.Duration(binary.BigEndian.Uint32(buf[12:])) * time.Second}, nil
	}
	return nil, errors.New("没有答复")
}

type igd interface {
	AddPortMappingCtx(ctx context.Context, remoteHost string, extPort uint16, proto string, intPort uint16, intClient string, enabled bool, desc string, lease uint32) error
	LocalAddr() net.IP
}

func upnpMap(ctx context.Context, proto string, port uint16) (*Mapping, error) {
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	var cl []igd
	if a, _, err := internetgateway2.NewWANIPConnection2ClientsCtx(ctx); err == nil {
		for _, x := range a {
			cl = append(cl, x)
		}
	}
	if len(cl) == 0 {
		if a, _, err := internetgateway2.NewWANIPConnection1ClientsCtx(ctx); err == nil {
			for _, x := range a {
				cl = append(cl, x)
			}
		}
	}
	if len(cl) == 0 {
		if a, _, err := internetgateway2.NewWANPPPConnection1ClientsCtx(ctx); err == nil {
			for _, x := range a {
				cl = append(cl, x)
			}
		}
	}
	if len(cl) == 0 {
		return nil, errors.New("没找到支持 UPnP 的路由器")
	}
	up := "UDP"
	if proto == "tcp" {
		up = "TCP"
	}
	var last error
	for _, c := range cl {
		ip := c.LocalAddr()
		if ip == nil {
			continue
		}
		// 有的路由器只接受永久映射（lease=0）
		for _, lease := range []uint32{uint32(mapLifetime / time.Second), 0} {
			if last = c.AddPortMappingCtx(ctx, "", port, up, port, ip.String(), true, "Hazel", lease); last == nil {
				return &Mapping{Proto: proto, Internal: port, External: port, Method: "upnp", Lifetime: mapLifetime}, nil
			}
		}
	}
	return nil, last
}

// KeepMapped 申请映射并定期续期，直到 ctx 结束；每次结果（成功或失败）都回调。
func KeepMapped(ctx context.Context, proto string, port uint16, on func(*Mapping, error)) {
	for {
		m, err := MapPort(ctx, proto, port)
		if ctx.Err() != nil {
			return
		}
		on(m, err)
		wait := 10 * time.Minute // 失败：过会儿再试（路由器可能刚重启）
		if err == nil {
			wait = max(m.Lifetime/3, time.Minute)
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
	}
}

// withPort 把映射的外部端口套到探测出的外部 IP 上。
func (m *Mapping) Addr(ext netip.Addr) netip.AddrPort { return netip.AddrPortFrom(ext, m.External) }
