package main

import (
	"context"
	"encoding/json"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	"hazel.direct/hazel-net/web"
	"hazel.direct/net/core"
)

// guests：拿着分享链接、用 App 来看的设备（经 web/who.go 核对过密钥）。它们走和成员一样的通道，
// 但只在那条分享还有效时放行，而且只碰得到那条分享名下的地址。
//
// 一台设备可以同时是几条分享的访客；同时也是成员的，照成员算。
type guests struct {
	file string
	ac   *access
	web  *web.Server

	mu    sync.Mutex
	of    map[string][]string // 设备指纹 → 分享编号
	going map[*flight]bool
}

const (
	maxPerShare = 32
	maxGuests   = 512
)

// flight 是正在进行的一个请求：凭什么放行的，和怎么掐断它。
type flight struct {
	dev, share string // share 空 = 凭成员身份
	cut        context.CancelFunc
}

func newGuests(dir string, ac *access, ws *web.Server) *guests {
	g := &guests{file: filepath.Join(dir, "net-guests.json"), ac: ac, web: ws, going: map[*flight]bool{}}
	if b, err := os.ReadFile(g.file); err == nil {
		json.Unmarshal(b, &g.of)
	}
	if g.of == nil {
		g.of = map[string][]string{}
	}
	return g
}

// join 接到 h 上：访客也能连进来，每个请求都过一遍 gate。
func (g *guests) join(ctx context.Context, h *core.Host) {
	member := h.Allow
	h.Member = member
	h.Allow = func(dev string) bool { return member(dev) || g.allowed(dev) }
	h.Gate = g.gate
	g.web.Guest = g.add
	go g.sweep(ctx)
}

func (g *guests) live(id string) bool {
	_, ok := g.ac.lookup("s:" + id)
	return ok
}

func (g *guests) shares(dev string) []string {
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.of[dev]
}

func (g *guests) allowed(dev string) bool { return slices.ContainsFunc(g.shares(dev), g.live) }

func (g *guests) may(dev, id string) bool {
	return id != "" && slices.Contains(g.shares(dev), id) && g.live(id)
}

// add 记下一台访客设备；人太多了返回 false。
func (g *guests) add(dev, id string) bool {
	g.mu.Lock()
	defer g.mu.Unlock()
	if slices.Contains(g.of[dev], id) {
		return true
	}
	of, n := map[string][]string{}, 0
	for d, ids := range g.of { // 顺手清掉已经停了的、到期的
		var keep []string
		for _, x := range ids {
			if g.live(x) {
				keep = append(keep, x)
			}
		}
		if len(keep) > 0 {
			of[d] = keep
		}
		if slices.Contains(keep, id) {
			n++
		}
	}
	g.of = of
	if n >= maxPerShare || len(of[dev]) == 0 && len(of) >= maxGuests {
		log.Printf("分享：访客设备太多，不再记新的")
		return false
	}
	of[dev] = append(slices.Clone(of[dev]), id)
	b, _ := json.Marshal(of)
	err := os.WriteFile(g.file+".tmp", b, 0o600)
	if err == nil {
		err = os.Rename(g.file+".tmp", g.file)
	}
	if err != nil {
		log.Printf("分享：访客名单写不进去，重启后要重新打开链接")
	}
	log.Printf("分享：App 来看，设备 %s…", dev[:6])
	return true
}

var sharePath = regexp.MustCompile(`^/k/s-([0-9A-Za-z]+)-`)

// gate 决定一个请求能不能转给 Hazel 服务：成员照旧；访客只给自己那条分享名下的地址，和探活用的 /health。
func (g *guests) gate(dev string, w http.ResponseWriter, r *http.Request, next http.Handler) {
	ctx, cut := context.WithCancel(r.Context())
	defer cut()
	f := &flight{dev: dev, cut: cut}
	if !g.ac.az.Allowed(dev) {
		if m := sharePath.FindStringSubmatch(r.URL.Path); m != nil && !strings.Contains(r.URL.Path, "..") {
			f.share = m[1]
		}
		if !g.may(dev, f.share) && !(r.URL.Path == "/health" && g.allowed(dev)) {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		w = &slowed{ResponseWriter: w, ctx: ctx, wait: g.web.GuestWait}
	}
	if r.URL.Path != "/health" {
		g.mu.Lock()
		g.going[f] = true
		g.mu.Unlock()
		defer func() {
			g.mu.Lock()
			delete(g.going, f)
			g.mu.Unlock()
		}()
	}
	next.ServeHTTP(w, r.WithContext(ctx))
}

// sweep：通道那边只复查「这台设备还能不能连着」。一台设备可能还有别的身份（另一条分享、连接码），通道不断，
// 但凭已经失效的那个身份正在传的，也要马上掐掉。
func (g *guests) sweep(ctx context.Context) {
	t := time.NewTicker(2 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		g.mu.Lock()
		list := make([]*flight, 0, len(g.going))
		for f := range g.going {
			list = append(list, f)
		}
		g.mu.Unlock()
		for _, f := range list {
			if f.share == "" && !g.ac.az.Allowed(f.dev) || f.share != "" && !g.may(f.dev, f.share) {
				f.cut()
			}
		}
	}
}

// slowed 按主人设的访客带宽上限往外写。
type slowed struct {
	http.ResponseWriter
	ctx  context.Context
	wait func(context.Context, int) bool
}

func (s *slowed) Unwrap() http.ResponseWriter { return s.ResponseWriter }

func (s *slowed) Write(b []byte) (n int, err error) {
	for len(b) > 0 {
		c := b[:min(len(b), 64<<10)]
		if !s.wait(s.ctx, len(c)) {
			return n, context.Cause(s.ctx)
		}
		m, err := s.ResponseWriter.Write(c)
		n += m
		if err != nil {
			return n, err
		}
		b = b[m:]
	}
	return n, nil
}
