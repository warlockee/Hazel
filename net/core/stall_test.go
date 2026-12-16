package core

import (
	"fmt"
	"io"
	"net/http"
	"testing"
	"time"
)

// 播放器缓冲够了就不再读（暂停着的、预加载的下一部）：这些停着不读的请求不能把新请求（跳转）的数据挡在外面。
func TestStalledStreamsDoNotStarveNew(t *testing.T) {
	r := newRig(t, nil)
	base := r.local(t)
	get := func(off int64) *http.Response {
		q, _ := http.NewRequest("GET", base+"/file", nil)
		q.Header.Set("Range", fmt.Sprintf("bytes=%d-", off))
		resp, err := http.DefaultClient.Do(q)
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}
	// 先各自快读一大段，把流的窗口撑到最大，然后停住不读
	for i := 0; i < 8; i++ {
		resp := get(int64(i) << 26)
		defer resp.Body.Close()
		t0 := time.Now()
		done := make(chan int64, 1)
		go func() { n, _ := io.CopyN(io.Discard, resp.Body, 96<<20); done <- n }()
		select {
		case n := <-done:
			t.Logf("第 %d 条读了 %dMB 用时 %v", i, n>>20, time.Since(t0))
		case <-time.After(8 * time.Second):
			t.Fatalf("第 %d 条 8 秒没读完（前面停着的把它挡住了）", i)
		}
	}
	time.Sleep(2 * time.Second) // 让发送方把窗口填满
	for i := 0; i < 5; i++ {
		t0 := time.Now()
		resp := get(int64(500+i) << 20)
		_, err := io.CopyN(io.Discard, resp.Body, 2<<20)
		resp.Body.Close()
		d := time.Since(t0)
		t.Logf("新请求取 2MB 用时 %v err=%v", d, err)
		if err != nil || d > 2*time.Second {
			t.Fatalf("被停着的请求挡住了：%v %v", d, err)
		}
	}
}
