// 单独一个模块：只有服务器这个程序带 WebRTC 库，App 用的网络内核（net/core、net/mobile）不带它
module hazel.direct/hazel-net

go 1.27.5

require (
	github.com/pion/ice/v4 v4.4.10
	github.com/pion/webrtc/v4 v4.2.30
	hazel.direct/net v0.0.0
)

require (
	github.com/andybalholm/brotli v1.0.6 // indirect
	github.com/apernet/quic-go v0.65.1-0.20261109005002-2895f039137a // indirect
	github.com/google/uuid v1.6.0 // indirect
	github.com/huin/goupnp v1.3.1 // indirect
	github.com/jackpal/gateway v1.2.2 // indirect
	github.com/klauspost/compress v1.17.4 // indirect
	github.com/pion/datachannel v1.6.4 // indirect
	github.com/pion/dtls/v3 v3.1.16 // indirect
	github.com/pion/interceptor v0.1.53 // indirect
	github.com/pion/logging v0.2.4 // indirect
	github.com/pion/mdns/v2 v2.2.2 // indirect
	github.com/pion/randutil v0.1.0 // indirect
	github.com/pion/rtcp v1.2.21 // indirect
	github.com/pion/rtp v1.10.6 // indirect
	github.com/pion/sctp v1.12.4 // indirect
	github.com/pion/sdp/v3 v3.0.20 // indirect
	github.com/pion/srtp/v3 v3.1.3 // indirect
	github.com/pion/stun/v4 v4.0.1 // indirect
	github.com/pion/transport/v5 v5.1.7 // indirect
	github.com/pion/turn/v5 v5.1.4 // indirect
	github.com/quic-go/quic-go v0.66.0 // indirect
	github.com/refraction-networking/utls v1.8.2 // indirect
	github.com/wlynxg/anet v0.0.5 // indirect
	golang.org/x/crypto v0.61.0 // indirect
	golang.org/x/net v0.65.0 // indirect
	golang.org/x/sync v0.25.0 // indirect
	golang.org/x/sys v0.51.0 // indirect
	golang.org/x/text v0.45.0 // indirect
	golang.org/x/time v0.14.0 // indirect
)

replace hazel.direct/net => ../..

replace github.com/pion/sctp => ../../third_party/sctp
