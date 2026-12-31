package core

import (
	"fmt"
	"os"
	"runtime"
	"strings"

	"github.com/google/uuid"
)

// CleanPastedPath trims whitespace/newlines and strips matching surrounding quotes
// (such as Windows Explorer "复制文件地址" producing `"C:\Program Files\App\app.exe"`).
func CleanPastedPath(raw string) string {
	s := strings.TrimSpace(raw)
	for len(s) >= 2 {
		if (s[0] == '"' && s[len(s)-1] == '"') || (s[0] == '\'' && s[len(s)-1] == '\'') {
			s = strings.TrimSpace(s[1 : len(s)-1])
			continue
		}
		break
	}
	return s
}

func isWindowsDrivePath(p string) bool {
	return len(p) >= 2 &&
		((p[0] >= 'a' && p[0] <= 'z') || (p[0] >= 'A' && p[0] <= 'Z')) &&
		p[1] == ':'
}

func pathSepFor(p string) string {
	if strings.Contains(p, `\`) || isWindowsDrivePath(p) {
		return `\`
	}
	if strings.Contains(p, `/`) {
		return `/`
	}
	if runtime.GOOS == "windows" {
		return `\`
	}
	return `/`
}

func splitPathBase(p string) (dir, base string) {
	sep := pathSepFor(p)
	norm := strings.TrimRight(p, `\/`)
	idx := strings.LastIndexAny(norm, `\/`)
	if idx < 0 {
		return "", norm
	}
	dir = norm[:idx]
	if isWindowsDrivePath(dir) && len(dir) == 2 {
		dir += sep
	}
	base = norm[idx+1:]
	return dir, base
}

func displayNameFromBase(base string) string {
	name := strings.TrimSpace(base)
	lower := strings.ToLower(name)
	if strings.HasSuffix(lower, ".exe") || strings.HasSuffix(lower, ".app") {
		return name[:len(name)-4]
	}
	return name
}

func nearestStaticSegment(p string) string {
	parts := strings.FieldsFunc(p, func(r rune) bool { return r == '\\' || r == '/' })
	for i := len(parts) - 1; i >= 0; i-- {
		seg := strings.TrimSpace(parts[i])
		if seg == "" || strings.ContainsAny(seg, "*?") {
			continue
		}
		return displayNameFromBase(seg)
	}
	return p
}

// ResolveShortcutFunc resolves a Windows .lnk shortcut path to its target executable path.
// Wired up by app_scanner_windows.go on Windows builds; tests may override it directly.
var ResolveShortcutFunc func(string) (string, error)

// BuildAppRuleFromPath turns a picked or pasted file, folder, .lnk shortcut, .app bundle, or wildcard path
// into an AppRule using sensible defaults and native path separators.
func BuildAppRuleFromPath(rawPath string, preferredMode AppMatchMode, target string) (AppRule, error) {
	cleaned := CleanPastedPath(rawPath)
	if cleaned == "" {
		return AppRule{}, fmt.Errorf("路径不能为空")
	}
	if strings.HasSuffix(strings.ToLower(cleaned), ".lnk") && ResolveShortcutFunc != nil {
		resolved, err := ResolveShortcutFunc(cleaned)
		if err != nil {
			return AppRule{}, fmt.Errorf("解析快捷方式失败：%w", err)
		}
		resolved = CleanPastedPath(resolved)
		if resolved == "" {
			return AppRule{}, fmt.Errorf("快捷方式目标为空：%s", cleaned)
		}
		cleaned = resolved
	}
	if strings.TrimSpace(target) == "" {
		target = "DIRECT"
	}
	sep := pathSepFor(cleaned)

	// Case 1: Explicit wildcard pattern
	if strings.ContainsAny(cleaned, "*?") {
		return AppRule{
			ID:            uuid.NewString(),
			DisplayName:   nearestStaticSegment(cleaned),
			MatchMode:     MatchProcessPathWildcard,
			Content:       cleaned,
			Target:        target,
			Enabled:       true,
			Note:          "",
			SubConditions: []AppSubCondition{},
		}, nil
	}

	// Case 2: macOS .app bundle
	trimmed := strings.TrimRight(cleaned, `\/`)
	if strings.HasSuffix(strings.ToLower(trimmed), ".app") {
		_, base := splitPathBase(trimmed)
		bundle := trimmed
		return AppRule{
			ID:            uuid.NewString(),
			DisplayName:   displayNameFromBase(base),
			AppBundlePath: &bundle,
			MatchMode:     MatchProcessPathWildcard,
			Content:       trimmed + "/*",
			Target:        target,
			Enabled:       true,
			Note:          "",
			SubConditions: []AppSubCondition{},
		}, nil
	}

	// Case 3: Existing directory on disk or path with trailing slash
	isDir := strings.HasSuffix(cleaned, `\`) || strings.HasSuffix(cleaned, `/`)
	if !isDir {
		if info, err := os.Stat(cleaned); err == nil && info.IsDir() {
			isDir = true
		}
	}
	if isDir {
		dirPath := trimmed
		if IsProtectedWindowsDir(dirPath) {
			return AppRule{}, fmt.Errorf("出于安全保护，不支持对系统或公共根目录创建整目录通配规则（请改选具体程序或子目录）")
		}
		_, base := splitPathBase(dirPath)
		display := displayNameFromBase(base)
		if display == "" {
			display = dirPath
		}
		bundle := dirPath
		return AppRule{
			ID:            uuid.NewString(),
			DisplayName:   display,
			AppBundlePath: &bundle,
			MatchMode:     MatchProcessPathWildcard,
			Content:       dirPath + sep + "*",
			Target:        target,
			Enabled:       true,
			Note:          "",
			SubConditions: []AppSubCondition{},
		}, nil
	}

	// Case 4: File path (e.g. .exe or binary)
	parentDir, base := splitPathBase(cleaned)
	display := displayNameFromBase(base)
	if display == "" {
		display = cleaned
	}

	switch preferredMode {
	case MatchProcessName:
		return AppRule{
			ID:            uuid.NewString(),
			DisplayName:   display,
			MatchMode:     MatchProcessName,
			Content:       base,
			Target:        target,
			Enabled:       true,
			Note:          "",
			SubConditions: []AppSubCondition{},
		}, nil
	case MatchProcessPathWildcard:
		if parentDir == "" {
			return AppRule{
				ID:            uuid.NewString(),
				DisplayName:   display,
				MatchMode:     MatchProcessName,
				Content:       base,
				Target:        target,
				Enabled:       true,
				Note:          "",
				SubConditions: []AppSubCondition{},
			}, nil
		}
		rootDir, isShared := InferWindowsAppRoot(cleaned)
		if isShared || rootDir == "" {
			return AppRule{
				ID:            uuid.NewString(),
				DisplayName:   display,
				MatchMode:     MatchProcessPath,
				Content:       cleaned,
				Target:        target,
				Enabled:       true,
				Note:          "",
				SubConditions: []AppSubCondition{},
			}, nil
		}
		bundle := rootDir
		return AppRule{
			ID:            uuid.NewString(),
			DisplayName:   display,
			AppBundlePath: &bundle,
			MatchMode:     MatchProcessPathWildcard,
			Content:       strings.TrimRight(rootDir, `\/`) + sep + "*",
			Target:        target,
			Enabled:       true,
			Note:          "",
			SubConditions: []AppSubCondition{},
		}, nil
	default:
		return AppRule{
			ID:            uuid.NewString(),
			DisplayName:   display,
			MatchMode:     MatchProcessPath,
			Content:       cleaned,
			Target:        target,
			Enabled:       true,
			Note:          "",
			SubConditions: []AppSubCondition{},
		}, nil
	}
}
