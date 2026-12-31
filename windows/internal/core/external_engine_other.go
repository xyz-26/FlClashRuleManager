//go:build !windows

package core

import "os/exec"

func configureHiddenProc(cmd *exec.Cmd) {}
