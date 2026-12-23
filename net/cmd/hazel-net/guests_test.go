package main

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"hazel.direct/hazel-net/web"
	"hazel.direct/net/broker"
	"hazel.direct/net/core"
)

// home：一台真的服务器（牵线服务、hazel-net 这一整套、假的 Hazel 服务），shares / codes 可以随时改。
type home struct {
	t        *testing.T
	dir      string
	id       *core.Identity
	ba       core.BrokerAddr
	port     int
	signal   string
	n        int
	g        *guests
	webFile  string
	codeFile string
}

func (h *home) write(file, body string) {
	tmp := file + ".tmp"
	if err := os.WriteFile(tmp, []byte(body), 0o600); err != nil {
		h.t.Fatal(err)
	}
	h.n++ // 改得再快，修改时间也要不一样
	os.Chtimes(tmp, time.Now(), time.Now().Add(time.Duration(h.n)*time.Second))
	os.Rename(tmp, file)
}

func (h *home) shares(mbps float64, ids ...string) {
	m := map[string]any{}
	for _, id := range ids {
		m[id] = map[string]any{"secret": "secret-" + id, "until": time.Now().Add(time.Hour).UnixMilli()}
	}
	b, _ := json.Marshal(map[string]any{"shares": m, "guest_mbps": mbps, "max": 4})
	h.write(h.webFile, string(b))
}

func (h *home) codes(revoked bool) {
	h.write(h.codeFile, fmt.Sprintf(`{"codes":[{"code":"ABCD2345WXYZ","name":"手机","revoked":%v}]}`, revoked))
}

func newID(t *testing.T) *core.Identity {
	id, err := core.LoadOrCreate(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return id
}

// quiet：测试结束时服务器还会记几行，用 t.Logf 会出错
func quiet(string, ...any) {}

func newHome(t *testing.T) *home {
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	h := &home{t: t, dir: t.TempDir(), id: newID(t)}
	h.webFile, h.codeFile = filepath.Join(h.dir, "web.json"), filepath.Join(h.dir, "codes.json")
	h.shares(0, "aaaa", "bbbb")
	h.codes(false)
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasSuffix(r.URL.Path, "/slow") {
			fmt.Fprint(w, r.URL.Path)
			return
		}
		for r.Context().Err() == nil { // 像一部放个没完的片子
			w.Write(make([]byte, 4<<10))
			w.(http.Flusher).Flush()
			time.Sleep(20 * time.Millisecond)
		}
	}))
	t.Cleanup(up.Close)
	upURL, _ := url.Parse(up.URL)
	bid := newID(t)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	b := broker.New()
	go b.Serve(ctx, ln, bid)
	h.ba = core.BrokerAddr{Addr: ln.Addr().String(), FP: bid.Fingerprint()}
	sig := httptest.NewServer(b.WebHandler())
	t.Cleanup(sig.Close)
	h.signal = sig.URL

	az := &core.Authz{CodesFile: h.codeFile, StateDir: h.dir, ServerFP: h.id.Fingerprint()}
	free, err := net.Listen("tcp", "127.0.0.1:0") // UDP 和 TCP 用同一个端口，和正式的一样
	if err != nil {
		t.Fatal(err)
	}
	at := free.Addr().String()
	free.Close()
	online := make(chan int, 8)
	host := &core.Host{ID: h.id, Broker: h.ba, Upstream: upURL, Allow: az.Allowed, Pair: az.Pair, Listen: at, TCP: at, Logf: quiet,
		OnStatus: func(s core.HostStatus) {
			if s.Online {
				online <- s.Port
			}
		}}
	ac := &access{file: h.webFile, az: az}
	ws := &web.Server{FP: h.id.Fingerprint(), Upstream: upURL, Lookup: ac.lookup, GuestBps: ac.guestBps, Logf: quiet}
	host.Web = ws
	h.g = newGuests(h.dir, ac, ws)
	h.g.join(ctx, host)
	go host.Run(ctx)
	select {
	case h.port = <-online:
	case <-time.After(12 * time.Second):
		t.Fatal("服务器没有上线")
	}
	return h
}

// who 像 App 那样经牵线服务报上设备指纹；返回错误码，空 = 通过
func (h *home) who(dev, id, secret string) string {
	sign := func(parts ...string) string {
		m := hmac.New(sha256.New, []byte(secret))
		m.Write([]byte(strings.Join(parts, "\n")))
		return hex.EncodeToString(m.Sum(nil))
	}
	short := h.id.Fingerprint()[:10]
	mac := sign("hazel-who/1", short, "s:"+id, "session-1", dev)
	var a struct {
		FP, Mac, Err string
		Hints        []string
	}
	for t0 := time.Now(); ; time.Sleep(50 * time.Millisecond) { // 刚上线，牵线服务可能还没登记好
		b, _ := json.Marshal(map[string]any{"who": 1, "id": "s:" + id, "sid": "session-1", "device": dev, "mac": mac})
		resp, err := http.Post(h.signal+"/web?s="+short, "application/json", strings.NewReader(string(b)))
		if err != nil {
			h.t.Fatal(err)
		}
		json.NewDecoder(resp.Body).Decode(&a)
		resp.Body.Close()
		if a.Err != "offline" || time.Since(t0) > 5*time.Second {
			break
		}
	}
	if a.Err == "" && (a.FP != h.id.Fingerprint() || a.Mac != sign("hazel-who-answer/1", mac, a.FP, strings.Join(a.Hints, ","))) {
		h.t.Fatal("回话不对")
	}
	return a.Err
}

func (h *home) tunnel(id *core.Identity, tcp bool) string { u, _ := h.tunnel2(id, tcp); return u }

func (h *home) tunnel2(id *core.Identity, tcp bool) (string, *core.Tunnel) {
	tun := &core.Tunnel{ID: id, Broker: h.ba, ServerFP: h.id.Fingerprint(), Dir: h.t.TempDir(), NoReport: true, ForceTCP: tcp}
	port, err := tun.Start()
	if err != nil {
		h.t.Fatal(err)
	}
	h.t.Cleanup(tun.Close)
	tun.AddKnown(netip.MustParseAddrPort(fmt.Sprintf("127.0.0.1:%d", h.port)))
	return fmt.Sprintf("http://127.0.0.1:%d", port), tun
}

func status(t *testing.T, u string) int {
	resp, err := http.Get(u)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	io.Copy(io.Discard, resp.Body)
	return resp.StatusCode
}

func watch(t *testing.T, u string) <-chan struct{} {
	resp, err := http.Get(u)
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("放不了：%v", err)
	}
	if _, err := io.ReadFull(resp.Body, make([]byte, 1000)); err != nil {
		t.Fatal(err)
	}
	end := make(chan struct{})
	go func() { io.Copy(io.Discard, resp.Body); resp.Body.Close(); close(end) }()
	return end
}

func ended(t *testing.T, what string, end <-chan struct{}) {
	t.Helper()
	select {
	case <-end:
	case <-time.After(9 * time.Second):
		t.Error(what)
	}
}

func TestGuestTunnel(t *testing.T) {
	h := newHome(t)
	dev := newID(t)
	fp := dev.Fingerprint()
	if h.g.allowed(fp) || status(t, h.tunnel(dev, false)+"/health") == 200 {
		t.Fatal("没打开过链接的设备不该连上")
	}
	if e := h.who(fp, "aaaa", "wrong"); e != "denied" {
		t.Fatalf("密钥不对：%q", e)
	}
	if e := h.who(fp, "aaaa", "secret-aaaa"); e != "" {
		t.Fatalf("打开链接：%q", e)
	}
	if st, err := os.Stat(h.g.file); err != nil || st.Mode().Perm() != 0o600 {
		t.Error("访客名单要存下来，只有自己能读")
	}
	base := h.tunnel(dev, false)
	check := func(base string, want int, paths ...string) {
		t.Helper()
		for _, p := range paths {
			if c := status(t, base+p); c != want {
				t.Errorf("%s：%d，应该是 %d", p, c, want)
			}
		}
	}
	check(base, 200, "/health", "/k/s-aaaa-x/media/vfile/1/1.mp4", "/k/s-aaaa-x/share/guest/play?g=1&raw=1")
	check(base, 403, "/", "/setup", "/api/net", "/api/edge/request", "/k/s-bbbb-x/media/file/1/1.mp4", "/k/s-aaaa", "/k/session/library/ids", "//k/s-aaaa-x/a",
		"/k/s-aaaa-x/%2e%2e/%2e%2e/setup", "/k/s-aaaa-x%2f..%2f..%2fsetup", "/health/x")
	tcp := h.tunnel(dev, true) // TCP 那条路也认得出是哪台设备
	check(tcp, 200, "/k/s-aaaa-x/a")
	check(tcp, 403, "/setup", "/k/s-bbbb-x/a")

	// 又打开一条：两条都能看；停掉一条，凭它正在放的马上断，另一条接着放
	if e := h.who(fp, "bbbb", "secret-bbbb"); e != "" {
		t.Fatal(e)
	}
	a, b := watch(t, base+"/k/s-aaaa-x/slow"), watch(t, base+"/k/s-bbbb-x/slow")
	h.shares(0, "bbbb")
	ended(t, "停掉的那条还在放", a)
	check(base, 403, "/k/s-aaaa-x/a")
	check(base, 200, "/k/s-bbbb-x/a")
	select {
	case <-b:
		t.Error("另一条不该断")
	default:
	}
	// 都停了：整条通道断开，也连不回来
	h.shares(0)
	ended(t, "都停了还在放", b)
	if h.g.allowed(fp) || h.who(fp, "bbbb", "secret-bbbb") != "expired" {
		t.Error("停掉以后还认")
	}
	for t0 := time.Now(); status(t, base+"/health") == 200; time.Sleep(200 * time.Millisecond) {
		if time.Since(t0) > 9*time.Second {
			t.Fatal("通道没断")
		}
	}
}

func TestMemberWhoIsAlsoGuest(t *testing.T) {
	h := newHome(t)
	dev := newID(t)
	if e := h.who(dev.Fingerprint(), "aaaa", "secret-aaaa"); e != "" {
		t.Fatal(e)
	}
	if ok, why := h.g.ac.az.Pair(dev.Fingerprint(), core.PairProof("ABCD2345WXYZ", h.id.Fingerprint(), dev.Fingerprint())); !ok {
		t.Fatal(why)
	}
	base := h.tunnel(dev, false)
	if c := status(t, base+"/api/net"); c != 200 {
		t.Fatalf("成员什么都能要：%d", c)
	}
	m := watch(t, base+"/k/session/slow")
	h.codes(true) // 连接码被撤销：只剩访客身份
	ended(t, "凭成员身份正在放的没断", m)
	if c := status(t, base+"/api/net"); c != 403 {
		t.Errorf("撤销以后：%d", c)
	}
	if c := status(t, base+"/k/s-aaaa-x/a"); c != 200 {
		t.Errorf("分享的那部还能看：%d", c)
	}
}

// 先是访客、正看着，后来主人批准了、拿到连接码：同一条通道马上就是成员
func TestGuestBecomesMember(t *testing.T) {
	for _, tcp := range []bool{false, true} {
		h := newHome(t)
		dev := newID(t)
		if e := h.who(dev.Fingerprint(), "aaaa", "secret-aaaa"); e != "" {
			t.Fatal(e)
		}
		base, tun := h.tunnel2(dev, tcp)
		if c := status(t, base+"/api/net"); c != 403 {
			t.Fatalf("还是访客：%d", c)
		}
		tun.SetProof(core.PairProof("WRONGWRONG22", h.id.Fingerprint(), dev.Fingerprint()))
		if a, b := status(t, base+"/api/net"), status(t, base+"/k/s-aaaa-x/a"); a != 403 || b != 200 {
			t.Fatalf("连接码不对：还是访客，分享的照样能看：%d %d", a, b)
		}
		tun.SetCode("ABCD2345WXYZ")
		if c := status(t, base+"/api/net"); c != 200 {
			t.Fatalf("有了连接码（tcp=%v）：%d", tcp, c)
		}
	}
}

func TestGuestListLimits(t *testing.T) {
	log.SetOutput(io.Discard) // 五百多行「来看」
	defer log.SetOutput(os.Stderr)
	h := &home{t: t, dir: t.TempDir()}
	h.webFile = filepath.Join(h.dir, "web.json")
	var ids []string
	for i := range 17 {
		ids = append(ids, fmt.Sprintf("s%03d", i))
	}
	h.shares(0, ids...)
	open := func() *guests { return newGuests(h.dir, &access{file: h.webFile}, &web.Server{}) }
	g := open()
	dev := func(i int) string { return fmt.Sprintf("device-%04d", i) }
	for i := range maxGuests {
		if !g.add(dev(i), ids[i/maxPerShare]) {
			t.Fatalf("第 %d 台就记不下了", i)
		}
	}
	if g.add("device-new", ids[0]) || g.add("device-new", ids[16]) {
		t.Error("一条分享、总数都有上限")
	}
	if !g.add(dev(0), ids[0]) || !g.add(dev(0), ids[16]) {
		t.Error("记过的设备不受总数影响")
	}
	if g = open(); !g.allowed(dev(511)) || !g.may(dev(0), ids[16]) {
		t.Error("重启以后还认得")
	}
	h.shares(0, ids[1:]...)
	g = open()
	if g.allowed(dev(1)) || !g.add("device-new", ids[16]) || len(g.of) != maxGuests-maxPerShare+2 {
		t.Errorf("停掉的分享要清出位置：%d", len(g.of))
	}
}

func TestGuestBandwidth(t *testing.T) {
	h := newHome(t)
	h.shares(8, "aaaa") // 1 MB/s，开头放 2 MB
	dev := newID(t)
	if e := h.who(dev.Fingerprint(), "aaaa", "secret-aaaa"); e != "" {
		t.Fatal(e)
	}
	rec := httptest.NewRecorder()
	r := httptest.NewRequest("GET", "/k/s-aaaa-x/a", nil)
	t0 := time.Now()
	h.g.gate(dev.Fingerprint(), rec, r, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.Write(make([]byte, 3_500_000)) }))
	if d := time.Since(t0); rec.Body.Len() != 3_500_000 || d < 1200*time.Millisecond || d > 4*time.Second {
		t.Errorf("3.5 MB 用了 %v", d)
	}
}
