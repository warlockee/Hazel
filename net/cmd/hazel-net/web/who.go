package web

// App 打开分享链接：它不走 WebRTC，用自己的 QUIC 通道直接连。来这里报上设备指纹、用链接里的密钥签名，
// 核对通过就把这台设备记成那条分享的访客，回给它完整的服务器指纹和能试的地址。之后它就能像配对过的设备一样来连，
// 只是只碰得到那一部片（见 cmd/hazel-net 的 guests.go）。

import (
	"context"
	"crypto/hmac"
	"encoding/json"
	"net"
	"net/netip"
	"regexp"
	"strings"
	"time"

	"hazel.direct/net/core"
)

const maxHints = 6

var deviceRe = regexp.MustCompile(`^[a-z2-7]{52}$`)

// who 处理 {"who":1, …}；不是这种请求返回 false，照旧按浏览器的来。
func (s *Server) who(raw string) (string, bool) {
	var q struct {
		Who                  int
		ID, Sid, Device, Mac string
	}
	if json.Unmarshal([]byte(raw), &q) != nil || q.Who == 0 {
		return "", false
	}
	if q.Who != 1 || !strings.HasPrefix(q.ID, "s:") || len(q.Sid) < 8 || len(q.Sid) > 64 || !deviceRe.MatchString(q.Device) {
		return reject("bad"), true
	}
	ac, ok := s.Lookup(q.ID)
	if !ok {
		return reject("expired"), true
	}
	if !hmac.Equal([]byte(q.Mac), []byte(mac(ac.Secret, "hazel-who/1", s.FP[:min(len(s.FP), 10)], q.ID, q.Sid, q.Device))) {
		return reject("denied"), true
	}
	if s.Guest == nil || !s.Guest(q.Device, strings.TrimPrefix(q.ID, "s:")) {
		return reject("denied"), true
	}
	hints := s.hints()
	b, _ := json.Marshal(map[string]any{"fp": s.FP, "hints": hints, "mac": mac(ac.Secret, "hazel-who-answer/1", q.Mac, s.FP, strings.Join(hints, ","))})
	return string(b), true
}

// hints 是设备能试的地址：外网的在前，再是局域网的（服务端记下的、本机网卡上的；IPv4 在前）。
func (s *Server) hints() []string {
	a := s.addrs()
	all := append(append([]netip.AddrPort{}, a.Public...), a.LAN...)
	var v6 []netip.AddrPort
	for _, x := range core.LocalCandidates(s.conn.LocalAddr().(*net.UDPAddr).Port) {
		if x.Addr().Is4() {
			all = append(all, x)
		} else {
			v6 = append(v6, x)
		}
	}
	out, seen := []string{}, map[netip.AddrPort]bool{}
	for _, x := range append(all, v6...) {
		if x.IsValid() && !seen[x] && len(out) < maxHints {
			seen[x] = true
			out = append(out, x.String())
		}
	}
	return out
}

// GuestWait：访客经通道拿 n 个字节之前先等一等——和浏览器来的访客共用主人设的那个上限。返回 false = 不用等了，请求已取消。
func (s *Server) GuestWait(ctx context.Context, n int) bool {
	lim := s.GuestBps()
	if lim <= 0 {
		return true
	}
	d := s.guests.take(float64(n), lim)
	if d <= 0 {
		return true
	}
	select {
	case <-time.After(d):
		return true
	case <-ctx.Done():
		return false
	}
}
