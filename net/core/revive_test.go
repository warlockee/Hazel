package core

import (
	"fmt"
	"net/http"
	"testing"
	"time"
)

// 本机入口的监听被收走（手机后台久了会这样）：在同一个端口上自己重开。
func TestLoopbackEntryReopensOnSamePort(t *testing.T) {
	id, err := LoadOrCreate(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	tun := &Tunnel{ID: id, Broker: BrokerAddr{Addr: "127.0.0.1:9", FP: id.Fingerprint()}, ServerFP: id.Fingerprint(), NoReport: true}
	port, err := tun.Start()
	if err != nil {
		t.Fatal(err)
	}
	defer tun.Close()
	reach := func() bool {
		c := http.Client{Timeout: 2 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
		resp, err := c.Get(fmt.Sprintf("http://127.0.0.1:%d/x", port))
		if err != nil {
			return false
		}
		resp.Body.Close()
		return true // 连不上服务器会回 502，但入口本身是通的
	}
	if !reach() {
		t.Fatal("入口应可达")
	}
	for i := 0; i < 3; i++ {
		tun.mu.Lock()
		tun.ln.Close() // 相当于系统把端口收走
		tun.mu.Unlock()
		ok := false
		for j := 0; j < 30 && !ok; j++ {
			time.Sleep(50 * time.Millisecond)
			ok = reach()
		}
		if !ok {
			t.Fatalf("第 %d 次：入口没有在原端口上重开", i+1)
		}
	}
	tun.Revive() // 入口好好的：不应该动它
	if !reach() {
		t.Fatal("Revive 之后入口应仍可达")
	}
	tun.Close()
	time.Sleep(300 * time.Millisecond)
	if reach() {
		t.Fatal("Close 之后入口不应再重开")
	}
}
