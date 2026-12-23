// Package core 是 Hazel 远程访问的网络核心：身份、QUIC 通道、本机代理。
package core

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base32"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// ALPN 是通道协议名；协议不兼容时改这个数字，两端直接握手失败。
const ALPN = "hazel/1"

// Identity 是一台服务器或一台设备的长期身份：一把 ed25519 私钥。
// 证书只是把公钥带进 TLS 的容器，每次启动重新生成，不参与信任判断。
type Identity struct {
	key    ed25519.PrivateKey
	cert   tls.Certificate
	proofs sync.Map // 服务器指纹 → 配对证明
}

// LoadOrCreate 读取 dir/identity.key；没有就生成（权限 600）。
func LoadOrCreate(dir string) (*Identity, error) {
	p := filepath.Join(dir, "identity.key")
	seed, err := os.ReadFile(p)
	if errors.Is(err, os.ErrNotExist) || err == nil && len(seed) == 0 { // 空文件：写到一半断了电、被杀了
		if err = os.MkdirAll(dir, 0o700); err != nil {
			return nil, err
		}
		seed = make([]byte, ed25519.SeedSize)
		if _, err = rand.Read(seed); err != nil {
			return nil, err
		}
		if err = os.WriteFile(p+".tmp", seed, 0o600); err != nil {
			return nil, err
		}
		if err = os.Rename(p+".tmp", p); err != nil {
			return nil, err
		}
	} else if err != nil {
		return nil, err
	}
	if len(seed) != ed25519.SeedSize {
		return nil, fmt.Errorf("%s 不是有效的身份密钥", p)
	}
	return newIdentity(ed25519.NewKeyFromSeed(seed))
}

func newIdentity(key ed25519.PrivateKey) (*Identity, error) {
	tpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "hazel"},
		NotBefore:    time.Now().Add(-24 * time.Hour),
		NotAfter:     time.Now().Add(10 * 365 * 24 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, key.Public(), key)
	if err != nil {
		return nil, err
	}
	return &Identity{key: key, cert: tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}}, nil
}

// Fingerprint 是公钥的指纹：SHA-256(SubjectPublicKeyInfo) 的 base32 小写。
func (id *Identity) Fingerprint() string {
	spki, _ := x509.MarshalPKIXPublicKey(id.key.Public())
	return fpOf(spki)
}

func fpOf(spki []byte) string {
	h := sha256.Sum256(spki)
	return strings.ToLower(base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(h[:]))
}

// peerFP 从握手里取出对端证书的公钥指纹。
func peerFP(raw [][]byte) (string, error) {
	if len(raw) == 0 {
		return "", errors.New("对端没有出示身份")
	}
	c, err := x509.ParseCertificate(raw[0])
	if err != nil {
		return "", err
	}
	if _, ok := c.PublicKey.(ed25519.PublicKey); !ok {
		return "", errors.New("对端身份不是 ed25519")
	}
	return fpOf(c.RawSubjectPublicKeyInfo), nil
}

func sameFP(a, b string) bool {
	return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1
}

// ErrWrongServer 表示连上的不是配对时记下的那台服务器。
var ErrWrongServer = errors.New("服务器身份不符")

// 配对证明随握手带给服务器（放在 SNI 里：<证明>.pair.hazel）。证明和设备密钥绑定，别人看到也用不了。
const pairSNI = ".pair.hazel"

// SetProof 记下对某台服务器的配对证明，之后连它的握手都会带上。
func (id *Identity) SetProof(serverFP, proof string) { id.proofs.Store(serverFP, proof) }

// ClientTLS：只认指纹为 serverFP 的服务器，并出示本设备身份。
// InsecureSkipVerify 只是关掉“按域名找公共 CA”的校验；真正的校验在 VerifyConnection。
func (id *Identity) ClientTLS(serverFP string) *tls.Config {
	c := &tls.Config{
		Certificates:       []tls.Certificate{id.cert},
		NextProtos:         []string{ALPN},
		MinVersion:         tls.VersionTLS13,
		InsecureSkipVerify: true,
		VerifyConnection: func(cs tls.ConnectionState) error {
			fp, err := PeerFingerprint(cs)
			if err != nil {
				return err
			}
			if !sameFP(fp, serverFP) {
				return ErrWrongServer
			}
			return nil
		},
	}
	if p, ok := id.proofs.Load(serverFP); ok && len(p.(string)) == 40 {
		c.ServerName = p.(string) + pairSNI
	}
	return c
}

// ServerTLS：要求对端出示设备身份，allow 决定这台设备能不能进。
// pair 可空：没授权的设备来时调用（握手里带着的配对证明交给它，没带就是空的），通过就放行（不必经过牵线服务也能配对）。
func (id *Identity) ServerTLS(allow func(deviceFP string) bool, pair ...func(deviceFP, proof string) (bool, string)) *tls.Config {
	return &tls.Config{
		Certificates: []tls.Certificate{id.cert},
		NextProtos:   []string{ALPN},
		MinVersion:   tls.VersionTLS13,
		ClientAuth:   tls.RequireAnyClientCert,
		VerifyConnection: func(cs tls.ConnectionState) error { // 恢复的会话也会走到这里
			fp, err := PeerFingerprint(cs)
			if err != nil {
				return err
			}
			if allow(fp) {
				return nil
			}
			if len(pair) > 0 && pair[0] != nil {
				proof, _ := strings.CutSuffix(cs.ServerName, pairSNI)
				if ok, _ := pair[0](fp, proof); ok {
					return nil
				}
			}
			return errors.New("设备未授权")
		},
	}
}
