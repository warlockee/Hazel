package core

// 写死在服务端和 App 里的公共设施。牵线服务只帮两边交换地址，媒体数据不经过它；
// 它的身份按指纹核对，不靠公共证书。
const (
	DefaultBroker   = "broker.hazel.direct:443"
	DefaultBrokerFP = "jro5gamgmg23dkmuei57vhye5k2bzr656dhsmety32bo5vo2wxlq"
	DefaultStun     = "stun.cloudflare.com:3478,stun.l.google.com:19302"
	DefaultPort     = 17681
)
