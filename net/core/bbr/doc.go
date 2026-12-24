//go:build !app

// Package bbr 是 BBR 拥塞控制：照实测的带宽和往返发，不因为零星丢包就减速。跨洋的路天生丢百分之一二，
// 传输库自带的那套（丢一个包就砍三成）在 41 Mbps 的路上只跑得出 1 Mbps。
//
// 代码原样取自 hysteria（github.com/apernet/hysteria v2.14.1，core/internal/congestion，MIT 许可，见 LICENSE），
// 只改了包名。它要用 github.com/apernet/quic-go——quic-go 的分支，多了换拥塞控制的口子。
package bbr
