//go:build !windows

package tray

import (
	"os/exec"
	"runtime"
)

type Callbacks struct {
	OnOpenUI   func()
	OnOpenData func()
	OnQuit     func()
}

func OpenURL(u string) error {
	switch runtime.GOOS {
	case "darwin":
		return exec.Command("open", u).Start()
	default:
		return exec.Command("xdg-open", u).Start()
	}
}

func OpenDirectory(dir string) error {
	switch runtime.GOOS {
	case "darwin":
		return exec.Command("open", dir).Start()
	default:
		return exec.Command("xdg-open", dir).Start()
	}
}

func Run(tooltip string, cb Callbacks) error {
	return nil
}

func Cleanup() {}
