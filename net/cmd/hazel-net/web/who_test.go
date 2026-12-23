package web

import (
	"encoding/json"
	"net/netip"
	"strings"
	"testing"
)

type whoAns struct {
	FP    string
	Hints []string
	Mac   string
	Err   string
}

func TestWho(t *testing.T) {
	x := setup(t)
	x.FP = strings.Repeat("srv234567a", 6)[:52]
	dev, other := strings.Repeat("a", 52), strings.Repeat("b", 52)
	got, full := map[string]string{}, false
	x.Guest = func(d, id string) bool {
		if !full {
			got[d] = id
		}
		return !full
	}
	type req struct {
		Who    int    `json:"who"`
		ID     string `json:"id"`
		Sid    string `json:"sid"`
		Device string `json:"device"`
		Mac    string `json:"mac"`
	}
	ask := func(id, secret, device string, fix func(*req)) (req, whoAns) {
		q := req{1, id, "session-1", device, mac(secret, "hazel-who/1", x.FP[:10], id, "session-1", device)}
		if fix != nil {
			fix(&q)
		}
		b, _ := json.Marshal(q)
		var a whoAns
		if err := json.Unmarshal([]byte(x.Answer(string(b))), &a); err != nil {
			t.Fatal(err)
		}
		return q, a
	}
	for _, c := range []struct {
		name, id, secret, want string
		fix                    func(*req)
	}{
		{"不知道密钥", "s:abc", "wrong", "denied", nil},
		{"牵线服务换成别的设备", "s:abc", "k1", "denied", func(q *req) { q.Device = other }},
		{"签名截短", "s:abc", "k1", "denied", func(q *req) { q.Mac = q.Mac[:40] }},
		{"换了会话编号", "s:abc", "k1", "denied", func(q *req) { q.Sid = "session-2" }},
		{"没有这条分享", "s:zzz", "k1", "expired", nil},
		{"连接码不走这里", "c:dev", "k2", "bad", nil},
		{"设备指纹不像样", "s:abc", "k1", "bad", func(q *req) { q.Device = "../x" }},
		{"会话编号太短", "s:abc", "k1", "bad", func(q *req) { q.Sid = "1" }},
		{"没见过的版本", "s:abc", "k1", "bad", func(q *req) { q.Who = 2 }},
	} {
		if _, a := ask(c.id, c.secret, dev, c.fix); a.Err != c.want || a.FP != "" {
			t.Errorf("%s：得到 %q，应该是 %q", c.name, a.Err, c.want)
		}
	}
	if len(got) != 0 {
		t.Fatal("没核对通过的不该记下")
	}
	q, a := ask("s:abc", "k1", dev, nil)
	if a.Err != "" || a.FP != x.FP || got[dev] != "abc" {
		t.Fatalf("应该通过：%q", a.Err)
	}
	if len(a.Hints) == 0 || len(a.Hints) > maxHints || !strings.HasPrefix(a.Hints[0], "127.0.0.1:") {
		t.Fatalf("地址提示不对：%d 个", len(a.Hints))
	}
	for _, h := range a.Hints {
		if _, err := netip.ParseAddrPort(h); err != nil {
			t.Error("地址提示不是 ip:port")
		}
	}
	sign := func(fp string, hints []string) string {
		return mac("k1", "hazel-who-answer/1", q.Mac, fp, strings.Join(hints, ","))
	}
	if a.Mac != sign(a.FP, a.Hints) {
		t.Error("回话的签名不对")
	}
	if a.Mac == sign(other, a.Hints) || a.Mac == sign(a.FP, append([]string{"203.0.113.9:1"}, a.Hints...)) {
		t.Error("签名要管住指纹和地址")
	}
	full = true
	if _, a = ask("s:abc", "k1", dev, nil); a.Err != "denied" {
		t.Errorf("记不下了：%q", a.Err)
	}
	x.mu.Lock()
	delete(x.ac, "s:abc")
	x.mu.Unlock()
	if _, a = ask("s:abc", "k1", dev, nil); a.Err != "expired" {
		t.Errorf("停掉以后：%q", a.Err)
	}
}
