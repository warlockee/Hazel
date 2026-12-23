package web

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"testing"
	"time"

	"github.com/pion/webrtc/v4"
)

// TestLive 从外网真的连一次：HAZEL_LIVE=<分享链接 # 后面那串>。平时跳过
func TestLive(t *testing.T) {
	l := os.Getenv("HAZEL_LIVE")
	if len(l) != 26 {
		t.Skip("没给链接")
	}
	p := []string{l[:10], l[10:14], l[14:]}
	t0 := time.Now()
	pc, _ := webrtc.NewPeerConnection(webrtc.Configuration{ICEServers: []webrtc.ICEServer{{URLs: []string{"stun:stun.cloudflare.com:3478"}}}})
	defer pc.Close()
	c := &client{pc: pc, in: make(chan webrtc.DataChannelMessage, 65536), open: make(chan struct{}), gone: make(chan struct{})}
	c.dc, _ = pc.CreateDataChannel("http", nil)
	c.dc.OnOpen(func() { close(c.open) })
	c.dc.OnMessage(func(m webrtc.DataChannelMessage) { c.in <- m })
	off, _ := pc.CreateOffer(nil)
	g := webrtc.GatheringCompletePromise(pc)
	pc.SetLocalDescription(off)
	<-g
	o := offer{ID: "s:" + p[1], Sid: "live-test-1", SDPs: []string{pc.LocalDescription().SDP}}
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
