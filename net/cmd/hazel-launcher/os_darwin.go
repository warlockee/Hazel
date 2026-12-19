package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
)

const agent = "direct.hazel.server"

func osa(script string) string {
	// 先 activate：启动器是没有界面的后台程序，不这样对话框会躲在别的窗口后面
	out, _ := exec.Command("osascript", "-e", "activate", "-e", script).Output()
	return strings.TrimSpace(string(out))
}

func q(s string) string { return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(s) + `"` }

func pickFolder(prompt string) string {
	return strings.TrimSuffix(osa("POSIX path of (choose folder with prompt "+q(prompt)+")"), "/")
}

func alert(msg string) {
	osa("display dialog " + q(msg) + ` with title "Hazel Server" buttons {"OK"} default button 1`)
}

func openURL(u string) { exec.Command("open", u).Start() }

// 系统的「从列表里选一个」窗口；返回选了第几个（-1 = 取消）
func choose(prompt string, items []string) int {
	qs := make([]string, len(items))
	for i, it := range items {
		qs[i] = q(it)
	}
	got := osa("choose from list {" + strings.Join(qs, ", ") + "} with title \"Hazel Server\" with prompt " + q(prompt) + " default items {" + qs[0] + "}")
	for i, it := range items {
		if got == it {
			return i
		}
	}
	return -1
}

func uiZh() bool {
	out, _ := exec.Command("defaults", "read", "-g", "AppleLanguages").Output()
	for _, l := range strings.Split(string(out), "\n") {
		l = strings.Trim(l, " \",()")
		if l != "" {
			return strings.HasPrefix(strings.ToLower(l), "zh")
		}
	}
	return false
}

// 登录时启动：~/Library/LaunchAgents 里放一个指向自己的条目（--background）。
// 只登记、不让 launchd 现在就拉起一份：现在这一份已经在跑了。意外退出会被 launchd 重新拉起，正常停止（退出码 0）不会。
func autostart(on bool) {
	h, _ := os.UserHomeDir()
	plist := filepath.Join(h, "Library", "LaunchAgents", agent+".plist")
	if !on {
		os.Remove(plist)
		exec.Command("launchctl", "bootout", "gui/"+strconv.Itoa(os.Getuid())+"/"+agent).Run()
		return
	}
	exe, err := os.Executable()
	if err != nil {
		return
	}
	esc := strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;").Replace(exe)
	body := `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>` + agent + `</string>
<key>ProgramArguments</key><array><string>` + esc + `</string><string>--background</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
`
	if old, _ := os.ReadFile(plist); string(old) == body {
		return
	}
	os.MkdirAll(filepath.Dir(plist), 0o755)
	os.WriteFile(plist, []byte(body), 0o644)
}
