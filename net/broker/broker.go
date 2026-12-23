// Package broker 是牵线服务：只在已登记的服务器和想连它的设备之间转交地址，不碰任何媒体数据。
//
// 传输是 TCP 上的 TLS 1.3，双方都出示各自的长期身份（和通道用的是同一套），所以：
//   - 服务器是谁，由它的证书公钥决定，不需要另外的登记口令；
//   - 设备问“某台服务器在哪”时，牵线服务把问题原样转给那台服务器，由服务器自己决定答不答。
//     牵线服务不保存授权名单，也不会把地址告诉服务器不认的设备。
//
// 消息是一行一个 JSON。
package broker

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"log"
	"net"
	"net/netip"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"hazel.direct/net/core"
)

// Msg 是牵线协议的全部消息。
type Msg struct {
	T      string   `json:"t"`                // reg | dial | answer | ping | pong
	ID     uint64   `json:"id,omitempty"`     // 一次询问的编号
	Server string   `json:"server,omitempty"` // dial: 要找的服务器指纹
	Device string   `json:"device,omitempty"` // 牵线服务转给服务器时填：询问者的设备指纹
	Cands  []string `json:"cands,omitempty"`  // 候选地址 ip:port
	OK     bool     `json:"ok,omitempty"`
	Err    string   `json:"err,omitempty"` // offline | denied | timeout
	Web    string   `json:"web,omitempty"` // 浏览器和服务器之间的话，原样转交、不解析
}

const maxMsg = 256 << 10

type peer struct {
	fp  string
	web bool // 这台服务器接浏览器
	mu  sync.Mutex
	w   *json.Encoder
	c   net.Conn
}

func (p *peer) send(m Msg) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	return p.w.Encode(m)
}

// Broker 的全部状态都在内存里：重启后服务器会自己重新连上来。
type Broker struct {
	mu      sync.Mutex
	servers map[string]*peer    // 指纹 → 在线的服务器
	short   map[string]string   // 指纹前 10 位 → 指纹（分享链接里只有这么多）
	waiting map[uint64]chan Msg // 询问编号 → 等答复的设备
	nextID  atomic.Uint64
	Stats   struct{ Dials, Answers, Offline, Web atomic.Uint64 }
	results map[string]int // 设备报来的连接结果（“ok/punch/wan dev=easy srv=easy”这样的串）→ 次数
}

func New() *Broker {
	return &Broker{servers: map[string]*peer{}, short: map[string]string{}, waiting: map[uint64]chan Msg{}}
}

// Serve 在 ln 上接受连接，直到 ctx 结束。
func (b *Broker) Serve(ctx context.Context, ln net.Listener, id *core.Identity) error {
	conf := id.ServerTLS(func(string) bool { return true }) // 谁都能连；能做什么由下面的逻辑决定
	conf.NextProtos = []string{"hazel-broker/1"}
	web, err := b.webServer(ctx, ln.Addr())
	if err != nil {
		return err
	}
	conf.GetConfigForClient = func(h *tls.ClientHelloInfo) (*tls.Config, error) {
		for _, p := range h.SupportedProtos {
			if p == "hazel-broker/1" {
				return nil, nil
			}
		}
		return web.conf, nil // 不是我们自己的设备：当普通网站（浏览器经 CDN 来）
	}
	go func() { <-ctx.Done(); ln.Close() }()
	for {
		raw, err := ln.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return nil
			}
			return err
		}
		go b.accept(tls.Server(raw, conf), web)
	}
}

func (b *Broker) accept(c *tls.Conn, web *webServer) {
	c.SetDeadline(time.Now().Add(8 * time.Second))
	if err := c.Handshake(); err != nil {
		c.Close()
		return
	}
	if c.ConnectionState().NegotiatedProtocol != "hazel-broker/1" {
		c.SetDeadline(time.Time{})
		web.give(c)
		return
	}
	b.handle(c)
}

func (b *Broker) handle(c *tls.Conn) {
	defer c.Close()
	fp, err := core.PeerFingerprint(c.ConnectionState())
	if err != nil {
		return
	}
	c.SetDeadline(time.Time{})
	p := &peer{fp: fp, w: json.NewEncoder(c), c: c}
	sc := bufio.NewScanner(c)
	sc.Buffer(make([]byte, 0, 4096), maxMsg)
	registered := false
	defer func() {
		if registered {
			b.mu.Lock()
			if b.servers[fp] == p {
				delete(b.servers, fp)
				if b.short[fp[:10]] == fp {
					delete(b.short, fp[:10])
				}
			}
			b.mu.Unlock()
		}
	}()
	for {
		c.SetReadDeadline(time.Now().Add(75 * time.Second)) // 服务器每 25 秒 ping 一次
		if !sc.Scan() {
			return
		}
		var m Msg
		if json.Unmarshal(sc.Bytes(), &m) != nil || len(m.Cands) > 96 {
			return
		}
		switch m.T {
		case "ping":
			p.send(Msg{T: "pong"})
		case "reg": // 我是一台服务器，在线
			b.mu.Lock()
			if old := b.servers[fp]; old != nil && old != p {
				old.c.Close() // 同一身份的新连接顶掉旧的
			}
			p.web = len(m.Cands) > 0 && m.Cands[0] == "web"
			b.servers[fp] = p
			if b.short[fp[:10]] == "" {
				b.short[fp[:10]] = fp
			}
			b.mu.Unlock()
			registered = true
			p.send(Msg{T: "pong"})
		case "dial": // 我是一台设备，想连 m.Server
			b.Stats.Dials.Add(1)
			b.mu.Lock()
			srv := b.servers[m.Server]
			b.mu.Unlock()
			if srv == nil {
				b.Stats.Offline.Add(1)
				p.send(Msg{T: "answer", ID: m.ID, Err: "offline"})
				continue
			}
			ans := b.ask(srv, Msg{T: "dial", Device: fp, Cands: withObs(m.Cands, c)}, 5*time.Second)
			b.Stats.Answers.Add(1)
			if ans.OK {
				ans.Cands = withObs(ans.Cands, srv.c)
			}
			p.send(Msg{T: "answer", ID: m.ID, OK: ans.OK, Cands: ans.Cands, Err: ans.Err})
		case "result": // 设备报告一次连接尝试的结果（不含地址）
			if k := m.Err; len(k) > 0 && len(k) < 80 {
				b.mu.Lock()
				if b.results == nil {
					b.results = map[string]int{}
				}
				if len(b.results) < 500 || b.results[k] > 0 {
					b.results[k]++
				}
				b.mu.Unlock()
			}
			return
		case "answer": // 服务器对某次询问的答复
			if !registered {
				return
			}
			b.mu.Lock()
			ch := b.waiting[m.ID]
			b.mu.Unlock()
			if ch != nil {
				select {
				case ch <- m:
				default:
				}
			}
		default:
			return
		}
	}
}

// ask 问一台服务器，等它答复。
func (b *Broker) ask(srv *peer, m Msg, wait time.Duration) Msg {
	m.ID = b.nextID.Add(1)
	ch := make(chan Msg, 1)
	b.mu.Lock()
	b.waiting[m.ID] = ch
	b.mu.Unlock()
	defer func() {
		b.mu.Lock()
		delete(b.waiting, m.ID)
		b.mu.Unlock()
	}()
	if srv.send(m) != nil {
		return Msg{Err: "offline"}
	}
	select {
	case ans := <-ch:
		return ans
	case <-time.After(wait):
		return Msg{Err: "timeout"}
	}
}

// LogStats 定期打印计数（不含任何地址或指纹）。
func (b *Broker) LogStats(ctx context.Context, every time.Duration) {
	for {
		select {
		case <-ctx.Done():
			return
		case <-time.After(every):
			b.mu.Lock()
			n := len(b.servers)
			b.mu.Unlock()
			log.Printf("在线服务器 %d，询问 %d，答复 %d，离线 %d，浏览器 %d", n, b.Stats.Dials.Load(), b.Stats.Answers.Load(), b.Stats.Offline.Load(), b.Stats.Web.Load())
			for _, l := range b.Results() {
				log.Printf("  结果 %s", l)
			}
		}
	}
}

// withObs 去掉对方自己写的 obs:（不可信），加上我们实际看到的这条连接的来源地址。
func withObs(cands []string, c net.Conn) []string {
	out := make([]string, 0, len(cands)+1)
	for _, x := range cands {
		if !strings.HasPrefix(x, "obs:") {
			out = append(out, x)
		}
	}
	if a, ok := c.RemoteAddr().(*net.TCPAddr); ok {
		ap := a.AddrPort()
		out = append(out, "obs:"+netip.AddrPortFrom(ap.Addr().Unmap(), ap.Port()).String())
	}
	return out
}

// Results 返回累计的连接结果统计，每行“次数 结果”。
func (b *Broker) Results() []string {
	b.mu.Lock()
	defer b.mu.Unlock()
	var out []string
	for k, n := range b.results {
		out = append(out, fmt.Sprintf("%5d  %s", n, k))
	}
	sort.Strings(out)
	return out
}
