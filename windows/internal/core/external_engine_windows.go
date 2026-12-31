//go:build windows

package core

import (
	"os/exec"
	"syscall"
)

func configureHiddenProc(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: createNoWindow,
	}
}
