package core

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"strings"
	"sync"
	"time"
)

// 牵线协议的消息（与 broker.Msg 相同的线上格式）。
type sigMsg struct {
	T      string   `json:"t"`
	ID     uint64   `json:"id,omitempty"`
	Server string   `json:"server,omitempty"`
	Device string   `json:"device,omitempty"`
	Cands  []string `json:"cands,omitempty"`
	OK     bool     `json:"ok,omitempty"`
	Err    string   `json:"err,omitempty"`
}

// PeerFingerprint 取出 TLS 对端的身份指纹。
func PeerFingerprint(st tls.ConnectionState) (string, error) {
	if len(st.PeerCertificates) == 0 {
		return "", errors.New("对端没有出示身份")
	}
	return peerFP([][]byte{st.PeerCertificates[0].Raw})
}

// BrokerAddr 描述一个牵线服务：地址和它的身份指纹（写死在 App 和服务端里，不靠公共证书）。
type BrokerAddr struct {
	Addr string // host:port
	FP   string
}

func (b BrokerAddr) dial(ctx context.Context, id *Identity) (*tls.Conn, error) {
	conf := id.ClientTLS(b.FP)
	conf.NextProtos = []string{"hazel-broker/1"}
	d := tls.Dialer{NetDialer: &net.Dialer{Timeout: 5 * time.Second}, Config: conf}
	c, err := d.DialContext(ctx, "tcp", b.Addr)
	if err != nil {
		return nil, err
	}
	return c.(*tls.Conn), nil
}

func fmtCands(c []netip.AddrPort) []string {
	out := make([]string, 0, len(c))
	for _, a := range c {
		out = append(out, a.String())
	}
	return out
}

// TCP 退路的候选和 UDP 候选放在同一个列表里，前面加 "tcp:"。
func fmtTCPCands(c []netip.AddrPort) []string {
	out := make([]string, 0, len(c))
	for _, a := range c {
		out = append(out, "tcp:"+a.String())
	}
	return out
}

func parseTCPCands(s []string) []netip.AddrPort {
	var t []string
	for _, x := range s {
		if strings.HasPrefix(x, "tcp:") {
			t = append(t, x[4:])
		}
	}
	return parseCands(t)
}

func parseCands(s []string) []netip.AddrPort {
	var out []netip.AddrPort
	for _, x := range s {
		if ap, err := netip.ParseAddrPort(x); err == nil && ap.Port() != 0 {
			out = append(out, netip.AddrPortFrom(ap.Addr().Unmap(), ap.Port()))
		}
	}
	return out
}

// Announce 是服务器一侧：保持与牵线服务的长连接（断了自动重连）。
// 有设备来问时调用 onDial(设备指纹, 设备候选地址)：返回 (我的候选地址, true) 表示愿意让它连，
// 此时调用方应同时朝设备的候选地址打洞。
func Announce(ctx context.Context, b BrokerAddr, id *Identity, onDial func(device string, cands []netip.AddrPort) ([]netip.AddrPort, bool), onState func(online bool), tcp ...func() []netip.AddrPort) {
	backoff := time.Second
	for ctx.Err() == nil {
		c, err := b.dial(ctx, id)
		if err == nil {
			backoff = time.Second
			announceOnce(ctx, c, onDial, onState, tcp)
			c.Close()
			if onState != nil {
				onState(false)
			}
		}
		select {
		case <-ctx.Done():
		case <-time.After(backoff):
		}
		if backoff < 30*time.Second {
			backoff *= 2
		}
	}
}

func announceOnce(ctx context.Context, c *tls.Conn, onDial func(string, []netip.AddrPort) ([]netip.AddrPort, bool), onState func(bool), tcp []func() []netip.AddrPort) {
	var wmu sync.Mutex
	enc := json.NewEncoder(c)
	send := func(m sigMsg) error {
		wmu.Lock()
		defer wmu.Unlock()
		c.SetWriteDeadline(time.Now().Add(5 * time.Second))
		return enc.Encode(m)
	}
	if send(sigMsg{T: "reg"}) != nil {
		return
	}
	stop := make(chan struct{})
	defer close(stop)
	go func() {
		t := time.NewTicker(25 * time.Second)
		defer t.Stop()
		for {
			select {
			case <-t.C:
				if send(sigMsg{T: "ping"}) != nil {
					c.Close()
					return
				}
			case <-ctx.Done():
				c.Close()
				return
			case <-stop:
				return
			}
		}
	}()
	sc := bufio.NewScanner(c)
	sc.Buffer(make([]byte, 0, 4096), 16<<10)
	first := true
	for {
		c.SetReadDeadline(time.Now().Add(70 * time.Second))
		if !sc.Scan() {
			return
		}
		var m sigMsg
		if json.Unmarshal(sc.Bytes(), &m) != nil {
			return
		}
		if first && onState != nil {
			onState(true)
		}
		first = false
		if m.T == "dial" {
			go func() {
				mine, ok := onDial(m.Device, parseCands(m.Cands))
				if !ok {
					send(sigMsg{T: "answer", ID: m.ID, Err: "denied"})
					return
				}
				out := fmtCands(mine)
				for _, f := range tcp {
					out = append(out, fmtTCPCands(f())...)
				}
				send(sigMsg{T: "answer", ID: m.ID, OK: true, Cands: out})
			}()
		}
	}
}

// ErrOffline：服务器没有连着牵线服务。ErrDenied：服务器不认这台设备。
var (
	ErrOffline = errors.New("服务器不在线")
	ErrDenied  = errors.New("服务器拒绝了这台设备")
)

// Lookup 是设备一侧：问牵线服务“这台服务器在哪”，同时把自己的候选地址交过去。
func Lookup(ctx context.Context, b BrokerAddr, id *Identity, serverFP string, mine []netip.AddrPort) ([]netip.AddrPort, error) {
	c, err := b.dial(ctx, id)
	if err != nil {
		return nil, err
	}
	udp, _, err := lookupOn(c, serverFP, mine)
	return udp, err
}

// lookupOn 在一条已经建好的牵线连接上问一次，问完关闭。
func lookupOn(c *tls.Conn, serverFP string, mine []netip.AddrPort) (udp, tcp []netip.AddrPort, err error) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(8 * time.Second))
	if err := json.NewEncoder(c).Encode(sigMsg{T: "dial", ID: 1, Server: serverFP, Cands: fmtCands(mine)}); err != nil {
		return nil, nil, err
	}
	sc := bufio.NewScanner(c)
	sc.Buffer(make([]byte, 0, 4096), 16<<10)
	if !sc.Scan() {
		return nil, nil, errors.New("牵线服务没有答复")
	}
	var m sigMsg
	if err := json.Unmarshal(sc.Bytes(), &m); err != nil {
		return nil, nil, err
	}
	switch {
	case m.OK:
		return parseCands(m.Cands), parseTCPCands(m.Cands), nil
	case m.Err == "offline" || m.Err == "timeout":
		return nil, nil, ErrOffline
	default:
		return nil, nil, ErrDenied
	}
}
