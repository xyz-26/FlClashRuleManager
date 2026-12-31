//go:build !windows

package core

import (
	"fmt"
	"os"
	"path/filepath"
)

func DefaultDataDir() string {
	cfg, err := os.UserConfigDir()
	if err == nil && cfg != "" {
		return filepath.Join(cfg, "FlClashRuleManager")
	}
	return filepath.Join(os.TempDir(), "FlClashRuleManager")
}

func DefaultFlClashDataDir() string {
	cfg, err := os.UserConfigDir()
	if err == nil && cfg != "" {
		return filepath.Join(cfg, "com.follow.clash")
	}
	return ""
}

func LocateFlClashExe(override string) (string, error) {
	if override != "" {
		if _, err := os.Stat(override); err == nil {
			return override, nil
		}
	}
	return "", fmt.Errorf("当前非 Windows 环境，不支持自动定位 FlClash.exe")
}

func CurrentFlClashPIDs() []int { return nil }

func IsFlClashCoreRunning() bool { return false }

func QuitFlClashStrictly() error { return nil }

func RelaunchFlClash(exePath string) error { return nil }
