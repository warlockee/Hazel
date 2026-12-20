// hazel-launcher：Windows 和 macOS 上「点一下就跑起来」的 Hazel 服务器启动器。
//
// 它旁边（或 macOS 的 Contents/Resources 里）有一个 hazel-server 目录：node、ffmpeg、ffprobe、app/server.mjs。
// 启动器做的事：
//
//   - 第一次运行：弹系统的选文件夹窗口问「影片放在哪」，记到设置文件里；
//
//   - 启动服务器并看着它（退出了就重启），不带黑窗口；
//
//   - 服务器起来以后用默认浏览器打开设置页（http://<本机局域网地址>:<端口>/setup，上面有给手机扫的二维码）；
//
//   - 已经有一个在跑时再点一次图标：弹一个小菜单——打开设置页 / 换影片文件夹 / 停止服务器 / 停止并取消开机启动；
//
//   - macOS：把自己登记成登录时启动（LaunchAgent）。Windows 的开机启动由安装程序登记。
//
//   - 开机启动时影片文件夹还没出现（移动硬盘、网络盘挂得慢）：等它出现再启动。
//
//     hazel-launcher                 平时这样用（双击）
//     hazel-launcher --background    开机启动时用：不开浏览器；还没选过文件夹就什么也不做
//     hazel-launcher --media <目录>   不弹窗口，直接用这个文件夹（安装程序、测试用）
//     hazel-launcher --port <端口>    换端口（默认 17680），会记住
//     hazel-launcher --stop          停掉正在跑的
//     hazel-launcher --uninstall     停掉正在跑的并取消登录时启动（macOS）
//
// 设置和数据：Windows %LOCALAPPDATA%\HazelServer，macOS ~/Library/Application Support/HazelServer（config.json、data/、server.log）。
// 环境变量 HAZEL_SERVER_HOME 可以把它换到别处（测试用）。
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type config struct {
	MediaDir string `json:"mediaDir"`
	Port     int    `json:"port"`
}

func home() string {
	if d := os.Getenv("HAZEL_SERVER_HOME"); d != "" {
		return d
	}
	if runtime.GOOS == "windows" {
		if d := os.Getenv("LOCALAPPDATA"); d != "" {
			return filepath.Join(d, "HazelServer")
		}
	}
	h, _ := os.UserHomeDir()
	if runtime.GOOS == "darwin" {
		return filepath.Join(h, "Library", "Application Support", "HazelServer")
	}
	return filepath.Join(h, ".local", "share", "hazel-server-app")
}

// payload：装着 node、ffmpeg、app/ 的目录
func payload() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	exe, _ = filepath.EvalSymlinks(exe)
	d := filepath.Dir(exe)
	for _, p := range []string{filepath.Join(d, "hazel-server"), filepath.Join(d, "..", "Resources", "hazel-server"), d} {
		if _, err := os.Stat(filepath.Join(p, "app", "server.mjs")); err == nil {
			return p, nil
		}
	}
	return "", fmt.Errorf("找不到服务器文件（%s 旁边应该有 hazel-server 目录）", exe)
}

func zh() bool {
	for _, k := range []string{"LC_ALL", "LANG", "LANGUAGE"} {
		if strings.HasPrefix(strings.ToLower(os.Getenv(k)), "zh") {
			return true
		}
	}
	return uiZh()
}

func t(z, e string) string {
	if zh() {
		return z
	}
	return e
}

func lanIP() string {
	c, err := net.Dial("udp4", "192.0.2.1:9")
	if err != nil {
		return "127.0.0.1"
	}
	defer c.Close()
	return c.LocalAddr().(*net.UDPAddr).IP.String()
}

func healthy(port int) bool {
	cl := http.Client{Timeout: 2 * time.Second}
	r, err := cl.Get("http://127.0.0.1:" + strconv.Itoa(port) + "/health")
	if err != nil {
		return false
	}
	io.Copy(io.Discard, r.Body)
	r.Body.Close()
	return r.StatusCode == 200
}

// 正在跑的那个启动器的进程号（它启动时写在数据目录里）；0 = 没有
func runningPid(dir string) int {
	b, err := os.ReadFile(filepath.Join(dir, "launcher.pid"))
	if err != nil {
		return 0
	}
	n, _ := strconv.Atoi(strings.TrimSpace(string(b)))
	if n == os.Getpid() {
		return 0
	}
	return n
}

// 停掉正在跑的那个（连同它拉起的服务器），等端口空出来
func stopRunning(dir string, port int) {
	if pid := runningPid(dir); pid > 0 {
		killTree(pid)
	}
	os.Remove(filepath.Join(dir, "launcher.pid"))
	for i := 0; i < 50 && healthy(port); i++ {
		time.Sleep(200 * time.Millisecond)
	}
}

func main() {
	background := flag.Bool("background", false, "")
	media := flag.String("media", "", "")
	port := flag.Int("port", 0, "")
	uninstall := flag.Bool("uninstall", false, "")
	stop := flag.Bool("stop", false, "")
	noOpen := flag.Bool("no-open", false, "")
	flag.Parse()

	dir := home()
	os.MkdirAll(filepath.Join(dir, "data"), 0o755)
	cfgFile := filepath.Join(dir, "config.json")
	cfg := config{Port: 17680}
	if b, err := os.ReadFile(cfgFile); err == nil {
		json.Unmarshal(b, &cfg)
	}
	if cfg.Port == 0 {
		cfg.Port = 17680
	}
	if *uninstall || *stop {
		stopRunning(dir, cfg.Port)
		if *uninstall {
			autostart(false)
		}
		return
	}
	oldPort := cfg.Port
	changed := false
	if *port != 0 && *port != cfg.Port {
		cfg.Port, changed = *port, true
	}
	if *media != "" && *media != cfg.MediaDir {
		cfg.MediaDir, changed = *media, true
	}
	setupURL := func() string { return "http://" + lanIP() + ":" + strconv.Itoa(cfg.Port) + "/setup" }
	save := func() {
		b, _ := json.MarshalIndent(cfg, "", "  ")
		os.WriteFile(cfgFile, b, 0o644)
	}

	if healthy(oldPort) {
		switch {
		case changed: // 安装程序 / 命令行换了设置：停掉旧的，按新的起
			stopRunning(dir, oldPort)
		case *background || *noOpen:
			return
		case runningPid(dir) == 0: // 这个端口上是别的 Hazel 服务器（比如 Docker 版）：不归我们管
			openURL(setupURL())
			return
		default: // 已经在跑，又点了一次图标：小菜单
			switch choose(t("Hazel 服务器正在运行。\n影片文件夹：", "Hazel server is running.\nMedia folder: ")+cfg.MediaDir, []string{
				t("打开设置页（添加设备）", "Open the setup page (add a device)"),
				t("换影片文件夹…", "Change the media folder…"),
				t("停止服务器", "Stop the server"),
				t("停止，并且不再开机启动", "Stop, and don't start at login"),
			}) {
			case 0:
				openURL(setupURL())
				return
			case 1:
				d := pickFolder(t("选择放影片的文件夹", "Choose the folder that holds your videos"))
				if d == "" || d == cfg.MediaDir {
					return
				}
				cfg.MediaDir, changed = d, true
				stopRunning(dir, oldPort)
			case 2:
				stopRunning(dir, oldPort)
				return
			case 3:
				stopRunning(dir, oldPort)
				autostart(false)
				return
			default:
				return
			}
		}
	}
	if cfg.MediaDir == "" {
		if *background {
			return
		}
		d := pickFolder(t("选择放影片的文件夹（Hazel 服务器会把里面的视频变成你的片库）", "Choose the folder that holds your videos (Hazel server turns it into your library)"))
		if d == "" {
			return
		}
		cfg.MediaDir, changed = d, true
	}
	isDir := func(p string) bool { st, err := os.Stat(p); return err == nil && st.IsDir() }
	if !isDir(cfg.MediaDir) {
		if *background {
			// 开机时移动硬盘 / 网络盘可能还没挂上：等它出现
			for !isDir(cfg.MediaDir) {
				time.Sleep(5 * time.Second)
			}
		} else {
			alert(t("找不到影片文件夹：", "Media folder not found: ") + cfg.MediaDir + t("\n硬盘接上了吗？接着请重新选一次文件夹。", "\nIs the drive connected? Please choose the folder again."))
			d := pickFolder(t("选择放影片的文件夹", "Choose the folder that holds your videos"))
			if d == "" {
				return
			}
			cfg.MediaDir, changed = d, true
		}
	}
	if changed {
		save()
	}
	pl, err := payload()
	if err != nil {
		alert(err.Error())
		os.Exit(1)
	}
	if !*background {
		autostart(true)
	}
	os.WriteFile(filepath.Join(dir, "launcher.pid"), []byte(strconv.Itoa(os.Getpid())), 0o644)

	logf, _ := os.OpenFile(filepath.Join(dir, "server.log"), os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	var child *exec.Cmd
	go func() {
		<-sig
		if child != nil && child.Process != nil {
			stopChild(child)
		}
		os.Remove(filepath.Join(dir, "launcher.pid"))
		os.Exit(0)
	}()

	opened := *background || *noOpen
	node := filepath.Join(pl, "node")
	if runtime.GOOS == "windows" {
		node += ".exe"
	}
	delay := 2 * time.Second
	for {
		t0 := time.Now()
		child = exec.Command(node, filepath.Join(pl, "app", "server.mjs"))
		child.Dir = pl
		child.Env = append(os.Environ(),
			"MEDIA_DIR="+cfg.MediaDir, "DATA_DIR="+filepath.Join(dir, "data"), "PORT="+strconv.Itoa(cfg.Port),
			"HAZEL_HOST_PORT="+strconv.Itoa(cfg.Port), "NODE_ENV=production", "HAZEL_PARENT_PID="+strconv.Itoa(os.Getpid()),
			"PATH="+pl+string(os.PathListSeparator)+os.Getenv("PATH"))
		child.Stdout, child.Stderr = logf, logf
		hide(child)
		if err := child.Start(); err != nil {
			alert(t("服务器启动失败：", "Could not start the server: ") + err.Error())
			os.Exit(1)
		}
		if !opened {
			opened = true
			go func() {
				for i := 0; i < 60; i++ {
					if healthy(cfg.Port) {
						openURL(setupURL())
						return
					}
					time.Sleep(time.Second)
				}
				alert(t("服务器没能启动，日志在：", "The server did not start. Log: ") + filepath.Join(dir, "server.log"))
			}()
		}
		child.Wait()
		if time.Since(t0) > time.Minute {
			delay = 2 * time.Second
		}
		time.Sleep(delay)
		if delay < time.Minute {
			delay *= 2
		}
	}
}
