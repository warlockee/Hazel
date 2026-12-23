package main

import (
	"bytes"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"net/netip"
	"strings"
	"time"

	"hazel.direct/net/core"
)

// openShare 像 App 那样打开一条分享链接（# 后面那 26 位）：报上本机指纹，换回服务器的完整指纹和能试的地址。
// web 是牵线服务收网页请求的地址；它的证书不用管——真假看链接里的密钥签的名。
func openShare(web, link string, id *core.Identity) (string, []netip.AddrPort, error) {
	if len(link) != 26 {
		return "", nil, errors.New("分享链接不对")
	}
	short, sid, secret := link[:10], rand.Text(), link[14:]
	sign := func(parts ...string) string {
		m := hmac.New(sha256.New, []byte(secret))
		m.Write([]byte(strings.Join(parts, "\n")))
		return hex.EncodeToString(m.Sum(nil))
	}
	share, dev := "s:"+link[10:14], id.Fingerprint()
	mac := sign("hazel-who/1", short, share, sid, dev)
	b, _ := json.Marshal(map[string]any{"who": 1, "id": share, "sid": sid, "device": dev, "mac": mac})
	cl := &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{TLSClientConfig: &tls.Config{InsecureSkipVerify: true}}}
	resp, err := cl.Post(web+"?s="+short, "application/json", bytes.NewReader(b))
	if err != nil {
		return "", nil, err
	}
	defer resp.Body.Close()
	var a struct {
		FP    string
		Hints []string
		Mac   string
		Err   string
	}
	if err := json.NewDecoder(resp.Body).Decode(&a); err != nil {
		return "", nil, err
	}
	if a.Err != "" {
		return "", nil, errors.New(a.Err)
	}
	if !hmac.Equal([]byte(a.Mac), []byte(sign("hazel-who-answer/1", mac, a.FP, strings.Join(a.Hints, ",")))) || !strings.HasPrefix(a.FP, short) {
		return "", nil, errors.New("回话的签名不对")
	}
	var at []netip.AddrPort
	for _, h := range a.Hints {
		if ap, err := netip.ParseAddrPort(h); err == nil {
			at = append(at, ap)
		}
	}
	return a.FP, at, nil
}
