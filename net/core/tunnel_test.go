package core

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"sync/atomic"
	"testing"
	"time"

	"hazel.direct/net/core/quic"
)

// pattern 是一个按偏移可算出内容的“文件”，用来核对 Range 取回的字节对不对。
type pattern struct{ size, off int64 }

func (p *pattern) Read(b []byte) (int, error) {
	if p.off >= p.size {
		return 0, io.EOF
	}
	n := int64(len(b))
	if n > p.size-p.off {
		n = p.size - p.off
	}
	for i := int64(0); i < n; i++ {
		x := p.off + i
		b[i] = byte(x ^ x>>8 ^ x>>16)
	}
	p.off += n
	return int(n), nil
}
func (p *pattern) Seek(o int64, w int) (int64, error) {
	switch w {
	case io.SeekStart:
		p.off = o
	case io.SeekCurrent:
		p.off += o
	case io.SeekEnd:
		p.off = p.size + o
	}
	return p.off, nil
}

type rig struct {
	srvID, devID *Identity
	addr         net.Addr
	slowCancels  atomic.Int32
}

func udp(t testing.TB) *quic.Transport {
	pc, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	tr := &quic.Transport{Conn: pc}
	t.Cleanup(func() { tr.Close(); pc.Close() })
	return tr
}

func newRig(t testing.TB, allow func(string) bool) *rig {
	r := &rig{}
	var err error
	if r.srvID, err = LoadOrCreate(t.TempDir()); err != nil {
		t.Fatal(err)
	}
	if r.devID, err = LoadOrCreate(t.TempDir()); err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/file", func(w http.ResponseWriter, q *http.Request) {
		http.ServeContent(w, q, "f.bin", time.Time{}, &pattern{size: 1 << 30})
	})
	mux.HandleFunc("/slow", func(w http.ResponseWriter, q *http.Request) { // 像转封装：一直输出，直到被取消
		w.Header().Set("Content-Type", "video/x-matroska")
		buf := make([]byte, 64<<10)
		for {
			if _, err := w.Write(buf); err != nil {
				r.slowCancels.Add(1)
				return
			}
			select {
			case <-q.Context().Done():
				r.slowCancels.Add(1)
				return
			default:
			}
		}
	})
	up := httptest.NewServer(mux)
	t.Cleanup(up.Close)
	u, _ := url.Parse(up.URL)
	tr := udp(t)
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	if allow == nil {
		allow = func(fp string) bool { return fp == r.devID.Fingerprint() }
	}
	go Serve(ctx, tr, r.srvID.ServerTLS(allow), u)
	r.addr = tr.Conn.LocalAddr()
	return r
}

func (r *rig) local(t testing.TB) string {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, err := Dial(ctx, udp(t), r.addr, r.devID.ClientTLS(r.srvID.Fingerprint()))
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(c.Handler(""))
	t.Cleanup(func() { ts.Close(); c.Close() })
	return ts.URL
}

func TestRangeBytesAreExact(t *testing.T) {
	base := newRig(t, nil).local(t)
	for _, off := range []int64{0, 1, 65535, 123456789, 1<<30 - 4096} {
		req, _ := http.NewRequest("GET", base+"/file", nil)
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", off, off+4095))
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		got, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		want, _ := io.ReadAll(io.LimitReader(&pattern{size: 1 << 30, off: off}, 4096))
		if resp.StatusCode != 206 || !bytes.Equal(got, want) {
			t.Fatalf("off %d: status %d, %d bytes, equal=%v", off, resp.StatusCode, len(got), bytes.Equal(got, want))
		}
		if cr := resp.Header.Get("Content-Range"); cr != fmt.Sprintf("bytes %d-%d/%d", off, off+4095, 1<<30) {
			t.Fatalf("Content-Range %q", cr)
		}
	}
	resp, err := http.Get(base + "/file?x=1")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	req, _ := http.NewRequest("GET", base+"/file", nil)
	req.Header.Set("Range", "bytes=9999999999-")
	resp, _ = http.DefaultClient.Do(req)
	if resp.StatusCode != 416 {
		t.Fatalf("越界 Range 应返回 416，得到 %d", resp.StatusCode)
	}
	resp.Body.Close()
}

func TestWrongServerIsRejected(t *testing.T) {
	r := newRig(t, nil)
	other, _ := LoadOrCreate(t.TempDir())
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, err := Dial(ctx, udp(t), r.addr, r.devID.ClientTLS(other.Fingerprint()))
	if err == nil || !errors.Is(err, ErrWrongServer) && !bytes.Contains([]byte(err.Error()), []byte(ErrWrongServer.Error())) {
		t.Fatalf("指纹不符必须拒绝，得到 %v", err)
	}
}

func TestUnknownDeviceIsRejected(t *testing.T) {
	r := newRig(t, nil)
	stranger, _ := LoadOrCreate(t.TempDir())
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, err := Dial(ctx, udp(t), r.addr, stranger.ClientTLS(r.srvID.Fingerprint()))
	if err == nil { // TLS 1.3 下客户端可能先认为握手完成，随后被服务器关闭：必须拿不到任何数据
		ts := httptest.NewServer(c.Handler(""))
		defer ts.Close()
		resp, gerr := http.Get(ts.URL + "/file")
		if gerr == nil && resp.StatusCode == 200 {
			t.Fatal("未授权设备拿到了数据")
		}
	}
}

func TestCancelReachesUpstream(t *testing.T) {
	r := newRig(t, nil)
	base := r.local(t)
	ctx, cancel := context.WithCancel(context.Background())
	req, _ := http.NewRequestWithContext(ctx, "GET", base+"/slow", nil)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	io.CopyN(io.Discard, resp.Body, 4<<20)
	t0 := time.Now()
	cancel()
	resp.Body.Close()
	for r.slowCancels.Load() == 0 {
		if time.Since(t0) > 2*time.Second {
			t.Fatal("取消没有传到上游")
		}
		time.Sleep(2 * time.Millisecond)
	}
	t.Logf("取消传到上游用时 %d ms", time.Since(t0).Milliseconds())
	// 取消之后，新请求必须立刻可用
	t1 := time.Now()
	req2, _ := http.NewRequest("GET", base+"/file", nil)
	req2.Header.Set("Range", "bytes=500000000-500004095")
	resp2, err := http.DefaultClient.Do(req2)
	if err != nil || resp2.StatusCode != 206 {
		t.Fatalf("取消后的新请求失败 %v", err)
	}
	io.Copy(io.Discard, resp2.Body)
	resp2.Body.Close()
	t.Logf("取消后新 Range 请求用时 %d ms", time.Since(t1).Milliseconds())
}

func TestRapidSeeks(t *testing.T) {
	r := newRig(t, nil)
	base := r.local(t)
	for i := 0; i < 100; i++ {
		ctx, cancel := context.WithCancel(context.Background())
		req, _ := http.NewRequestWithContext(ctx, "GET", base+"/file", nil)
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", int64(i)*9_000_000))
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatalf("第 %d 次: %v", i, err)
		}
		io.CopyN(io.Discard, resp.Body, 256<<10)
		cancel()
		resp.Body.Close()
	}
}

func BenchmarkThroughput(b *testing.B) {
	base := newRig(b, nil).local(b)
	const n = 512 << 20
	b.SetBytes(n)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		req, _ := http.NewRequest("GET", base+"/file", nil)
		req.Header.Set("Range", fmt.Sprintf("bytes=0-%d", n-1))
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			b.Fatal(err)
		}
		m, _ := io.Copy(io.Discard, resp.Body)
		resp.Body.Close()
		if m != n {
			b.Fatalf("只收到 %d", m)
		}
	}
}

func TestDialRaceSkipsDeadCandidates(t *testing.T) {
	r := newRig(t, nil)
	ctx := context.Background()
	ep, err := NewEndpoint(ctx, "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ep.Close()
	good := r.addr.(*net.UDPAddr).AddrPort()
	dead := netip.MustParseAddrPort("127.0.0.1:9") // 没人听
	res, err := ep.DialRace(ctx, []netip.AddrPort{dead, good}, r.devID, r.srvID.Fingerprint(), 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Client.Close()
	if res.Winner != good {
		t.Fatalf("胜出的应是可达的候选，得到 %v", res.Winner)
	}
	ts := httptest.NewServer(res.Client.Handler(""))
	defer ts.Close()
	req, _ := http.NewRequest("GET", ts.URL+"/file", nil)
	req.Header.Set("Range", "bytes=0-99")
	resp, err := http.DefaultClient.Do(req)
	if err != nil || resp.StatusCode != 206 {
		t.Fatalf("竞速返回后连接必须仍可用: %v", err)
	}
	resp.Body.Close()
	t.Logf("竞速用时 %d ms", res.Elapsed.Milliseconds())
}

func TestStunAndPunchShareThePort(t *testing.T) {
	ctx := context.Background()
	a, _ := NewEndpoint(ctx, "127.0.0.1:0")
	b, _ := NewEndpoint(ctx, "127.0.0.1:0")
	defer a.Close()
	defer b.Close()
	bAddr := netip.MustParseAddrPort(fmt.Sprintf("127.0.0.1:%d", b.LocalPort()))
	go a.Punch(ctx, []netip.AddrPort{bAddr}, time.Second)
	select {
	case got := <-b.Seen():
		if int(got.Port()) != a.LocalPort() {
			t.Fatalf("观察到的端口 %d != %d", got.Port(), a.LocalPort())
		}
	case <-time.After(2 * time.Second):
		t.Fatal("没收到打洞包")
	}
	select { // b 回了应答，a 也应观察到 b
	case <-a.Seen():
	case <-time.After(2 * time.Second):
		t.Fatal("没收到打洞应答")
	}
}
