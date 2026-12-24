package broker

// 浏览器的入口：和设备用同一个端口。浏览器经 CDN 用普通 HTTPS 来，把「我想连哪台服务器」和自己的连接信息交过来，
// 牵线服务原样转给那台服务器，再把回话带回去。里面的内容由浏览器和服务器用分享链接里的密钥互相签名：
// 牵线服务改不了（改了对方就不认），也不知道密钥是什么。视频不从这里走。

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"io"
	"math/big"
	"net"
	"net/http"
	"regexp"
	"strings"
	"sync"
	"time"
)

type webServer struct {
	conf *tls.Config
	in   chan net.Conn
	done <-chan struct{}
	addr net.Addr
}

func (w *webServer) give(c net.Conn) {
	select {
	case w.in <- c:
	case <-time.After(2 * time.Second):
		c.Close()
	}
}
func (w *webServer) Accept() (net.Conn, error) {
	select {
	case c := <-w.in:
		return c, nil
	case <-w.done:
		return nil, net.ErrClosed
	}
}
func (w *webServer) Close() error   { return nil }
func (w *webServer) Addr() net.Addr { return w.addr }

func (b *Broker) webServer(ctx context.Context, addr net.Addr) (*webServer, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	// CDN 到这里的一段用自签证书（CDN 那头是正式证书）；身份不靠它，靠分享链接里的密钥
	t := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "hazel broker"}, NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().AddDate(10, 0, 0)}
	der, err := x509.CreateCertificate(rand.Reader, t, t, &key.PublicKey, key)
	if err != nil {
		return nil, err
	}
	w := &webServer{in: make(chan net.Conn), done: ctx.Done(), addr: addr, conf: &tls.Config{
		Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key}}, NextProtos: []string{"http/1.1"}, MinVersion: tls.VersionTLS12}}
	srv := &http.Server{Handler: b.WebHandler(), ReadTimeout: 15 * time.Second, WriteTimeout: 20 * time.Second, IdleTimeout: 90 * time.Second, MaxHeaderBytes: 16 << 10}
	go srv.Serve(w)
	go func() { <-ctx.Done(); srv.Close() }()
	return w, nil
}

var fpRe = regexp.MustCompile(`^[a-z2-7]{10}$`) // 指纹的前 10 位：链接要短。撞上了也只是连不上——网页和服务器还要用链接里的密钥互相核对

// WebHandler：POST /web?s=<服务器指纹前 10 位>，正文原样转给服务器，回它的话。
func (b *Broker) WebHandler() http.Handler {
	lim := &limiter{hits: map[string][]time.Time{}}
	mux := http.NewServeMux()
	mux.HandleFunc("/web", func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Access-Control-Allow-Origin", "*") // 不带 Cookie，谁的网页来问都一样：认不认由服务器看签名
		h.Set("Cache-Control", "no-store")
		if r.Method == http.MethodOptions {
			h.Set("Access-Control-Allow-Methods", "POST")
			h.Set("Access-Control-Allow-Headers", "content-type")
			h.Set("Access-Control-Max-Age", "86400")
			return
		}
		fail := func(code int, why string) {
			h.Set("Content-Type", "application/json")
			w.WriteHeader(code)
			json.NewEncoder(w).Encode(map[string]string{"err": why})
		}
		fp := r.URL.Query().Get("s")
		if r.Method != http.MethodPost || !fpRe.MatchString(fp) {
			fail(400, "bad")
			return
		}
		if !lim.ok("ip:"+clientIP(r), 40) || !lim.ok("s:"+fp, 240) {
			fail(429, "slow")
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, 160<<10+1))
		if err != nil || len(body) > 160<<10 || !json.Valid(body) {
			fail(400, "bad")
			return
		}
		b.Stats.Web.Add(1)
		b.mu.Lock()
		srv := b.byShort(fp)
		b.mu.Unlock()
		if srv == nil {
			fail(404, "offline")
			return
		}
		if !srv.web { // 服务器版本太旧，还不会接浏览器
			fail(404, "old")
			return
		}
		ans := b.ask(srv, Msg{T: "web", Web: string(body)}, 8*time.Second)
		if !ans.OK || !json.Valid([]byte(ans.Web)) {
			fail(504, "offline")
			return
		}
		h.Set("Content-Type", "application/json")
		io.WriteString(w, ans.Web)
	})
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { http.NotFound(w, r) })
	return mux
}

func clientIP(r *http.Request) string {
	// 分享页经本站的 Worker 转来：牵线这头看到的来源都是同一个，真正的来源由 Worker 写在头里。
	// Cf-Worker 是 Cloudflare 自己填的，外面来的请求带不进来
	if v := r.Header.Get("X-Hazel-Client"); v != "" && r.Header.Get("Cf-Worker") == "hazel.direct" {
		return v
	}
	if v := r.Header.Get("Cf-Connecting-Ip"); v != "" {
		return v
	}
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	return strings.TrimPrefix(host, "::ffff:")
}

// limiter：每个来源一分钟最多 n 次。
type limiter struct {
	mu   sync.Mutex
	hits map[string][]time.Time
}

func (l *limiter) ok(k string, n int) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	if len(l.hits) > 20000 {
		for x, v := range l.hits {
			if now.Sub(v[len(v)-1]) > time.Minute {
				delete(l.hits, x)
			}
		}
	}
	v := l.hits[k]
	for len(v) > 0 && now.Sub(v[0]) > time.Minute {
		v = v[1:]
	}
	if len(v) >= n {
		l.hits[k] = v
		return false
	}
	l.hits[k] = append(v, now)
	return true
}

// byShort 按指纹前 10 位找服务器；要拿着 b.mu。先来的占着这个短名字，后来的抢不走
func (b *Broker) byShort(s string) *peer {
	return b.servers[b.short[s]]
}
