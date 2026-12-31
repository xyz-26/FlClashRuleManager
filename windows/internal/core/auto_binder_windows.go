//go:build windows

package core

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

const (
	createNoWindow        = 0x08000000
	detachedProcess       = 0x00000008
	createNewProcessGroup = 0x00000200
)

func DefaultDataDir() string {
	if appData := os.Getenv("APPDATA"); appData != "" {
		return filepath.Join(appData, "FlClashRuleManager")
	}
	cfg, err := os.UserConfigDir()
	if err == nil && cfg != "" {
		return filepath.Join(cfg, "FlClashRuleManager")
	}
	return filepath.Join(".", "FlClashRuleManagerData")
}

func DefaultFlClashDataDir() string {
	if appData := os.Getenv("APPDATA"); appData != "" {
		candidate := filepath.Join(appData, "com.follow", "clash")
		if _, err := os.Stat(candidate); err == nil {
			return candidate
		}
	}
	if localData := os.Getenv("LOCALAPPDATA"); localData != "" {
		candidate := filepath.Join(localData, "com.follow", "clash")
		if _, err := os.Stat(candidate); err == nil {
			return candidate
		}
	}
	if appData := os.Getenv("APPDATA"); appData != "" {
		return filepath.Join(appData, "com.follow", "clash")
	}
	return ""
}

func LocateFlClashExe(override string) (string, error) {
	if trimmed := strings.TrimSpace(override); trimmed != "" {
		if _, err := os.Stat(trimmed); err == nil {
			return trimmed, nil
		}
	}
	// 1. Running FlClash.exe process path (most accurate for portable installs).
	for _, p := range runningExePathsByName("FlClash.exe") {
		if p != "" {
			if _, err := os.Stat(p); err == nil {
				return p, nil
			}
		}
	}
	// 2. Common install locations.
	var candidates []string
	if local := os.Getenv("LOCALAPPDATA"); local != "" {
		candidates = append(candidates,
			filepath.Join(local, "Programs", "FlClash", "FlClash.exe"),
			filepath.Join(local, "FlClash", "FlClash.exe"),
		)
	}
	if pf := os.Getenv("ProgramFiles"); pf != "" {
		candidates = append(candidates, filepath.Join(pf, "FlClash", "FlClash.exe"))
	}
	if pf86 := os.Getenv("ProgramFiles(x86)"); pf86 != "" {
		candidates = append(candidates, filepath.Join(pf86, "FlClash", "FlClash.exe"))
	}
	for _, c := range candidates {
		if _, err := os.Stat(c); err == nil {
			return c, nil
		}
	}
	// 3. Registry uninstall entries.
	if found := findFlClashInRegistry(); found != "" {
		return found, nil
	}
	return "", fmt.Errorf("未找到 FlClash.exe（已检查运行进程、常用安装目录与注册表）")
}

func findFlClashInRegistry() string {
	roots := []struct {
		key  registry.Key
		path string
	}{
		{registry.LOCAL_MACHINE, `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall`},
		{registry.LOCAL_MACHINE, `SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall`},
		{registry.CURRENT_USER, `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall`},
	}
	for _, root := range roots {
		k, err := registry.OpenKey(root.key, root.path, registry.ENUMERATE_SUB_KEYS|registry.QUERY_VALUE)
		if err != nil {
			continue
		}
		names, err := k.ReadSubKeyNames(-1)
		k.Close()
		if err != nil {
			continue
		}
		for _, name := range names {
			sub, err := registry.OpenKey(root.key, root.path+`\`+name, registry.QUERY_VALUE)
			if err != nil {
				continue
			}
			display, _, _ := sub.GetStringValue("DisplayName")
			installLoc, _, _ := sub.GetStringValue("InstallLocation")
			displayIcon, _, _ := sub.GetStringValue("DisplayIcon")
			sub.Close()
			if !strings.Contains(strings.ToLower(display), "flclash") {
				continue
			}
			if installLoc != "" {
				exe := filepath.Join(strings.Trim(installLoc, `"`), "FlClash.exe")
				if _, err := os.Stat(exe); err == nil {
					return exe
				}
			}
			if clean := cleanExeFromIconPath(displayIcon); clean != "" {
				if strings.EqualFold(filepath.Base(clean), "FlClash.exe") {
					if _, err := os.Stat(clean); err == nil {
						return clean
					}
				}
			}
		}
	}
	return ""
}

func runningPIDsByName(target string) []int {
	snap, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return nil
	}
	defer windows.CloseHandle(snap)

	var entry windows.ProcessEntry32
	entry.Size = uint32(unsafe.Sizeof(entry))
	if err := windows.Process32First(snap, &entry); err != nil {
		return nil
	}
	var pids []int
	for {
		exeName := windows.UTF16ToString(entry.ExeFile[:])
		if strings.EqualFold(exeName, target) {
			pids = append(pids, int(entry.ProcessID))
		}
		if err := windows.Process32Next(snap, &entry); err != nil {
			break
		}
	}
	return pids
}

func runningExePathsByName(target string) []string {
	var paths []string
	for _, pid := range runningPIDsByName(target) {
		if p := queryProcessImagePath(uint32(pid)); p != "" {
			paths = append(paths, p)
		}
	}
	return paths
}

func queryProcessImagePath(pid uint32) string {
	h, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, pid)
	if err != nil {
		return ""
	}
	defer windows.CloseHandle(h)

	buf := make([]uint16, 1024)
	size := uint32(len(buf))
	if err := windows.QueryFullProcessImageName(h, 0, &buf[0], &size); err != nil {
		return ""
	}
	return windows.UTF16ToString(buf[:size])
}

func CurrentFlClashPIDs() []int {
	return runningPIDsByName("FlClash.exe")
}

func IsFlClashCoreRunning() bool {
	return len(runningPIDsByName("FlClashCore.exe")) > 0
}

func runHiddenCmd(name string, args ...string) error {
	cmd := exec.Command(name, args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: createNoWindow,
	}
	return cmd.Run()
}

func QuitFlClashStrictly() error {
	// Only FlClash.exe holds database.sqlite open; in TUN mode FlClashCore.exe is owned by
	// NT AUTHORITY\SYSTEM via FlClashHelperService.exe and never accesses database.sqlite.
	if len(CurrentFlClashPIDs()) > 0 {
		_ = runHiddenCmd("taskkill", "/IM", "FlClash.exe")
	}
	for i := 0; i < 6; i++ {
		if len(CurrentFlClashPIDs()) == 0 {
			break
		}
		time.Sleep(400 * time.Millisecond)
	}
	if len(CurrentFlClashPIDs()) > 0 {
		_ = runHiddenCmd("taskkill", "/F", "/IM", "FlClash.exe")
	}
	for i := 0; i < 10; i++ {
		if len(CurrentFlClashPIDs()) == 0 {
			break
		}
		time.Sleep(300 * time.Millisecond)
	}
	if len(CurrentFlClashPIDs()) > 0 {
		return fmt.Errorf("FlClash 进程尚未完全退出，为避免损坏数据库已中止操作，请手动退出 FlClash 后重试")
	}
	// Best-effort stop for non-elevated FlClashCore.exe; ignore access-denied errors for SYSTEM-owned core.
	if IsFlClashCoreRunning() {
		_ = runHiddenCmd("taskkill", "/F", "/IM", "FlClashCore.exe")
	}
	return nil
}

func RelaunchFlClash(exePath string) error {
	time.Sleep(600 * time.Millisecond)
	cmd := exec.Command(exePath)
	cmd.Dir = filepath.Dir(exePath)
	cmd.SysProcAttr = &syscall.SysProcAttr{
		CreationFlags: detachedProcess | createNewProcessGroup,
	}
	return cmd.Start()
}
