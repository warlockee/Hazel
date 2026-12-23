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
	Web    string   `json:"web,omitempty"` // 浏览器来连：它交来的一段话（牵线服务不解析，原样转交），以及我们的回话
}

// maxSignal 是一条牵线消息的上限：浏览器在「每个目的地换端口」的网络里会一次交来几十份连接信息
const maxSignal = 256 << 10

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
	d := tls.Dialer{NetDialer: &net.Dialer{Timeout: 5 * time.Second, Control: reuseControl}, Config: conf}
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

// Offer 是一侧交给另一侧的全部信息：能试的地址，以及自己所在网络的类型。
// 在线上它是一个字符串列表：UDP 地址直接写，其余带前缀（tcp: / hard: / nat: / obs:），牵线服务原样转交、不解析。
type Offer struct {
	UDP  []netip.AddrPort
	TCP  []netip.AddrPort // TCP 退路能连的地址
	Hard []netip.Addr     // “我是 hard 型，在这个 IP 后面开了一批端口，请朝它批量探测”
	NAT  string           // 自己的网络类型（NATEasy 等），供对方决定打法，也用于诊断
	Pair string           // 设备 → 服务器：配对证明（见 authz.go）
	Obs  netip.AddrPort   // 只在收到的 Offer 里有：牵线服务看到的对方的 TCP 地址（TCP 打洞用），由牵线服务填写

	bport int // 只在收到的 Offer 里有：本机连牵线服务用的本地端口
}

func (o Offer) encode() []string {
	out := fmtCands(o.UDP)
	out = append(out, fmtTCPCands(o.TCP)...)
	for _, h := range o.Hard {
		out = append(out, "hard:"+h.String())
	}
	if o.NAT != "" {
		out = append(out, "nat:"+o.NAT)
	}
	if o.Pair != "" {
		out = append(out, "pair:"+o.Pair)
	}
	return out
}

func parseOffer(s []string) Offer {
	o := Offer{UDP: parseCands(s), TCP: parseTCPCands(s)}
	for _, x := range s {
		if v, ok := strings.CutPrefix(x, "hard:"); ok {
			if a, err := netip.ParseAddr(v); err == nil && len(o.Hard) < 2 {
				o.Hard = append(o.Hard, a.Unmap())
			}
		}
		if v, ok := strings.CutPrefix(x, "nat:"); ok && len(v) < 16 {
			o.NAT = v
		}
		if v, ok := strings.CutPrefix(x, "pair:"); ok && len(v) == 40 {
			o.Pair = v
		}
		if v, ok := strings.CutPrefix(x, "obs:"); ok {
			if a, err := netip.ParseAddrPort(v); err == nil {
				o.Obs = netip.AddrPortFrom(a.Addr().Unmap(), a.Port())
			}
		}
	}
	return o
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

// AnnounceOffer 是服务器一侧：一直连着牵线服务（断了自动重连）。
// 有设备来问时调用 onDial(设备指纹, 设备给的信息)：返回 (我的信息, true) 表示愿意让它连，false 表示拒绝。
// onWeb 非空表示这台服务器也接浏览器：收到浏览器的话，回一句。
func AnnounceOffer(ctx context.Context, b BrokerAddr, id *Identity, onDial func(device string, o Offer) (Offer, bool), onWeb func(string) string, onState func(online bool)) {
	backoff := time.Second
	for ctx.Err() == nil {
		c, err := b.dial(ctx, id)
		if err == nil {
			backoff = time.Second
			announceOnce(ctx, c, onDial, onWeb, onState)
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

// Announce 是只关心地址的简化版（测试和老的命令行工具用）。
func Announce(ctx context.Context, b BrokerAddr, id *Identity, onDial func(device string, cands []netip.AddrPort) ([]netip.AddrPort, bool), onState func(online bool), tcp ...func() []netip.AddrPort) {
	AnnounceOffer(ctx, b, id, func(d string, o Offer) (Offer, bool) {
		mine, ok := onDial(d, o.UDP)
		out := Offer{UDP: mine}
		for _, f := range tcp {
			out.TCP = append(out.TCP, f()...)
		}
		return out, ok
	}, nil, onState)
}

func announceOnce(ctx context.Context, c *tls.Conn, onDial func(string, Offer) (Offer, bool), onWeb func(string) string, onState func(bool)) {
	var wmu sync.Mutex
	enc := json.NewEncoder(c)
	send := func(m sigMsg) error {
		wmu.Lock()
		defer wmu.Unlock()
		c.SetWriteDeadline(time.Now().Add(5 * time.Second))
		return enc.Encode(m)
	}
	reg := sigMsg{T: "reg"}
	if onWeb != nil {
		reg.Cands = []string{"web"}
	}
	if send(reg) != nil {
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
	sc.Buffer(make([]byte, 0, 4096), maxSignal)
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
		if m.T == "web" && onWeb != nil {
			go func() { send(sigMsg{T: "answer", ID: m.ID, OK: true, Web: onWeb(m.Web)}) }()
		}
		if m.T == "dial" {
			go func() {
				in := parseOffer(m.Cands)
				in.bport = localPort(c)
				mine, ok := onDial(m.Device, in)
				if !ok {
					send(sigMsg{T: "answer", ID: m.ID, Err: "denied"})
					return
				}
				send(sigMsg{T: "answer", ID: m.ID, OK: true, Cands: mine.encode()})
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
	o, err := lookupOn(c, serverFP, Offer{UDP: mine})
	return o.UDP, err
}

// lookupOn 在一条已经建好的牵线连接上问一次，问完关闭。
func lookupOn(c *tls.Conn, serverFP string, mine Offer) (Offer, error) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(8 * time.Second))
	if err := json.NewEncoder(c).Encode(sigMsg{T: "dial", ID: 1, Server: serverFP, Cands: mine.encode()}); err != nil {
		return Offer{}, err
	}
	sc := bufio.NewScanner(c)
	sc.Buffer(make([]byte, 0, 4096), 16<<10)
	if !sc.Scan() {
		return Offer{}, errors.New("牵线服务没有答复")
	}
	var m sigMsg
	if err := json.Unmarshal(sc.Bytes(), &m); err != nil {
		return Offer{}, err
	}
	switch {
	case m.OK:
		o := parseOffer(m.Cands)
		o.bport = localPort(c)
		return o, nil
	case m.Err == "offline" || m.Err == "timeout":
		return Offer{}, ErrOffline
	default:
		return Offer{}, ErrDenied
	}
}

func localPort(c net.Conn) int {
	if a, ok := c.LocalAddr().(*net.TCPAddr); ok {
		return a.Port
	}
	return 0
}

// Report 把一次连接尝试的结果告诉牵线服务（只有结果和双方网络类型，没有地址）：打洞成功率要靠它来统计和改进。
func Report(ctx context.Context, b BrokerAddr, id *Identity, stat string) {
	c, err := b.dial(ctx, id)
	if err != nil {
		return
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(5 * time.Second))
	json.NewEncoder(c).Encode(sigMsg{T: "result", Err: stat})
}
