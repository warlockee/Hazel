package core

import (
	"net"
	"net/netip"
	"strings"
)

// LocalCandidates 列出本机所有可能被对端连到的地址：局域网网卡，也包括 VPN / 组网软件的网卡
// （设备只要能经其中任何一个地址到达本机，就应该能连上）。只跳过回环和容器、虚拟机的内部网桥。
func LocalCandidates(port int) []netip.AddrPort {
	var out []netip.AddrPort
	ifs, _ := net.Interfaces()
	for _, i := range ifs {
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagLoopback != 0 {
			continue
		}
		skip := false
		for _, p := range []string{"docker", "br-", "veth", "virbr", "vmnet", "vbox"} {
			if strings.HasPrefix(i.Name, p) {
				skip = true
			}
		}
		if skip {
			continue
		}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			n, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			ip, ok := netip.AddrFromSlice(n.IP)
			if !ok {
				continue
			}
			ip = ip.Unmap()
			if ip.IsLinkLocalUnicast() || ip.IsLoopback() {
				continue
			}
			if ip.Is4() || ip.IsGlobalUnicast() && !ip.IsPrivate() {
				out = append(out, netip.AddrPortFrom(ip, uint16(port)))
			}
		}
	}
	return out
}
