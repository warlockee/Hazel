package main

import (
	"encoding/json"
	"os"
	"sync"
	"time"

	"hazel.direct/hazel-net/web"
	"hazel.direct/net/core"
)

// access 回答「这个编号的密钥是什么」：分享（服务端写在 web.json 里）和连接码（codes.json）。
type access struct {
	file string // 服务端写的：{shares:[{id, secret, until}], guest_mbps, max}
	az   *core.Authz

	mu     sync.Mutex
	at     time.Time
	mtime  time.Time
	shares map[string]share
	mbps   float64
	max    int
}

type share struct {
	Secret string `json:"secret"`
	Until  int64  `json:"until"` // 毫秒
}

func (a *access) refresh() {
	if time.Since(a.at) < time.Second {
		return
	}
	a.at = time.Now()
	st, err := os.Stat(a.file)
	if err != nil {
		a.shares = nil
		return
	}
	if st.ModTime().Equal(a.mtime) && a.shares != nil {
		return
	}
	b, err := os.ReadFile(a.file)
	var d struct {
		Shares map[string]share `json:"shares"`
		Mbps   float64          `json:"guest_mbps"`
		Max    int              `json:"max"`
	}
	if err != nil || json.Unmarshal(b, &d) != nil {
		a.shares = nil
		return
	}
	a.mtime, a.shares, a.mbps, a.max = st.ModTime(), d.Shares, d.Mbps, d.Max
	if a.shares == nil {
		a.shares = map[string]share{}
	}
}

func (a *access) lookup(id string) (web.Access, bool) {
	if len(id) < 3 {
		return web.Access{}, false
	}
	switch id[:2] {
	case "s:":
		a.mu.Lock()
		defer a.mu.Unlock()
		a.refresh()
		s, ok := a.shares[id[2:]]
		if !ok { // 刚分享出来就点开：不用缓存，再看一眼文件
			a.at = time.Time{}
			a.refresh()
			s, ok = a.shares[id[2:]]
		}
		if !ok || s.Secret == "" || time.Now().UnixMilli() > s.Until {
			return web.Access{}, false
		}
		return web.Access{Secret: s.Secret, Guest: true, Max: a.max}, true
	case "c:":
		code, ok := a.az.Code(id[2:])
		return web.Access{Secret: code}, ok
	}
	return web.Access{}, false
}

func (a *access) guestBps() float64 {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.refresh()
	return a.mbps * 1e6 / 8
}
