//go:build !windows

package tray

import (
	"fmt"
	"os/exec"
	"runtime"
	"strings"
)

func PickFiles() ([]string, bool, error) {
	if runtime.GOOS != "darwin" {
		return nil, false, fmt.Errorf("当前平台不支持原生文件选择框，请直接粘贴路径")
	}
	out, err := exec.Command("osascript", "-e", `POSIX path of (choose file with prompt "选择应用程序或可执行文件")`).Output()
	if err != nil {
		return []string{}, true, nil
	}
	p := strings.TrimSpace(string(out))
	if p == "" {
		return []string{}, true, nil
	}
	return []string{p}, false, nil
}

func PickFolder() (string, bool, error) {
	if runtime.GOOS != "darwin" {
		return "", false, fmt.Errorf("当前平台不支持原生目录选择框，请直接粘贴路径")
	}
	out, err := exec.Command("osascript", "-e", `POSIX path of (choose folder with prompt "选择应用所在目录")`).Output()
	if err != nil {
		return "", true, nil
	}
	p := strings.TrimSpace(string(out))
	if p == "" {
		return "", true, nil
	}
	return p, false, nil
}
