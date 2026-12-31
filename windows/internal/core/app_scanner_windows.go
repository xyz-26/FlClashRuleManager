//go:build windows

package core

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

func init() {
	ResolveShortcutFunc = ResolveWindowsShortcut
}

var (
	user32DLL                = windows.NewLazySystemDLL("user32.dll")
	procEnumWindows          = user32DLL.NewProc("EnumWindows")
	procIsWindowVisible      = user32DLL.NewProc("IsWindowVisible")
	procGetWindowThreadPID   = user32DLL.NewProc("GetWindowThreadProcessId")
	procGetWindowTextLengthW = user32DLL.NewProc("GetWindowTextLengthW")

	versionDLL                  = windows.NewLazySystemDLL("version.dll")
	procGetFileVersionInfoSizeW = versionDLL.NewProc("GetFileVersionInfoSizeW")
	procGetFileVersionInfoW     = versionDLL.NewProc("GetFileVersionInfoW")
	procVerQueryValueW          = versionDLL.NewProc("VerQueryValueW")

	enumWinMu     sync.Mutex
	enumWinOnce   sync.Once
	enumWinCB     uintptr
	enumWinResult map[uint32]bool

	peDescMu    sync.RWMutex
	peDescCache = map[string]string{}
)

func visibleWindowPIDs() map[uint32]bool {
	enumWinMu.Lock()
	defer enumWinMu.Unlock()

	enumWinOnce.Do(func() {
		enumWinCB = syscall.NewCallback(func(hwnd uintptr, lparam uintptr) uintptr {
			vis, _, _ := procIsWindowVisible.Call(hwnd)
			if vis == 0 {
				return 1
			}
			tlen, _, _ := procGetWindowTextLengthW.Call(hwnd)
			if tlen == 0 {
				return 1
			}
			var pid uint32
			procGetWindowThreadPID.Call(hwnd, uintptr(unsafe.Pointer(&pid)))
			if pid > 4 {
				enumWinResult[pid] = true
			}
			return 1
		})
	})

	enumWinResult = map[uint32]bool{}
	procEnumWindows.Call(enumWinCB, 0)
	out := make(map[uint32]bool, len(enumWinResult))
	for k, v := range enumWinResult {
		out[k] = v
	}
	return out
}

func queryPEFileDescription(exePath string) string {
	lower := strings.ToLower(exePath)
	peDescMu.RLock()
	if cached, ok := peDescCache[lower]; ok {
		peDescMu.RUnlock()
		return cached
	}
	peDescMu.RUnlock()

	desc := readPEVersionString(exePath)
	peDescMu.Lock()
	peDescCache[lower] = desc
	peDescMu.Unlock()
	return desc
}

func readPEVersionString(exePath string) string {
	p, err := windows.UTF16PtrFromString(exePath)
	if err != nil {
		return ""
	}
	var handle uint32
	size, _, _ := procGetFileVersionInfoSizeW.Call(uintptr(unsafe.Pointer(p)), uintptr(unsafe.Pointer(&handle)))
	if size == 0 {
		return ""
	}
	buf := make([]byte, size)
	ok, _, _ := procGetFileVersionInfoW.Call(uintptr(unsafe.Pointer(p)), 0, size, uintptr(unsafe.Pointer(&buf[0])))
	if ok == 0 {
		return ""
	}

	var candidates []string
	// Query translation table first.
	if transPtr, transLen, ok := verQueryRaw(buf, `\VarFileInfo\Translation`); ok && transLen >= 4 {
		type langCP struct {
			lang     uint16
			codePage uint16
		}
		count := int(transLen) / 4
		items := unsafe.Slice((*langCP)(transPtr), count)
		for _, it := range items {
			candidates = append(candidates, fmt.Sprintf("%04x%04x", it.lang, it.codePage))
		}
		runtime.KeepAlive(buf)
	}
	candidates = append(candidates, "040904b0", "080404b0", "040904e4", "000004b0")

	for _, key := range []string{"FileDescription", "ProductName"} {
		for _, lc := range candidates {
			sub := fmt.Sprintf(`\StringFileInfo\%s\%s`, lc, key)
			if val := verQueryString(buf, sub); val != "" {
				return val
			}
		}
	}
	return ""
}

func verQueryRaw(buf []byte, subBlock string) (unsafe.Pointer, uint32, bool) {
	sp, err := windows.UTF16PtrFromString(subBlock)
	if err != nil {
		return nil, 0, false
	}
	var ptr unsafe.Pointer
	var length uint32
	ok, _, _ := procVerQueryValueW.Call(
		uintptr(unsafe.Pointer(&buf[0])),
		uintptr(unsafe.Pointer(sp)),
		uintptr(unsafe.Pointer(&ptr)),
		uintptr(unsafe.Pointer(&length)),
	)
	if ok == 0 || ptr == nil || length == 0 {
		return nil, 0, false
	}
	return ptr, length, true
}

func verQueryString(buf []byte, subBlock string) string {
	ptr, length, ok := verQueryRaw(buf, subBlock)
	if !ok {
		return ""
	}
	u16 := unsafe.Slice((*uint16)(ptr), int(length))
	out := strings.TrimSpace(windows.UTF16ToString(u16))
	runtime.KeepAlive(buf)
	return out
}

type windowsShortcut struct {
	Name   string `json:"name"`
	Target string `json:"target"`
}

func runHiddenPowerShellUTF8(script string, extraEnv ...string) (string, error) {
	full := "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; " + script
	cmd := exec.Command("powershell", "-NoProfile", "-Command", full)
	if len(extraEnv) > 0 {
		cmd.Env = append(os.Environ(), extraEnv...)
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: createNoWindow,
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return "", fmt.Errorf("%s", strings.TrimSpace(stderr.String()))
	}
	out := strings.TrimPrefix(stdout.String(), "\xef\xbb\xbf")
	return strings.TrimSpace(out), nil
}

// scanWindowsShortcuts resolves Desktop and Start Menu .lnk shortcuts in one batched PowerShell call.
func scanWindowsShortcuts() []windowsShortcut {
	script := `
$ErrorActionPreference = 'SilentlyContinue'
$dirs = @(
  [Environment]::GetFolderPath('Desktop'),
  [Environment]::GetFolderPath('CommonDesktopDirectory'),
  [Environment]::GetFolderPath('StartMenu'),
  [Environment]::GetFolderPath('CommonStartMenu')
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
$shell = New-Object -ComObject WScript.Shell
$results = @()
foreach ($d in $dirs) {
  Get-ChildItem -Path $d -Filter '*.lnk' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
    try {
      $sc = $shell.CreateShortcut($_.FullName)
      $t = $sc.TargetPath
      if ($t) {
        $results += [PSCustomObject]@{ name = $_.BaseName; target = $t }
      }
    } catch {}
  }
}
ConvertTo-Json -InputObject @($results) -Compress -Depth 2
`
	out, err := runHiddenPowerShellUTF8(script)
	if err != nil || out == "" {
		return nil
	}
	var items []windowsShortcut
	if err := json.Unmarshal([]byte(out), &items); err != nil {
		var single windowsShortcut
		if err2 := json.Unmarshal([]byte(out), &single); err2 == nil && single.Target != "" {
			return []windowsShortcut{single}
		}
		return nil
	}
	return items
}

// ResolveWindowsShortcut resolves a single .lnk file path to its target executable path.
func ResolveWindowsShortcut(lnkPath string) (string, error) {
	script := `
$ErrorActionPreference = 'Stop'
$shell = New-Object -ComObject WScript.Shell
$sc = $shell.CreateShortcut($env:FRM_LNK_PATH)
if ($sc.TargetPath) { Write-Output $sc.TargetPath }
`
	out, err := runHiddenPowerShellUTF8(script, "FRM_LNK_PATH="+lnkPath)
	if err != nil {
		return "", err
	}
	if out == "" {
		return "", fmt.Errorf("快捷方式未指向有效文件")
	}
	return out, nil
}

func ScanInstalledApps() []InstalledApp {
	apps, _ := ScanWindowsEnvironment()
	return apps
}

type procSnap struct {
	pid         uint32
	ppid        uint32
	exeFile     string
	fullPath    string
	hasWindow   bool
	desc        string
	displayName string
	appRoot     string
	isShared    bool
}

type appBucket struct {
	id          string
	name        string
	nameRank    int // 3 = shortcut, 2 = registry, 1 = PE/process
	rootDir     string
	primaryExe  string
	primaryRank int
	wildcard    string
	isShared    bool
	source      string
	hasWindow   bool
	childByExe  map[string]*AppChildProcess
}

func appGroupKey(exePath string) (key string, rootDir string, isShared bool) {
	rootDir, isShared = InferWindowsAppRoot(exePath)
	if isShared || rootDir == "" {
		return "file:" + strings.ToLower(exePath), filepath.Dir(exePath), true
	}
	return "root:" + strings.ToLower(rootDir), rootDir, false
}

func isParentShellNoise(exeFile string) bool {
	switch strings.ToLower(exeFile) {
	case "explorer.exe", "services.exe", "svchost.exe", "wininit.exe", "winlogon.exe",
		"sihost.exe", "userinit.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "conhost.exe":
		return true
	}
	return false
}

func isWindowsSystemBackgroundPath(lowerPath string) bool {
	if isNoisyWindowsSystemExe(lowerPath) {
		return true
	}
	norm := strings.ReplaceAll(lowerPath, "/", `\`)
	for _, seg := range []string{`\windows\system32\`, `\windows\syswow64\`, `\windows\winsxs\`, `\windows\immersivecontrolpanel\`, `\windows\systemapps\`} {
		if strings.Contains(norm, seg) {
			return true
		}
	}
	return false
}

func ScanWindowsEnvironment() ([]InstalledApp, []RunningProcessEntry) {
	winPIDs := visibleWindowPIDs()

	// 1. Snapshot running processes with parent PIDs, window visibility, and PE descriptions.
	var procs []procSnap
	pidToExeName := map[uint32]string{}
	pidToLowerPath := map[uint32]string{}
	pidToSnap := map[uint32]procSnap{}

	if snap, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0); err == nil {
		defer windows.CloseHandle(snap)
		var entry windows.ProcessEntry32
		entry.Size = uint32(unsafe.Sizeof(entry))
		if err := windows.Process32First(snap, &entry); err == nil {
			for {
				pid := entry.ProcessID
				ppid := entry.ParentProcessID
				exeFile := windows.UTF16ToString(entry.ExeFile[:])
				if pid > 4 && exeFile != "" {
					pidToExeName[pid] = exeFile
					fullPath := queryProcessImagePath(pid)
					if fullPath != "" {
						base := filepath.Base(fullPath)
						desc := queryPEFileDescription(fullPath)
						disp := desc
						if disp == "" {
							disp = strings.TrimSuffix(base, filepath.Ext(base))
						}
						rootDir, isShared := InferWindowsAppRoot(fullPath)
						ps := procSnap{
							pid:         pid,
							ppid:        ppid,
							exeFile:     base,
							fullPath:    fullPath,
							hasWindow:   winPIDs[pid],
							desc:        desc,
							displayName: disp,
							appRoot:     rootDir,
							isShared:    isShared,
						}
						procs = append(procs, ps)
						pidToLowerPath[pid] = strings.ToLower(fullPath)
						pidToSnap[pid] = ps
					}
				}
				if err := windows.Process32Next(snap, &entry); err != nil {
					break
				}
			}
		}
	}

	buckets := map[string]*appBucket{}

	ensureBucket := func(exePath, displayName string, nameRank, primaryRank int, source string) *appBucket {
		key, rootDir, isShared := appGroupKey(exePath)
		b, ok := buckets[key]
		if !ok {
			wildcard := strings.TrimRight(rootDir, `\/`) + `\*`
			if isShared {
				wildcard = exePath
			}
			b = &appBucket{
				id:          key,
				name:        displayName,
				nameRank:    nameRank,
				rootDir:     rootDir,
				primaryExe:  exePath,
				primaryRank: primaryRank,
				wildcard:    wildcard,
				isShared:    isShared,
				source:      source,
				childByExe:  map[string]*AppChildProcess{},
			}
			buckets[key] = b
			return b
		}
		if nameRank > b.nameRank && strings.TrimSpace(displayName) != "" {
			b.name = displayName
			b.nameRank = nameRank
		}
		if primaryRank > b.primaryRank {
			b.primaryExe = exePath
			b.primaryRank = primaryRank
		} else if primaryRank == b.primaryRank && nameRank >= b.nameRank {
			// Prefer exe whose stem closely matches the friendly app name (e.g. Gemini.exe over GeminiCrashpadHandler.exe).
			stemNew := strings.ToLower(strings.TrimSuffix(filepath.Base(exePath), filepath.Ext(exePath)))
			stemCur := strings.ToLower(strings.TrimSuffix(filepath.Base(b.primaryExe), filepath.Ext(b.primaryExe)))
			lowerApp := strings.ToLower(b.name)
			if stemNew == lowerApp && stemCur != lowerApp {
				b.primaryExe = exePath
			}
		}
		if source == "shortcut" && b.source != "shortcut" {
			b.source = "shortcut"
		}
		return b
	}

	// 2. Desktop & Start Menu shortcuts (highest user-facing signal).
	for _, sc := range scanWindowsShortcuts() {
		target := CleanPastedPath(sc.Target)
		if IsNoiseShortcutNameOrPath(sc.Name, target) {
			continue
		}
		if _, err := os.Stat(target); err != nil {
			continue
		}
		name := strings.TrimSpace(sc.Name)
		if name == "" {
			base := filepath.Base(target)
			name = strings.TrimSuffix(base, filepath.Ext(base))
		}
		ensureBucket(target, name, 3, 3, "shortcut")
	}

	// 3. Installed apps from Registry Uninstall entries.
	regRoots := []struct {
		key  registry.Key
		path string
	}{
		{registry.LOCAL_MACHINE, `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall`},
		{registry.LOCAL_MACHINE, `SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall`},
		{registry.CURRENT_USER, `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall`},
	}
	for _, root := range regRoots {
		k, err := registry.OpenKey(root.key, root.path, registry.ENUMERATE_SUB_KEYS|registry.QUERY_VALUE)
		if err != nil {
			continue
		}
		names, err := k.ReadSubKeyNames(-1)
		k.Close()
		if err != nil {
			continue
		}
		for _, subName := range names {
			sub, err := registry.OpenKey(root.key, root.path+`\`+subName, registry.QUERY_VALUE)
			if err != nil {
				continue
			}
			display, _, _ := sub.GetStringValue("DisplayName")
			displayIcon, _, _ := sub.GetStringValue("DisplayIcon")
			installLoc, _, _ := sub.GetStringValue("InstallLocation")
			systemComp, _, _ := sub.GetIntegerValue("SystemComponent")
			sub.Close()

			display = strings.TrimSpace(display)
			if display == "" || systemComp == 1 {
				continue
			}

			exePath := cleanExeFromIconPath(displayIcon)
			if exePath != "" {
				lowerBase := strings.ToLower(filepath.Base(exePath))
				if strings.HasPrefix(lowerBase, "unins") || strings.Contains(lowerBase, "uninstall") {
					exePath = ""
				}
			}
			if exePath != "" {
				if _, err := os.Stat(exePath); err != nil {
					exePath = ""
				}
			}
			if exePath == "" && installLoc != "" {
				dir := strings.Trim(strings.TrimSpace(installLoc), `"`)
				if entries, err := os.ReadDir(dir); err == nil {
					for _, e := range entries {
						if e.IsDir() {
							continue
						}
						lower := strings.ToLower(e.Name())
						if strings.HasSuffix(lower, ".exe") && !strings.HasPrefix(lower, "unins") && !strings.Contains(lower, "uninstall") {
							exePath = filepath.Join(dir, e.Name())
							break
						}
					}
				}
			}
			if exePath == "" {
				continue
			}
			if IsNoiseShortcutNameOrPath(display, exePath) {
				continue
			}
			ensureBucket(exePath, display, 2, 2, "installed")
		}
	}

	// 4. Attach running processes into existing app buckets (and create buckets for non-noise portable/foreground apps).
	for _, ps := range procs {
		lowerPath := strings.ToLower(ps.fullPath)
		key, _, isShared := appGroupKey(ps.fullPath)
		b, exists := buckets[key]
		if !exists {
			if isWindowsSystemBackgroundPath(lowerPath) && !ps.hasWindow {
				continue
			}
			if isNoisyWindowsSystemExe(lowerPath) {
				continue
			}
			if isShared && !ps.hasWindow {
				continue
			}
			pRank := 1
			if ps.hasWindow {
				pRank = 2
			}
			b = ensureBucket(ps.fullPath, ps.displayName, 1, pRank, "running")
		} else if ps.hasWindow && b.primaryRank < 2 {
			b.primaryExe = ps.fullPath
			b.primaryRank = 2
		}
		if ps.hasWindow {
			b.hasWindow = true
		}

		child, ok := b.childByExe[lowerPath]
		if !ok {
			child = &AppChildProcess{
				Name:           ps.displayName,
				ExecutableName: ps.exeFile,
				ExecutablePath: ps.fullPath,
				PIDs:           []int{},
				ParentPID:      int(ps.ppid),
				ParentName:     pidToExeName[ps.ppid],
				IsRunning:      true,
				HasWindow:      ps.hasWindow,
			}
			b.childByExe[lowerPath] = child
		}
		child.PIDs = append(child.PIDs, int(ps.pid))
		if ps.hasWindow {
			child.HasWindow = true
		}
	}

	apps := make([]InstalledApp, 0, len(buckets))
	for _, b := range buckets {
		children := make([]AppChildProcess, 0, len(b.childByExe))
		totalPIDs := 0
		primaryLower := strings.ToLower(b.primaryExe)
		for _, c := range b.childByExe {
			sort.Ints(c.PIDs)
			totalPIDs += len(c.PIDs)
			children = append(children, *c)
		}
		sort.Slice(children, func(i, j int) bool {
			if children[i].HasWindow != children[j].HasWindow {
				return children[i].HasWindow
			}
			iPrimary := strings.ToLower(children[i].ExecutablePath) == primaryLower
			jPrimary := strings.ToLower(children[j].ExecutablePath) == primaryLower
			if iPrimary != jPrimary {
				return iPrimary
			}
			return strings.ToLower(children[i].ExecutableName) < strings.ToLower(children[j].ExecutableName)
		})

		base := filepath.Base(b.primaryExe)
		apps = append(apps, InstalledApp{
			ID:                  b.id,
			Name:                b.name,
			BundlePath:          b.rootDir,
			ExecutableName:      strPtr(base),
			ExecutablePath:      strPtr(b.primaryExe),
			WildcardPath:        b.wildcard,
			IsRunning:           totalPIDs > 0,
			Source:              b.source,
			IsSharedDirectory:   b.isShared,
			HasWindow:           b.hasWindow,
			RunningProcessCount: totalPIDs,
			ChildProcesses:      children,
		})
	}
	sort.Slice(apps, func(i, j int) bool {
		if apps[i].HasWindow != apps[j].HasWindow {
			return apps[i].HasWindow
		}
		if apps[i].IsRunning != apps[j].IsRunning {
			return apps[i].IsRunning
		}
		return strings.ToLower(apps[i].Name) < strings.ToLower(apps[j].Name)
	})

	// 5. Build Task Manager-style runningProcesses with parent-child / app-root grouping.
	type rpNode struct {
		entry      RunningProcessEntry
		parentExes map[string]int
	}
	rpByExe := map[string]*rpNode{}
	for _, ps := range procs {
		lowerPath := strings.ToLower(ps.fullPath)
		n, ok := rpByExe[lowerPath]
		if !ok {
			appRoot := ps.appRoot
			if ps.isShared {
				appRoot = filepath.Dir(ps.fullPath)
			}
			noise := isWindowsSystemBackgroundPath(lowerPath) && !ps.hasWindow
			if isNoisyWindowsSystemExe(lowerPath) {
				noise = true
			}
			n = &rpNode{
				entry: RunningProcessEntry{
					ID:                lowerPath,
					Name:              ps.displayName,
					ExecutableName:    ps.exeFile,
					ExecutablePath:    ps.fullPath,
					AppRoot:           appRoot,
					IsSharedDirectory: ps.isShared,
					PIDs:              []int{},
					ParentPID:         int(ps.ppid),
					ParentName:        pidToExeName[ps.ppid],
					HasWindow:         ps.hasWindow,
					IsSystemNoise:     noise,
					Children:          []AppChildProcess{},
				},
				parentExes: map[string]int{},
			}
			rpByExe[lowerPath] = n
		}
		n.entry.PIDs = append(n.entry.PIDs, int(ps.pid))
		if ps.hasWindow {
			n.entry.HasWindow = true
			n.entry.IsSystemNoise = false
		}
		if pLower, ok := pidToLowerPath[ps.ppid]; ok && pLower != lowerPath {
			pSnap := pidToSnap[ps.ppid]
			if !isParentShellNoise(pSnap.exeFile) {
				n.parentExes[pLower]++
			}
		}
	}

	// Pick a primary node for each non-shared AppRoot (prefer windowed, then shortcut/app primary exe, then most PIDs).
	primaryByRoot := map[string]string{}
	rootHasWindow := map[string]bool{}
	for lowerExe, n := range rpByExe {
		if n.entry.IsSharedDirectory || n.entry.AppRoot == "" {
			continue
		}
		rk := strings.ToLower(n.entry.AppRoot)
		if n.entry.HasWindow {
			rootHasWindow[rk] = true
		}
		curKey, ok := primaryByRoot[rk]
		if !ok {
			primaryByRoot[rk] = lowerExe
			continue
		}
		cur := rpByExe[curKey]
		if n.entry.HasWindow != cur.entry.HasWindow {
			if n.entry.HasWindow {
				primaryByRoot[rk] = lowerExe
			}
			continue
		}
		if b, exists := buckets["root:"+rk]; exists {
			bPrim := strings.ToLower(b.primaryExe)
			if lowerExe == bPrim && curKey != bPrim {
				primaryByRoot[rk] = lowerExe
				continue
			}
			if curKey == bPrim && lowerExe != bPrim {
				continue
			}
		}
		if len(n.entry.PIDs) > len(cur.entry.PIDs) {
			primaryByRoot[rk] = lowerExe
		}
	}

	// Determine parent link for grouping.
	childToParent := map[string]string{}
	for lowerExe, n := range rpByExe {
		sort.Ints(n.entry.PIDs)
		// Rule A: Direct parent exe sharing the same non-shared app root.
		if !n.entry.IsSharedDirectory && n.entry.AppRoot != "" {
			rk := strings.ToLower(n.entry.AppRoot)
			prim := primaryByRoot[rk]
			if prim != "" && prim != lowerExe && !n.entry.HasWindow {
				if rootHasWindow[rk] || n.parentExes[prim] > 0 {
					childToParent[lowerExe] = prim
					continue
				}
			}
		}
		// Rule B: Single dominant non-shell parent exe with same non-shared appRoot.
		bestParent := ""
		bestCount := 0
		for pLower, cnt := range n.parentExes {
			pn, ok := rpByExe[pLower]
			if !ok || pn.entry.IsSystemNoise {
				continue
			}
			sameRoot := !n.entry.IsSharedDirectory && n.entry.AppRoot != "" &&
				strings.EqualFold(n.entry.AppRoot, pn.entry.AppRoot)
			if sameRoot && cnt > bestCount {
				bestParent = pLower
				bestCount = cnt
			}
		}
		if bestParent != "" && !n.entry.HasWindow && childToParent[bestParent] != lowerExe {
			childToParent[lowerExe] = bestParent
		}
	}

	// Attach children (flatten 1 level to root parent to avoid cycles/deep nesting).
	resolveRoot := func(k string) string {
		seen := map[string]bool{k: true}
		cur := k
		for {
			p, ok := childToParent[cur]
			if !ok || seen[p] {
				return cur
			}
			seen[p] = true
			cur = p
		}
	}

	for childKey := range childToParent {
		parentKey := resolveRoot(childKey)
		if parentKey == childKey {
			continue
		}
		child := rpByExe[childKey]
		parent := rpByExe[parentKey]
		if child == nil || parent == nil {
			continue
		}
		parent.entry.Children = append(parent.entry.Children, AppChildProcess{
			Name:           child.entry.Name,
			ExecutableName: child.entry.ExecutableName,
			ExecutablePath: child.entry.ExecutablePath,
			PIDs:           append([]int{}, child.entry.PIDs...),
			ParentPID:      child.entry.ParentPID,
			ParentName:     child.entry.ParentName,
			IsRunning:      true,
			HasWindow:      child.entry.HasWindow,
		})
	}

	runningProcs := make([]RunningProcessEntry, 0, len(rpByExe))
	for lowerExe, n := range rpByExe {
		if _, isChild := childToParent[lowerExe]; isChild && resolveRoot(lowerExe) != lowerExe {
			continue
		}
		sort.Slice(n.entry.Children, func(i, j int) bool {
			return strings.ToLower(n.entry.Children[i].ExecutableName) < strings.ToLower(n.entry.Children[j].ExecutableName)
		})
		runningProcs = append(runningProcs, n.entry)
	}
	sort.Slice(runningProcs, func(i, j int) bool {
		if runningProcs[i].HasWindow != runningProcs[j].HasWindow {
			return runningProcs[i].HasWindow
		}
		if runningProcs[i].IsSystemNoise != runningProcs[j].IsSystemNoise {
			return !runningProcs[i].IsSystemNoise
		}
		if len(runningProcs[i].Children) != len(runningProcs[j].Children) {
			return len(runningProcs[i].Children) > len(runningProcs[j].Children)
		}
		return strings.ToLower(runningProcs[i].Name) < strings.ToLower(runningProcs[j].Name)
	})

	return apps, runningProcs
}

func isNoisyWindowsSystemExe(lowerPath string) bool {
	base := filepath.Base(lowerPath)
	switch base {
	case "svchost.exe", "csrss.exe", "smss.exe", "wininit.exe", "winlogon.exe",
		"services.exe", "lsass.exe", "fontdrvhost.exe", "dwm.exe", "conhost.exe",
		"dllhost.exe", "sihost.exe", "taskhostw.exe", "runtimebroker.exe",
		"registry", "system", "idle":
		return true
	}
	return false
}
