package core

import (
	"path/filepath"
	"regexp"
	"strings"
)

var (
	reDriveRoot    = regexp.MustCompile(`^[a-z]:\\?$`)
	reVersionLeaf  = regexp.MustCompile(`^\[?v?\d+\.\d+(?:\.\d+)*(?:-[0-9a-z.-]+)?\]?$`)
	reAppVersioned = regexp.MustCompile(`^app-\d+(?:\.\d+)*$`)
)

var wrapperLeafNames = map[string]bool{
	"application": true,
	"bin":         true,
	"current":     true,
	"resources":   true,
	"launcher":    true,
	"win64":       true,
	"win32":       true,
	"x64":         true,
	"x86":         true,
	"amd64":       true,
}

var protectedSharedSuffixes = []string{
	`\go\bin`,
	`\.cargo\bin`,
	`\.local\bin`,
	`\scoop\shims`,
	`\chocolatey\bin`,
	`\program files\nodejs`,
	`\program files (x86)\nodejs`,
	`\windowsapps`,
	`\microsoft\windowsapps`,
}

// normalizeWinDirForCheck normalizes a Windows path for case-insensitive directory comparisons.
func normalizeWinDirForCheck(dir string) string {
	s := strings.TrimSpace(CleanPastedPath(dir))
	if s == "" {
		return ""
	}
	s = strings.ReplaceAll(s, "/", `\`)
	// Collapse repeated backslashes (preserving leading \\ for UNC if any).
	for strings.Contains(s, `\\`) && !strings.HasPrefix(s, `\\`) {
		s = strings.ReplaceAll(s, `\\`, `\`)
	}
	s = strings.ToLower(s)
	if reDriveRoot.MatchString(s) {
		return s[:2] + `\`
	}
	return strings.TrimRight(s, `\`)
}

// IsProtectedWindowsDir returns true if dir is a system, drive-root, or shared multi-app folder
// where creating a `dir\*` wildcard rule would accidentally capture unrelated programs.
func IsProtectedWindowsDir(dir string) bool {
	norm := normalizeWinDirForCheck(dir)
	if norm == "" {
		return false
	}
	// Only enforce Windows directory protections on Windows drive paths.
	if !isWindowsDrivePath(norm) {
		return false
	}
	if reDriveRoot.MatchString(norm) {
		return true
	}

	// Strip drive prefix ("c:") for relative hierarchy checks.
	rel := norm[2:]

	// Windows OS directory and all descendants.
	if rel == `\windows` || strings.HasPrefix(rel, `\windows\`) {
		return true
	}

	// Well-known top-level shared directories.
	switch rel {
	case `\program files`,
		`\program files (x86)`,
		`\programdata`,
		`\program files\common files`,
		`\program files (x86)\common files`,
		`\program files\windowsapps`,
		`\program files\nodejs`,
		`\program files (x86)\nodejs`,
		`\users`,
		`\temp`,
		`\tmp`:
		return true
	}

	// Shared runtime/CLI shim folders regardless of drive or user home path.
	for _, suf := range protectedSharedSuffixes {
		if strings.HasSuffix(rel, suf) {
			return true
		}
	}

	// Per-user shared root folders: C:\Users\<user> and common subroots.
	parts := strings.Split(strings.TrimPrefix(rel, `\`), `\`)
	if len(parts) >= 2 && parts[0] == "users" {
		if len(parts) == 2 {
			// C:\Users\<user>
			return true
		}
		sub := strings.Join(parts[2:], `\`)
		switch sub {
		case "desktop",
			"downloads",
			"documents",
			"music",
			"pictures",
			"videos",
			"temp",
			"appdata",
			`appdata\local`,
			`appdata\local\programs`,
			`appdata\local\programs\common`,
			`appdata\local\temp`,
			`appdata\local\microsoft`,
			`appdata\local\microsoft\windowsapps`,
			`appdata\roaming`,
			`appdata\roaming\npm`,
			`appdata\locallow`:
			return true
		}
	}

	return false
}

func isStrippableAppLeaf(leaf string) bool {
	lower := strings.ToLower(strings.TrimSpace(leaf))
	if lower == "" {
		return false
	}
	if wrapperLeafNames[lower] {
		return true
	}
	if reAppVersioned.MatchString(lower) {
		return true
	}
	if reVersionLeaf.MatchString(lower) {
		return true
	}
	return false
}

// InferWindowsAppRoot normalizes an executable path up to its stable application root directory
// (stripping up to 2 version/wrapper leaf directories like `app-1.29.3`, `[3.9.10.27]`, `Application`, `bin`),
// without ever climbing into a protected system or shared directory.
// If the executable lives directly inside a protected/shared directory, isShared is returned as true.
func InferWindowsAppRoot(exePath string) (rootDir string, isShared bool) {
	cleaned := CleanPastedPath(exePath)
	if cleaned == "" {
		return "", true
	}
	dir, _ := splitPathBase(cleaned)
	if dir == "" {
		return "", true
	}
	// Preserve native Windows backslash separator on Windows drive paths.
	if isWindowsDrivePath(dir) {
		dir = strings.ReplaceAll(dir, "/", `\`)
	}
	if IsProtectedWindowsDir(dir) {
		return dir, true
	}

	cur := strings.TrimRight(dir, `\/`)
	for step := 0; step < 2; step++ {
		parent, leaf := splitPathBase(cur)
		if parent == "" || leaf == "" {
			break
		}
		if !isStrippableAppLeaf(leaf) {
			break
		}
		if IsProtectedWindowsDir(parent) {
			break
		}
		cur = strings.TrimRight(parent, `\/`)
	}

	if IsProtectedWindowsDir(cur) {
		return cur, true
	}
	return cur, false
}

// IsNoiseShortcutNameOrPath filters out uninstallers, help/readme links, cmd/notepad tools,
// and noisy helper wrappers discovered in Start Menu / Desktop shortcuts.
func IsNoiseShortcutNameOrPath(name, targetExe string) bool {
	lowerTarget := strings.ToLower(strings.TrimSpace(strings.ReplaceAll(targetExe, "/", `\`)))
	if lowerTarget == "" {
		return true
	}

	// Filter non-executable targets just in case.
	if !strings.HasSuffix(lowerTarget, ".exe") {
		return true
	}

	baseExe := strings.ToLower(filepath.Base(strings.ReplaceAll(lowerTarget, `\`, "/")))
	if strings.HasPrefix(baseExe, "unins") || strings.Contains(baseExe, "uninstall") {
		return true
	}
	if baseExe == "runcmdu.exe" {
		return true
	}

	// Built-in Windows utilities that clutter shortcut lists.
	if strings.Contains(lowerTarget, `\windows\`) {
		switch baseExe {
		case "cmd.exe", "notepad.exe", "control.exe", "msiexec.exe", "rundll32.exe", "explorer.exe":
			return true
		}
	}

	lowerName := strings.ToLower(strings.TrimSpace(name))
	if lowerName != "" {
		noiseSubstrings := []string{
			"uninstall",
			"unins",
			"卸载",
			"readme",
			"read me",
			"release notes",
			"changelog",
			"license",
			"documentation",
			"user manual",
			"reference manual",
			"help",
			"帮助",
			"手册",
			"说明",
			"官网",
			"website",
			"visit ",
			"faq",
		}
		for _, tok := range noiseSubstrings {
			if strings.Contains(lowerName, tok) {
				// Avoid dropping genuine apps containing "helper".
				if tok == "help" && strings.Contains(lowerName, "helper") {
					continue
				}
				return true
			}
		}
	}

	return false
}
