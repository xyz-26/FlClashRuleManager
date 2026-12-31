//go:build !windows

package core

import (
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// ScanInstalledApps provides a lightweight non-Windows fallback for local dev/testing on macOS/Linux.
func ScanInstalledApps() []InstalledApp {
	dirs := []string{"/Applications", "/System/Applications"}
	if home, err := os.UserHomeDir(); err == nil {
		dirs = append(dirs, filepath.Join(home, "Applications"))
	}
	byPath := map[string]InstalledApp{}
	for _, dir := range dirs {
		entries, err := os.ReadDir(dir)
		if err != nil {
			continue
		}
		for _, e := range entries {
			if !strings.HasSuffix(strings.ToLower(e.Name()), ".app") {
				continue
			}
			full := filepath.Join(dir, e.Name())
			name := strings.TrimSuffix(e.Name(), filepath.Ext(e.Name()))
			byPath[full] = InstalledApp{
				ID:                  full,
				Name:                name,
				BundlePath:          full,
				ExecutableName:      strPtr(name),
				ExecutablePath:      strPtr(full),
				WildcardPath:        full + "/*",
				IsRunning:           false,
				Source:              "installed",
				IsSharedDirectory:   false,
				HasWindow:           false,
				RunningProcessCount: 0,
				ChildProcesses:      []AppChildProcess{},
			}
		}
	}
	out := make([]InstalledApp, 0, len(byPath))
	for _, a := range byPath {
		out = append(out, a)
	}
	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out
}

// ScanWindowsEnvironment returns installed apps and an empty running process list on non-Windows platforms.
func ScanWindowsEnvironment() ([]InstalledApp, []RunningProcessEntry) {
	return ScanInstalledApps(), []RunningProcessEntry{}
}
