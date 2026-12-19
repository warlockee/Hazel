package main

import (
	"os/exec"
	"strconv"
	"strings"
	"syscall"
)

const createNoWindow = 0x08000000

func hide(c *exec.Cmd) {
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: createNoWindow}
}

// 跑一段 PowerShell（弹系统对话框用）。只是不要黑色的控制台窗口：不能用 hide()——
// 它带的「启动时隐藏窗口」会把这个进程显示的第一个窗口（也就是我们要弹的对话框）一起藏起来。
func ps(script string) string {
	c := exec.Command("powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", "[Console]::OutputEncoding=[Text.Encoding]::UTF8;"+script)
	c.SysProcAttr = &syscall.SysProcAttr{CreationFlags: createNoWindow}
	out, _ := c.Output()
	return strings.TrimSpace(string(out))
}

func q(s string) string { return "'" + strings.ReplaceAll(s, "'", "''") + "'" } // 单引号串里可以直接有换行

func pickFolder(prompt string) string {
	return ps("Add-Type -AssemblyName System.Windows.Forms; $d = New-Object System.Windows.Forms.FolderBrowserDialog; $d.Description = " + q(prompt) + "; $d.ShowNewFolderButton = $false; if ($d.ShowDialog() -eq 'OK') { $d.SelectedPath }")
}

func alert(msg string) {
	ps("Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.MessageBox]::Show(" + q(msg) + ", 'Hazel Server')")
}

func openURL(u string) {
	c := exec.Command("rundll32", "url.dll,FileProtocolHandler", u)
	hide(c)
	c.Start()
}

// 一个竖排按钮的小窗口；返回点了第几个（-1 = 关掉了）
func choose(prompt string, items []string) int {
	qs := make([]string, len(items))
	for i, it := range items {
		qs[i] = q(it)
	}
	out := ps("Add-Type -AssemblyName System.Windows.Forms; Add-Type -AssemblyName System.Drawing; [System.Windows.Forms.Application]::EnableVisualStyles();" +
		"$items = @(" + strings.Join(qs, ",") + ");" +
		"$f = New-Object System.Windows.Forms.Form; $f.Text = 'Hazel Server'; $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.TopMost = $true;" +
		"$f.Font = New-Object System.Drawing.Font('Segoe UI', 10); $f.ClientSize = New-Object System.Drawing.Size(440, (92 + 46 * $items.Count));" +
		"$l = New-Object System.Windows.Forms.Label; $l.Text = " + q(prompt) + "; $l.SetBounds(18, 14, 404, 62); $f.Controls.Add($l);" +
		"$script:r = -1; $i = 0;" +
		"foreach ($t in $items) { $b = New-Object System.Windows.Forms.Button; $b.Text = $t; $b.SetBounds(18, (80 + 46 * $i), 404, 38); $b.Tag = $i; $b.Add_Click({ $script:r = $this.Tag; $f.Close() }); $f.Controls.Add($b); $i++ };" +
		"$f.Add_Shown({ $f.Activate() }); [void]$f.ShowDialog(); $script:r")
	n, err := strconv.Atoi(strings.TrimSpace(out))
	if err != nil {
		return -1
	}
	return n
}

// 连同它拉起的服务器、ffmpeg 一起结束
func killTree(pid int) {
	c := exec.Command("taskkill", "/PID", strconv.Itoa(pid), "/T", "/F")
	hide(c)
	c.Run()
}

func stopChild(c *exec.Cmd) { killTree(c.Process.Pid) }

func uiZh() bool { return strings.HasPrefix(strings.ToLower(ps("(Get-UICulture).Name")), "zh") }

// Windows 的开机启动由安装程序登记（注册表 Run），卸载时一起去掉
func autostart(on bool) {}
