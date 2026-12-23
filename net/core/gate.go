package core

import (
	"context"
	"net"
	"net/http"
)

// 按设备把关：Allow 只管一台设备能不能连进来，Host.Gate 管它的每个请求能到哪。
// 核心这边只负责说清「这个请求是哪台设备发的」，规则由上层定。

type deviceKey struct{}

// withDevice 给 http.Server.ConnContext 用：连接是哪台设备的，它上面的请求就都是它的。
func withDevice(ctx context.Context, c net.Conn) context.Context {
	if d, ok := c.(interface{ device() string }); ok {
		return context.WithValue(ctx, deviceKey{}, d.device())
	}
	return ctx
}

// handler 是通道里来的请求的去处：先过 Gate（有的话），再转给本机的 Hazel 服务。
func (h *Host) handler() http.Handler {
	up := upstreamProxy(h.Upstream)
	if h.Gate == nil {
		return up
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		dev, _ := r.Context().Value(deviceKey{}).(string)
		h.Gate(dev, w, r, up)
	})
}
