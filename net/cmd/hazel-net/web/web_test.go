package web

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pion/webrtc/v4"

	"hazel.direct/net/core"
)

type tester struct {
	*Server
	mu sync.Mutex
	ac map[string]Access
}

func setup(t *testing.T) *tester {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Hazel-Remote") != "1" {
			t.Error("上游要知道这是远程请求")
		}
		if r.Method == "POST" {
			b, _ := io.ReadAll(r.Body)
			fmt.Fprintf(w, "收到 %s", b)
			return
		}
		http.ServeContent(w, r, "a.mp4", time.Time{}, strings.NewReader(strings.Repeat("0123456789", 100_000)))
	}))
	t.Cleanup(up.Close)
	u, _ := url.Parse(up.URL)
	x := &tester{ac: map[string]Access{"s:abc": {Secret: "k1", Guest: true, Max: 1}, "c:dev": {Secret: "k2"}}}
	x.Server = &Server{FP: "fp", Upstream: u, GuestBps: func() float64 { return 0 }, Logf: t.Logf, Lookup: func(id string) (Access, bool) {
		x.mu.Lock()
		defer x.mu.Unlock()
		a, ok := x.ac[id]
		return a, ok
	}}
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	ep, err := core.NewEndpoint(ctx, ":0") // 和正式的一样：同一个端口，QUIC 和浏览器共用
	if err != nil {
		t.Fatal(err)
	}
	pc := ep.WebConn()
	if err := x.Start(ctx, pc, func() core.WebAddrs {
		return core.WebAddrs{LAN: []netip.AddrPort{netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(pc.LocalAddr().(*net.UDPAddr).Port))}}
	}); err != nil {
		t.Fatal(err)
	}
	return x
}

type client struct {
	pc   *webrtc.PeerConnection
	dc   *webrtc.DataChannel
	sy   *webrtc.DataChannel
	st   chan map[string]any
	in   chan webrtc.DataChannelMessage
	open chan struct{}
	gone chan struct{}
}

// dial 像网页那样连一次；fix 可以在签名之后动手脚
func (x *tester) dial(t *testing.T, id, secret, sid string, fix func(*offer)) (*client, string) {
	se := webrtc.SettingEngine{}
	se.SetIncludeLoopbackCandidate(true)
	pc, err := webrtc.NewAPI(webrtc.WithSettingEngine(se)).NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { pc.Close() })
	c := &client{pc: pc, in: make(chan webrtc.DataChannelMessage, 4096), open: make(chan struct{}), gone: make(chan struct{})}
	c.dc, _ = pc.CreateDataChannel("http", nil)
	c.sy, _ = pc.CreateDataChannel("sync", nil)
	c.st = make(chan map[string]any, 256)
	no, seq := false, 0.0
	down, _ := pc.CreateDataChannel("state", &webrtc.DataChannelInit{Ordered: &no})
	var mu sync.Mutex
	got := func(m webrtc.DataChannelMessage) { // 和网页一样：同一条会来几遍，也可能旧的后到
		var v map[string]any
		json.Unmarshal(m.Data, &v)
		mu.Lock()
		defer mu.Unlock()
		if n, _ := v["seq"].(float64); v["t"] == "state" && n > seq {
			seq = n
			c.st <- v
		}
	}
	c.sy.OnMessage(got)
	down.OnMessage(got)
	c.dc.OnOpen(func() { close(c.open) })
	c.dc.OnClose(func() { close(c.gone) })
	c.dc.OnMessage(func(m webrtc.DataChannelMessage) { c.in <- m })
	off, _ := pc.CreateOffer(nil)
	g := webrtc.GatheringCompletePromise(pc)
	pc.SetLocalDescription(off)
	<-g
	o := offer{ID: id, Sid: sid, SDPs: []string{pc.LocalDescription().SDP}}
	o.Mac = mac(secret, append([]string{"hazel-web/1", x.FP, o.ID, o.Sid, o.Knock}, o.SDPs...)...)
	if fix != nil {
		fix(&o)
	}
	b, _ := json.Marshal(o)
	var a struct {
		SDPs []string
		Mac  string
		Err  string
	}
	json.Unmarshal([]byte(x.Answer(string(b))), &a)
	if a.Err != "" {
		return c, a.Err
	}
	if a.Mac != mac(secret, append([]string{"hazel-web-answer/1", o.Mac}, a.SDPs...)...) {
		t.Fatal("回话的签名不对")
	}
	if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: a.SDPs[0]}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-c.open:
	case <-time.After(8 * time.Second):
		t.Fatal("连不上")
	}
	return c, ""
}

func (c *client) get(t *testing.T, id uint32, m message) (int, map[string]string, []byte) {
	m.ID, m.Credit = id, 64<<20
	b, _ := json.Marshal(m)
	c.dc.SendText(string(b))
	var st int
	var hd map[string]string
	var body []byte
	for {
		select {
		case x := <-c.in:
			if x.IsString {
				var h struct {
					ID      uint32
					Status  int
					Headers map[string]string
				}
				json.Unmarshal(x.Data, &h)
				if h.ID == id {
					st, hd = h.Status, h.Headers
				}
			} else if len(x.Data) == 4 {
				return st, hd, body
			} else {
				body = append(body, x.Data[4:]...)
			}
		case <-time.After(5 * time.Second):
			t.Fatal("没收完")
		}
	}
}

func TestShareLink(t *testing.T) {
	x := setup(t)
	for _, c := range []struct {
		name, id, secret, want string
		fix                    func(*offer)
	}{
		{"不知道密钥", "s:abc", "wrong", "denied", nil},
		{"没有这条分享", "s:zzz", "k1", "expired", nil},
		{"牵线服务换掉连接信息", "s:abc", "k1", "denied", func(o *offer) { o.SDPs[0] += "a=x\r\n" }},
		{"牵线服务改敲门地址", "s:abc", "k1", "denied", func(o *offer) { o.Knock = "203.0.113.9" }},
		{"拿分享的密钥冒充成员", "c:dev", "k1", "denied", nil},
	} {
		if _, err := x.dial(t, c.id, c.secret, "session-1", c.fix); err != c.want {
			t.Errorf("%s：得到 %q，应该是 %q", c.name, err, c.want)
		}
	}
	c, e := x.dial(t, "s:abc", "k1", "session-1", nil)
	if e != "" {
		t.Fatal(e)
	}
	st, h, b := c.get(t, 1, message{Path: "/k/s-abc-k1/media/file/1/1.mp4", Range: "bytes=10-500009"})
	if st != 206 || h["Content-Range"] != "bytes 10-500009/1000000" || len(b) != 500000 || string(b[:10]) != "0123456789" {
		t.Fatalf("取一段：%d %v %d", st, h, len(b))
	}
	if st, _, b = c.get(t, 2, message{Path: "/k/s-abc-k1/share/guest/apply", Method: "POST", Body: `{"a":1}`}); st != 200 || string(b) != `收到 {"a":1}` {
		t.Fatalf("交东西：%d %s", st, b)
	}
	for i, p := range []string{"/setup", "/admin/devices", "/k/../setup", "/", "/api/edge/request", "/k/s-other-k/media/file/1/1.mp4"} {
		if st, _, _ = c.get(t, uint32(10+i), message{Path: p}); st != 403 {
			t.Errorf("%s 不该转：%d", p, st)
		}
	}
	// 人数上限：再来一个人不行；同一个网页重连（换了网络）可以，旧的那条断开
	if _, e := x.dial(t, "s:abc", "k1", "session-2", nil); e != "busy" {
		t.Errorf("第二个人：%q", e)
	}
	c2, e := x.dial(t, "s:abc", "k1", "session-1", nil)
	if e != "" {
		t.Fatal(e)
	}
	select {
	case <-c.gone:
	case <-time.After(8 * time.Second):
		t.Error("重连以后旧的那条没断")
	}
	// 主人停掉分享：正看着的也马上断
	x.mu.Lock()
	delete(x.ac, "s:abc")
	x.mu.Unlock()
	select {
	case <-c2.gone:
	case <-time.After(8 * time.Second):
		t.Error("停掉以后没断")
	}
}

// say 发一句；until 等到一条满足条件的房间状态
func (c *client) say(v map[string]any) { b, _ := json.Marshal(v); c.sy.SendText(string(b)) }
func (c *client) until(t *testing.T, what string, ok func(map[string]any) bool) map[string]any {
	t.Helper()
	for end := time.After(12 * time.Second); ; {
		select {
		case v := <-c.st:
			if ok(v) {
				return v
			}
		case <-end:
			t.Fatal("等不到：" + what)
		}
	}
}

func TestTogether(t *testing.T) {
	x := setup(t)
	x.ac["s:abc"] = Access{Secret: "k1", Guest: true, Max: 4}
	x.ac["s:xyz"] = Access{Secret: "k3", Guest: true, Max: 4}
	dial := func(id, k, sid string) *client {
		c, e := x.dial(t, id, k, sid, nil)
		if e != "" {
			t.Fatal(e)
		}
		return c
	}
	n := func(k string, v float64) func(map[string]any) bool {
		return func(m map[string]any) bool { return m[k] == v }
	}
	a := dial("s:abc", "k1", "session-a")
	a.until(t, "只有我", n("here", 1))
	b, other, member := dial("s:abc", "k1", "session-b"), dial("s:xyz", "k3", "session-c"), dial("c:dev", "k2", "session-d")
	a.until(t, "看得到还有一个人", n("here", 2))
	if m := other.until(t, "别的分享", n("here", 1)); m["peers"] != 0.0 {
		t.Error("别的分享不该看到这边的人")
	}
	b.say(map[string]any{"t": "seek", "pos": 50}) // 没进房间的人说了不算
	a.say(map[string]any{"t": "join", "pos": 12.5, "playing": true})
	if m := b.until(t, "有人开了房间", n("peers", 1)); m["in"] != false || m["pos"] != 12.5 || m["me"] != false || m["did"] != "join" {
		t.Errorf("没进来的人看到的：%v", m)
	}
	b.say(map[string]any{"t": "join", "pos": 99, "playing": false})
	if m := b.until(t, "两个人", n("peers", 2)); m["in"] != true || m["pos"] != 12.5 || m["playing"] != true {
		t.Errorf("后来的跟着先来的：%v", m)
	}
	b.say(map[string]any{"t": "pause", "pos": 20})
	if m := a.until(t, "对方暂停", func(m map[string]any) bool { return m["playing"] == false }); m["did"] != "pause" || m["me"] != false || m["pos"] != 20.0 {
		t.Errorf("暂停：%v", m)
	}
	a.say(map[string]any{"t": "play", "pos": 20})
	b.until(t, "继续", func(m map[string]any) bool { return m["playing"] == true })
	a.say(map[string]any{"t": "stall"})
	b.until(t, "有人卡了一起等", n("waiting", 1))
	a.say(map[string]any{"t": "ready"})
	b.until(t, "好了一起走", n("waiting", 0))
	a.say(map[string]any{"t": "stall"}) // 一直不好：最多等 8 秒。这期间两边都要有声音，不然先被当成不在
	b.until(t, "又卡了", n("waiting", 1))
	stop := make(chan bool)
	go func() {
		for {
			select {
			case <-stop:
				return
			case <-time.After(500 * time.Millisecond):
				a.say(map[string]any{"t": "ping", "c": 1})
				b.say(map[string]any{"t": "ping", "c": 1})
			}
		}
	}()
	t0 := time.Now()
	b.until(t, "不再等了", n("waiting", 0))
	if d := time.Since(t0); d < 7*time.Second {
		t.Errorf("才等了 %v", d)
	}
	close(stop)
	a.pc.Close()
	b.until(t, "对方走了", n("peers", 1))
	b.say(map[string]any{"t": "leave"})
	b.until(t, "我也退出", n("peers", 0))
	select {
	case m := <-member.st:
		t.Errorf("成员登录没有房间：%v", m)
	default:
	}
}
