package core

import (
	"path/filepath"
	"strings"
)

// cleanExeFromIconPath extracts a clean .exe path from Windows Registry DisplayIcon values
// like `"C:\Program Files\Foo\foo.exe",0` or `C:\App\app.exe,-101`.
func cleanExeFromIconPath(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" {
		return ""
	}
	if strings.HasPrefix(s, `"`) {
		if end := strings.Index(s[1:], `"`); end >= 0 {
			s = s[1 : 1+end]
		}
	} else if idx := strings.Index(s, ","); idx >= 0 {
		s = s[:idx]
	}
	s = strings.TrimSpace(s)
	if !strings.HasSuffix(strings.ToLower(s), ".exe") {
		return ""
	}
	return s
}

// extractAppRootFromExePath returns the directory containing the executable on Windows
// (used for optional directory wildcard matching) or outermost .app bundle on macOS.
func ExtractAppBundleRoot(execPath string) string {
	trimmed := strings.TrimSpace(execPath)
	if trimmed == "" {
		return ""
	}
	// Handle macOS .app paths for compatibility with shared tests/rules.
	norm := strings.ReplaceAll(trimmed, "\\", "/")
	parts := strings.Split(norm, "/")
	var built []string
	for _, part := range parts {
		built = append(built, part)
		if strings.HasSuffix(strings.ToLower(part), ".app") {
			return strings.Join(built, "/")
		}
	}
	// On Windows paths like C:\Program Files\Foo\foo.exe, return parent directory only if not a system dir.
	if strings.Contains(trimmed, "\\") {
		dir := filepath.Dir(trimmed)
		lower := strings.ToLower(dir)
		if strings.HasSuffix(lower, `\windows\system32`) || strings.HasSuffix(lower, `\windows`) {
			return ""
		}
		return dir
	}
	return ""
}
