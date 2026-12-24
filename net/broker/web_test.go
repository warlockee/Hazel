package broker

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// 限流按真正的来源算：经 Worker 转来的看它写的头；别人自己写的头不算
func TestClientIP(t *testing.T) {
	for _, c := range []struct{ worker, client, cf, want string }{
		{"hazel.direct", "203.0.113.7", "2a06:98c0:3600::103", "203.0.113.7"},
		{"", "203.0.113.7", "198.51.100.9", "198.51.100.9"},
		{"evil.example", "203.0.113.7", "198.51.100.9", "198.51.100.9"},
		{"", "", "", "192.0.2.1"},
	} {
		r := httptest.NewRequest("POST", "/web", nil)
		r.Header.Set("Cf-Worker", c.worker)
		r.Header.Set("X-Hazel-Client", c.client)
		r.Header.Set("Cf-Connecting-Ip", c.cf)
		if got := clientIP(r); got != c.want {
			t.Errorf("%+v：%s", c, got)
		}
	}
}

func TestLimitPerClient(t *testing.T) {
	h := New().WebHandler()
	hit := func(ip string) int {
		r := httptest.NewRequest("POST", "/web?s=aaaaaaaaaa", strings.NewReader("{}"))
		r.Header.Set("Cf-Worker", "hazel.direct")
		r.Header.Set("X-Hazel-Client", ip)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Code
	}
	for range 40 {
		hit("203.0.113.7")
	}
	if a, b := hit("203.0.113.7"), hit("203.0.113.8"); a != 429 || b != 404 {
		t.Errorf("一个人试太多次不该连累别人：%d %d", a, b)
	}
}
