package core

import (
	"crypto/hmac"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// 设备授权。
//
// Hazel 服务端原本就有“设备连接码”：管理员给每台设备发一个码，随时可以吊销。远程访问沿用它，不另搞一套：
//   - 设备第一次来连时，带上“我知道某个连接码”的证明（PairProof：用连接码对“服务器指纹 + 设备指纹”做 HMAC）。
//     证明里没有连接码本身，牵线服务转交时看不到码，换一台设备（指纹不同）也重放不了。
//   - 服务器核对通过，就把这台设备的指纹记在那个连接码名下。之后设备凭自己的密钥就能连。
//   - 管理员吊销那个连接码，名下所有设备指纹立刻失效。
//
// 没通过授权的设备，服务器既不告诉牵线服务自己的地址，也不接受它的握手。

// PairProof 由设备计算。
func PairProof(code, serverFP, deviceFP string) string {
	m := hmac.New(sha256.New, []byte(normCode(code)))
	m.Write([]byte("hazel-pair/1\n" + serverFP + "\n" + deviceFP))
	return hex.EncodeToString(m.Sum(nil))[:40]
}

// normCode 与服务端 codes-lib.mjs 的规范化一致：忽略大小写和分隔符，O→0，I/L→1。
func normCode(c string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(c) {
		switch {
		case r == 'O':
			b.WriteByte('0')
		case r == 'I' || r == 'L':
			b.WriteByte('1')
		case r >= '0' && r <= '9' || r >= 'A' && r <= 'Z':
			b.WriteRune(r)
		}
	}
	return b.String()
}

func codeID(norm string) string {
	h := sha1.Sum([]byte(norm))
	return hex.EncodeToString(h[:])[:8]
}

// Authz 读服务端的设备清单（codes.json，只读），自己只保存“哪个设备指纹属于哪个连接码”。
type Authz struct {
	CodesFile string // 服务端的 codes.json
	StateDir  string // 存 net-devices.json
	ServerFP  string

	mu     sync.Mutex
	at     time.Time
	mtime  time.Time
	active map[string]string // 连接码编号 → 规范化的码（只含未吊销的）
	bound  map[string]string // 设备指纹 → 连接码编号
	loaded bool
	next   int64 // 最早一个限期的连接码什么时候到期（毫秒）：到点要重算
	fails  []time.Time
	bad    map[string]bool // 已经判过不对的（设备, 证明）：同一个再来不重复计数（设备会自动重试，不能因此把配对锁死）
}

const (
	maxPerCode   = 8  // 一个连接码名下最多记这么多设备指纹（重装 App 会换指纹）
	maxPairFails = 20 // 10 分钟内配对失败超过这么多次就先不再受理（防猜码）
)

func (a *Authz) statePath() string { return filepath.Join(a.StateDir, "net-devices.json") }

// refresh 2 秒内不重复读盘；持锁调用。
func (a *Authz) refresh() {
	if !a.loaded {
		a.loaded = true
		a.bound = map[string]string{}
		if b, err := os.ReadFile(a.statePath()); err == nil {
			json.Unmarshal(b, &a.bound)
		}
	}
	if time.Since(a.at) < 2*time.Second {
		return
	}
	a.at = time.Now()
	st, err := os.Stat(a.CodesFile)
	if err != nil {
		a.active = nil // 读不到清单：谁也不放行
		return
	}
	if st.ModTime().Equal(a.mtime) && a.active != nil && (a.next == 0 || time.Now().UnixMilli() < a.next) {
		return
	}
	b, err := os.ReadFile(a.CodesFile)
	if err != nil {
		a.active = nil
		return
	}
	var doc struct {
		Codes []struct {
			Code    string `json:"code"`
			Revoked bool   `json:"revoked"`
			Until   int64  `json:"until"` // 毫秒；0 = 长期
		} `json:"codes"`
	}
	if json.Unmarshal(b, &doc) != nil {
		a.active = nil
		return
	}
	a.mtime = st.ModTime()
	a.active = map[string]string{}
	next := int64(0)
	defer func() { a.next = next }()
	for _, e := range doc.Codes {
		if e.Until > 0 {
			if now := time.Now().UnixMilli(); now >= e.Until {
				continue
			} else if next == 0 || e.Until < next {
				next = e.Until
			}
		}
		if n := normCode(e.Code); !e.Revoked && len(n) >= 8 {
			a.active[codeID(n)] = n
		}
	}
}

// Allowed：这台设备配对过，而且它名下的连接码没有被吊销。
func (a *Authz) Allowed(deviceFP string) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.refresh()
	id, ok := a.bound[deviceFP]
	if !ok {
		return false
	}
	_, ok = a.active[id]
	return ok
}

// Code 按编号取连接码（规范化的）；已吊销、已到期的没有。
func (a *Authz) Code(id string) (string, bool) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.refresh()
	c, ok := a.active[id]
	if !ok { // 刚批准就来登录：不用缓存，再看一眼文件
		a.at = time.Time{}
		a.refresh()
		c, ok = a.active[id]
	}
	return c, ok
}

// Pair 核对设备带来的证明；通过就记下这台设备。返回 (是否通过, 给日志看的原因)。
func (a *Authz) Pair(deviceFP, proof string) (bool, string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.at = time.Time{} // 刚建的连接码马上就会有人来配对：这里不用缓存，直接看文件有没有变
	before := a.mtime
	a.refresh()
	if !a.mtime.Equal(before) || a.bad == nil || len(a.bad) > 512 {
		a.bad = map[string]bool{} // 清单变了：以前不对的现在可能对了
	}
	if a.bad[deviceFP+proof] {
		return false, "证明不对（重复）"
	}
	now := time.Now()
	keep := a.fails[:0]
	for _, t := range a.fails {
		if now.Sub(t) < 10*time.Minute {
			keep = append(keep, t)
		}
	}
	a.fails = keep
	if len(a.fails) >= maxPairFails {
		return false, "配对失败次数过多，暂停受理"
	}
	for id, code := range a.active {
		if !hmac.Equal([]byte(PairProof(code, a.ServerFP, deviceFP)), []byte(proof)) {
			continue
		}
		n := 0
		for fp, x := range a.bound {
			if _, live := a.active[x]; !live {
				delete(a.bound, fp) // 顺手清掉已吊销的码名下的设备
			} else if x == id {
				n++
			}
		}
		if n >= maxPerCode {
			return false, "这个连接码名下的设备太多"
		}
		a.bound[deviceFP] = id
		b, _ := json.MarshalIndent(a.bound, "", " ")
		os.MkdirAll(a.StateDir, 0o700)
		tmp := a.statePath() + ".tmp"
		if os.WriteFile(tmp, b, 0o600) == nil {
			os.Rename(tmp, a.statePath())
		}
		return true, "配对成功"
	}
	a.fails = append(a.fails, now)
	a.bad[deviceFP+proof] = true
	return false, "证明不对"
}
