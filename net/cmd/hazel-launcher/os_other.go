//go:build !windows && !darwin

package main

import (
	"fmt"
	"os"
)

// Linux 用 install.sh + systemd，不走这个启动器；这里只是让它能编过、能在开发机上试。
func pickFolder(prompt string) string          { return "" }
func alert(msg string)                         { fmt.Fprintln(os.Stderr, msg) }
func openURL(u string)                         { fmt.Println(u) }
func choose(prompt string, items []string) int { return -1 }
func uiZh() bool                               { return false }
func autostart(on bool)                        {}
