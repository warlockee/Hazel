//go:build !windows

package core

import (
	"syscall"

	"golang.org/x/sys/unix"
)

// reuseControl 让同一个本地端口可以同时用于多条 TCP 连接（连牵线服务的那条，和朝对端打洞的那条）。
func reuseControl(_, _ string, c syscall.RawConn) error {
	var e error
	c.Control(func(fd uintptr) {
		e = unix.SetsockoptInt(int(fd), unix.SOL_SOCKET, unix.SO_REUSEADDR, 1)
		if e == nil {
			e = unix.SetsockoptInt(int(fd), unix.SOL_SOCKET, unix.SO_REUSEPORT, 1)
		}
	})
	return e
}
