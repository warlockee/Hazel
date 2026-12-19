//go:build !windows

package main

import (
	"os/exec"
	"syscall"
	"time"
)

// 服务器放进自己的进程组：停的时候连同它拉起的 hazel-net、ffmpeg 一起停
func hide(c *exec.Cmd) { c.SysProcAttr = &syscall.SysProcAttr{Setpgid: true} }

func stopChild(c *exec.Cmd) {
	pid := c.Process.Pid
	syscall.Kill(-pid, syscall.SIGTERM)
	for i := 0; i < 20; i++ {
		if syscall.Kill(pid, 0) != nil {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	syscall.Kill(-pid, syscall.SIGKILL)
}

// 让正在跑的那个启动器自己收摊（它会停掉服务器再退出）
func killTree(pid int) { syscall.Kill(pid, syscall.SIGTERM) }
