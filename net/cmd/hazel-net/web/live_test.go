package web

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pion/webrtc/v4"
)

// live 像网页那样连一次线上的服务器
func live(t *testing.T, p []string, sid string) (*webrtc.PeerConnection, *client) {
	t0 := time.Now()
	pc, _ := webrtc.NewPeerConnection(webrtc.Configuration{ICEServers: []webrtc.ICEServer{{URLs: []string{"stun:stun.cloudflare.com:3478"}}}})
	c := &client{pc: pc, in: make(chan webrtc.DataChannelMessage, 65536), open: make(chan struct{}), gone: make(chan struct{})}
	c.dc, _ = pc.CreateDataChannel("http", nil)
	c.sy, _ = pc.CreateDataChannel("sync", nil)
	c.dc.OnOpen(func() { close(c.open) })
	c.dc.OnMessage(func(m webrtc.DataChannelMessage) { c.in <- m })
	off, _ := pc.CreateOffer(nil)
	g := webrtc.GatheringCompletePromise(pc)
	pc.SetLocalDescription(off)
	<-g
	o := offer{ID: "s:" + p[1], Sid: sid, SDPs: []string{pc.LocalDescription().SDP}}
	o.Mac = mac(p[2], append([]string{"hazel-web/1", p[0], o.ID, o.Sid, o.Knock}, o.SDPs...)...)
	b, _ := json.Marshal(o)
	r, err := http.Post("https://signal.hazel.direct/web?s="+p[0], "application/json", bytes.NewReader(b))
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := io.ReadAll(r.Body)
	var a struct {
		SDPs []string
		Mac  string
		Err  string
	}
	if json.Unmarshal(raw, &a) != nil || a.Err != "" || a.Mac != mac(p[2], append([]string{"hazel-web-answer/1", o.Mac}, a.SDPs...)...) {
		t.Fatal("回话不对：", a.Err, r.StatusCode)
	}
	if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: a.SDPs[0]}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-c.open:
	case <-time.After(15 * time.Second):
		t.Fatal("连不上")
	}
	t.Logf("连上 %d ms", time.Since(t0).Milliseconds())
	return pc, c
}

// TestLive 从外网真的连一次：HAZEL_LIVE=<分享链接 # 后面那串>。平时跳过
func TestLive(t *testing.T) {
	l := os.Getenv("HAZEL_LIVE")
	if len(l) != 26 {
		t.Skip("没给链接")
	}
	p := []string{l[:10], l[10:14], l[14:]}
	pc, c := live(t, p, "live-test-1")
	defer pc.Close()
	pair, _ := pc.SCTP().Transport().ICETransport().GetSelectedCandidatePair()
	t.Logf("%s → %s", pair.Local.Typ, pair.Remote.Typ)
	base := "/k/s-" + p[1] + "-" + p[2]
	t1 := time.Now()
	_, _, body := c.get(t, 1, message{Path: base + "/share/guest/play?g=live-test-live-test-live-test"})
	var j struct {
		Data struct{ URL, Kind string }
	}
	json.Unmarshal(body, &j)
	t.Logf("问播放地址 %d ms，%s", time.Since(t1).Milliseconds(), j.Data.Kind)
	t2 := time.Now()
	st, _, body := c.get(t, 2, message{Path: j.Data.URL, Range: "bytes=0-39999999"})
	d := time.Since(t2).Seconds()
	t.Logf("取 %d MB：%d，%.1f 秒，%.0f Mbps", len(body)/1e6, st, d, float64(len(body))*8/d/1e6)
}

// TestLiveLong 连着取 HAZEL_SECS 秒（HAZEL_MBPS：像放片那样按这个速度取，0 = 有多快取多快），把停顿都记下来：
// 停的时候，同一条连接上的 UDP 包还来不来（raw）、另一条通道的回音还来不来（pong）——分得清是路断了还是我们这头卡住了
func TestLiveLong(t *testing.T) {
	l := os.Getenv("HAZEL_LIVE")
	if len(l) != 26 || os.Getenv("HAZEL_SECS") == "" {
		t.Skip("没给链接")
	}
	p := []string{l[:10], l[10:14], l[14:]}
	secs, _ := strconv.Atoi(os.Getenv("HAZEL_SECS"))
	mbps, _ := strconv.ParseFloat(os.Getenv("HAZEL_MBPS"), 64)
	pc, c := live(t, p, fmt.Sprintf("live-long-%d", time.Now().UnixNano()))
	defer pc.Close()
	var pong atomic.Int64
	c.sy.OnMessage(func(m webrtc.DataChannelMessage) { pong.Store(time.Now().UnixMilli()) })
	raw := func() (n uint64) {
		for _, s := range pc.GetStats() {
			if x, ok := s.(webrtc.TransportStats); ok {
				n += x.BytesReceived
			}
		}
		return
	}
	base := "/k/s-" + p[1] + "-" + p[2]
	_, _, body := c.get(t, 1, message{Path: base + "/share/guest/play?g=live-test-live-test-live-test"})
	var j struct {
		Data struct{ URL string }
	}
	json.Unmarshal(body, &j)
	const win = 4 << 20
	b, _ := json.Marshal(message{ID: 2, Path: j.Data.URL, Range: "bytes=0-", Credit: win})
	c.dc.SendText(string(b))
	t0, last, got, owed := time.Now(), time.Now(), int64(0), int64(0)
	tick, ping := time.NewTicker(100*time.Millisecond), time.NewTicker(300*time.Millisecond)
	var gapAt time.Time
	var gapRaw uint64
	stops, stopped := 0, time.Duration(0)
	for time.Since(t0) < time.Duration(secs)*time.Second {
		select {
		case m := <-c.in:
			if m.IsString {
				continue
			}
			if d := time.Since(last); d > 700*time.Millisecond {
				stops++
				stopped += d
				t.Logf("%5.1f 秒停了 %4d ms：期间收到 UDP %d KB，对钟的回音隔了 %d ms", last.Sub(t0).Seconds(), d.Milliseconds(), (raw()-gapRaw)/1000, time.Now().UnixMilli()-pong.Load())
			}
			last, gapAt = time.Now(), time.Time{}
			got += int64(len(m.Data) - 4)
			owed += int64(len(m.Data) - 4)
		case <-tick.C:
			if gapAt.IsZero() && time.Since(last) > 200*time.Millisecond {
				gapAt, gapRaw = last, raw()
			}
			if mbps > 0 { // 按放片的速度给额度
				if can := int64(time.Since(t0).Seconds()*mbps/8*1e6) + win - got; can < owed {
					continue
				}
			}
			if owed > 256<<10 {
				b, _ := json.Marshal(message{ID: 2, Credit: owed})
				c.dc.SendText(string(b))
				owed = 0
			}
		case <-ping.C:
			c.sy.SendText(`{"t":"ping","c":1}`)
		}
	}
	t.Logf("共 %d 秒，%d MB，平均 %.1f Mbps；停 %d 回，共 %.1f 秒", secs, got/1e6, float64(got)*8/time.Since(t0).Seconds()/1e6, stops, stopped.Seconds())
}
