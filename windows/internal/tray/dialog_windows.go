//go:build windows

package tray

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os/exec"
	"strings"
	"syscall"
)

func runHiddenPowerShellSTA(script string) (string, error) {
	full := "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; " + script
	cmd := exec.Command("powershell", "-NoProfile", "-STA", "-Command", full)
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: 0x08000000,
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = err.Error()
		}
		return "", fmt.Errorf("打开文件选择框失败：%s", msg)
	}
	return strings.TrimSpace(stdout.String()), nil
}

// PickFiles opens a native Windows OpenFileDialog allowing multi-selection of executables or files.
func PickFiles() ([]string, bool, error) {
	script := `
Add-Type -AssemblyName System.Windows.Forms
$dlg = New-Object System.Windows.Forms.OpenFileDialog
$dlg.Title = '选择应用程序或可执行文件'
$dlg.Filter = '应用程序与快捷方式 (*.exe;*.lnk)|*.exe;*.lnk|所有文件 (*.*)|*.*'
$dlg.Multiselect = $true
$dlg.CheckFileExists = $true
$dlg.TopMost = $true
$form = New-Object System.Windows.Forms.Form
$form.TopMost = $true
$res = $dlg.ShowDialog($form)
$form.Dispose()
if ($res -eq [System.Windows.Forms.DialogResult]::OK) {
  $arr = @($dlg.FileNames)
  ConvertTo-Json -InputObject $arr -Compress
}
`
	out, err := runHiddenPowerShellSTA(script)
	if err != nil {
		return nil, false, err
	}
	if out == "" {
		return []string{}, true, nil
	}
	var paths []string
	if err := json.Unmarshal([]byte(out), &paths); err != nil {
		// Handle unexpected plain string output cleanly.
		return []string{out}, false, nil
	}
	return paths, len(paths) == 0, nil
}

// PickFolder opens a native Windows FolderBrowserDialog.
func PickFolder() (string, bool, error) {
	script := `
Add-Type -AssemblyName System.Windows.Forms
$dlg = New-Object System.Windows.Forms.FolderBrowserDialog
$dlg.Description = '选择应用所在目录（将生成该目录下所有进程通配规则）'
$dlg.ShowNewFolderButton = $false
$form = New-Object System.Windows.Forms.Form
$form.TopMost = $true
$res = $dlg.ShowDialog($form)
$form.Dispose()
if ($res -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath) {
  Write-Output $dlg.SelectedPath
}
`
	out, err := runHiddenPowerShellSTA(script)
	if err != nil {
		return "", false, err
	}
	if out == "" {
		return "", true, nil
	}
	return out, false, nil
}
