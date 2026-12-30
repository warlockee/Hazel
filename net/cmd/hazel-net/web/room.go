package web

// 一起看：打开同一条分享链接的人，愿意的可以进同一个房间。房间只记「在不在放、从哪放、几点定的」，
// 谁动了就改它、告诉所有人；每个网页各自往那儿靠（deploy/web/site/share-together.js）。
// 走单独的通道，不排在视频数据后面：网页说的话走 "sync"，要按先后来；这里发出去的状态走 "state"，不分先后——
// 每条都是完整的，新的到了旧的就没用了（看 seq），路上丢一条不该让后面的都等它补上。
// 不进房间的人照常各看各的，只知道还有几个人也开着。

import (
	"encoding/json"
	"math"
	"sync"
	"time"

	"github.com/pion/webrtc/v4"
)

const (
	goneAfter = 5000 // 这么久没声音（毫秒）= 暂时不在：不再等他；再出声就自动回来
	waitMost  = 8000 // 最多等一个人这么久：再等下去全场都不动了，他好了自己追上来
	startLag  = 150  // 约好稍后一点同时起步，远的那位也来得及收到
)

type room struct {
	mu      sync.Mutex
	id      string
	playing bool
	pos, at float64           // at 时刻（毫秒）的位置是 pos（秒）
	here    map[*peer]float64 // 开着这个网页的人 → 最后一次出声
	in      map[*peer]bool    // 在一起看的人；false = 进来过、暂时没声音
	stalled map[*peer]float64 // 谁在等加载、从什么时候开始
	who     string            // 最后动手的那位（网页编号）和做了什么
	did     string
	seq     int
}

func nowMs() float64 { return float64(time.Now().UnixMicro()) / 1000 }

// room 只按分享编号分：访客进不了别人的房间，成员用自己的连接码登录时没有房间
func (s *Server) room(p *peer) *room {
	if !p.guest {
		return nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.rooms == nil {
		s.rooms = map[string]*room{}
	}
	r := s.rooms[p.id]
	if r == nil {
		r = &room{id: p.id, here: map[*peer]float64{}, in: map[*peer]bool{}, stalled: map[*peer]float64{}}
		s.rooms[p.id] = r
	}
	return r
}

func (p *peer) openSync(dc *webrtc.DataChannel) {
	r := p.s.room(p)
	if r == nil {
		return
	}
	// 第一句话可能比「通道开了」先到，两处都登记，先到的算
	enter := func() {
		r.mu.Lock()
		defer r.mu.Unlock()
		if p.sync != nil {
			return
		}
		p.sync = dc
		r.here[p] = nowMs()
		for q := range r.here { // 同一个网页换了网络重新连上来：旧的那条不算人
			if q != p && q.sid == p.sid {
				r.drop(q)
			}
		}
		r.tell()
	}
	dc.OnOpen(enter)
	dc.OnMessage(func(m webrtc.DataChannelMessage) {
		enter()
		p.heard.Store(time.Now().UnixMilli())
		var v map[string]any
		if len(m.Data) < 4096 && json.Unmarshal(m.Data, &v) == nil {
			r.handle(p, v)
		}
	})
}

// 下面几个都要拿着锁叫

func (r *room) count() (n int) {
	for _, ok := range r.in {
		if ok {
			n++
		}
	}
	return
}

// where：t 时刻片子放到哪了
func (r *room) where(t float64) float64 {
	if r.playing && len(r.stalled) == 0 {
		return r.pos + math.Max(0, t-r.at)/1000
	}
	return r.pos
}

func (r *room) set(pos, t float64) {
	r.pos, r.at = pos, t
	if r.playing {
		r.at += startLag
	}
}

func (r *room) unstall(p *peer, t float64) {
	if _, ok := r.stalled[p]; !ok {
		return
	}
	pos := r.where(t)
	delete(r.stalled, p)
	if len(r.stalled) == 0 {
		r.set(pos, t)
	}
}

func (r *room) leave(p *peer) {
	if _, ok := r.in[p]; !ok {
		return
	}
	r.unstall(p, nowMs())
	delete(r.in, p)
	if r.count() == 0 {
		r.playing = false
	}
}

func (r *room) drop(p *peer) {
	r.leave(p)
	delete(r.here, p)
}

// tell 告诉所有人。过一小会儿再各说两遍：丢了包，等它自己发现、补发，要好几个往返
func (r *room) tell() {
	r.seq++
	r.send()
	seq := r.seq
	for _, d := range []time.Duration{60, 180} {
		time.AfterFunc(d*time.Millisecond, func() {
			r.mu.Lock()
			defer r.mu.Unlock()
			if r.seq == seq {
				r.send()
			}
		})
	}
}

// send 每个人收到的只差「是不是我」
func (r *room) send() {
	for p := range r.here {
		in, joined := r.in[p]
		b, _ := json.Marshal(map[string]any{"t": "state", "seq": r.seq, "here": len(r.here), "peers": r.count(), "in": in && joined, "playing": r.playing, "pos": r.pos, "at": r.at,
			"waiting": len(r.stalled), "slow": r.stalled[p] != 0, "did": r.did, "me": r.who == p.sid})
		dc := p.down.Load()
		if dc == nil || dc.ReadyState() != webrtc.DataChannelStateOpen {
			dc = p.sync
		}
		dc.SendText(string(b))
	}
}

func (r *room) handle(p *peer, m map[string]any) {
	r.mu.Lock()
	defer r.mu.Unlock()
	t := nowMs()
	if _, ok := r.here[p]; !ok {
		return
	}
	r.here[p] = t
	in, joined := r.in[p]
	if joined && !in { // 刚才没声音，现在又有了
		r.in[p] = true
		r.tell()
	}
	pos, _ := m["pos"].(float64)
	if math.IsNaN(pos) || pos < 0 || pos > 1e6 {
		return
	}
	kind, _ := m["t"].(string)
	if kind == "ping" { // 对钟
		b, _ := json.Marshal(map[string]any{"t": "pong", "c": m["c"], "s": t})
		p.sync.SendText(string(b))
		return
	}
	if kind == "join" {
		if joined {
			return
		}
		if r.count() == 0 { // 第一个进来的（或者断线回来、房间里没别人）：按他现在看到的地方来
			r.playing = m["playing"] == true
			r.set(pos, t)
		}
		r.in[p] = true
		r.who, r.did = p.sid, "join"
		r.tell()
		return
	}
	if !joined {
		return
	}
	switch kind {
	case "play", "pause", "seek":
		if kind != "seek" {
			r.playing = kind == "play"
		}
		r.set(pos, t)
		if m["quiet"] != true { // 一个人看时报位置，不算动手
			r.who, r.did = p.sid, kind
		}
	case "stall": // 有人卡了：大家一起等
		if _, ok := r.stalled[p]; ok {
			return
		}
		r.pos, r.at = r.where(t), t
		r.stalled[p] = t
	case "ready":
		if _, ok := r.stalled[p]; !ok {
			return
		}
		r.unstall(p, t)
	case "leave":
		r.leave(p)
		r.who, r.did = p.sid, "leave"
	default:
		return
	}
	r.tell()
}

// tidy 半秒一次：太久没声音的不等、等太久的不等。返回 false = 房间可以拆了
func (r *room) tidy() bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	t, changed := nowMs(), false
	for p, heard := range r.here {
		if t-heard > goneAfter && r.in[p] {
			r.unstall(p, t)
			r.in[p] = false
			changed = true
		}
	}
	for p, since := range r.stalled {
		if t-since > waitMost {
			r.unstall(p, t)
			changed = true
		}
	}
	if changed {
		r.tell()
	}
	return len(r.here) > 0
}

func (s *Server) tidyRooms() {
	t := time.NewTicker(500 * time.Millisecond)
	defer t.Stop()
	for {
		select {
		case <-s.ctx.Done():
			return
		case <-t.C:
		}
		s.mu.Lock()
		list := make([]*room, 0, len(s.rooms))
		for _, r := range s.rooms {
			list = append(list, r)
		}
		s.mu.Unlock()
		for _, r := range list {
			if r.tidy() {
				continue
			}
			s.mu.Lock()
			r.mu.Lock()
			if len(r.here) == 0 {
				delete(s.rooms, r.id)
			}
			r.mu.Unlock()
			s.mu.Unlock()
		}
	}
}

func (s *Server) leaveRoom(p *peer) {
	s.mu.Lock()
	r := s.rooms[p.id]
	s.mu.Unlock()
	if r == nil {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, ok := r.here[p]; ok {
		r.drop(p)
		r.tell()
	}
}
