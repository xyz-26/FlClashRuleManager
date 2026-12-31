package core

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

const (
	UnlockTestsRepoURL  = "https://github.com/oneclickvirt/UnlockTests"
	UnlockTestsMinBytes = 1_000_000
)

func CurrentEngineArch() string {
	switch runtime.GOARCH {
	case "arm64":
		return "arm64"
	default:
		return "amd64"
	}
}

func DefaultEngineDownloadURL() string {
	arch := CurrentEngineArch()
	// oneclickvirt/UnlockTests release assets use no `.exe` extension even for Windows (e.g. `ut-windows-amd64`).
	return fmt.Sprintf("https://github.com/oneclickvirt/UnlockTests/releases/download/output/ut-%s-%s", runtime.GOOS, arch)
}

func engineBinaryName() string {
	if runtime.GOOS == "windows" {
		return "ut.exe"
	}
	return "ut"
}

func ToolsDirectory(dataDir string) string {
	return filepath.Join(dataDir, "tools")
}

func ManagedEnginePath(dataDir string) string {
	return filepath.Join(ToolsDirectory(dataDir), engineBinaryName())
}

func BackupEnginePath(dataDir string) string {
	if runtime.GOOS == "windows" {
		return filepath.Join(ToolsDirectory(dataDir), "ut.bak.exe")
	}
	return filepath.Join(ToolsDirectory(dataDir), "ut.bak")
}

func TempEnginePath(dataDir string) string {
	// Keep `.exe` suffix on Windows so ProbeEngineVersion can execute the temp file before renaming.
	if runtime.GOOS == "windows" {
		return filepath.Join(ToolsDirectory(dataDir), "ut.tmp.exe")
	}
	return filepath.Join(ToolsDirectory(dataDir), "ut.tmp")
}

func isExecutableFile(path string) bool {
	info, err := os.Stat(path)
	if err != nil || info.IsDir() {
		return false
	}
	if runtime.GOOS == "windows" {
		return true
	}
	return info.Mode()&0o111 != 0
}

func IsValidExecutableHeader(path string) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	buf := make([]byte, 4)
	n, err := io.ReadFull(f, buf)
	if err != nil || n < 2 {
		return false
	}
	if runtime.GOOS == "windows" {
		// Windows PE header starts with "MZ".
		return buf[0] == 'M' && buf[1] == 'Z'
	}
	if n < 4 {
		return false
	}
	// Mach-O or ELF headers for non-Windows dev verification.
	magic := uint32(buf[0])<<24 | uint32(buf[1])<<16 | uint32(buf[2])<<8 | uint32(buf[3])
	switch magic {
	case 0xFEEDFACF, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA, 0xFEEDFACE, 0xCEFAEDFE, 0x7F454C46:
		return true
	}
	return false
}

func LocateEngine(dataDir, customPath string) (string, ExternalEngineSource) {
	if trimmed := strings.TrimSpace(customPath); trimmed != "" && isExecutableFile(trimmed) {
		return trimmed, EngineCustomPath
	}
	managed := ManagedEnginePath(dataDir)
	if isExecutableFile(managed) {
		return managed, EngineManagedTools
	}
	if found, err := exec.LookPath("ut"); err == nil && found != "" {
		return found, EngineSystemPath
	}
	if home, err := os.UserHomeDir(); err == nil {
		candidate := filepath.Join(home, "go", "bin", engineBinaryName())
		if isExecutableFile(candidate) {
			return candidate, EngineSystemPath
		}
	}
	return "", EngineNotInstalled
}

func RunEngineProcess(ctx context.Context, exePath string, args []string, timeout time.Duration) (exitCode int, stdout, stderr string, err error) {
	runCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(runCtx, exePath, args...)
	configureHiddenProc(cmd)
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	err = cmd.Run()
	stdout = outBuf.String()
	stderr = errBuf.String()
	if err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok {
			return exitErr.ExitCode(), stdout, stderr, nil
		}
		return -1, stdout, stderr, err
	}
	return 0, stdout, stderr, nil
}

func ProbeEngineVersion(ctx context.Context, exePath string) (string, error) {
	code, stdout, stderr, err := RunEngineProcess(ctx, exePath, []string{"-v"}, 5*time.Second)
	if err != nil {
		return "", fmt.Errorf("新下载的引擎自检失败（ut -v）：%w", err)
	}
	combined := strings.TrimSpace(stdout + "\n" + stderr)
	if code != 0 || combined == "" {
		if combined == "" {
			combined = fmt.Sprintf("exit %d", code)
		}
		return "", fmt.Errorf("新下载的引擎自检失败（ut -v）：%s", combined)
	}
	if idx := strings.IndexAny(combined, "\r\n"); idx >= 0 {
		return combined[:idx], nil
	}
	return combined, nil
}

func InspectEngineStatus(ctx context.Context, dataDir, customPath string) ExternalEngineStatus {
	hasBackup := isExecutableFile(BackupEnginePath(dataDir))
	resolved, source := LocateEngine(dataDir, customPath)
	if resolved == "" {
		return ExternalEngineStatus{
			IsInstalled:        false,
			Source:             EngineNotInstalled,
			HasBackup:          hasBackup,
			Architecture:       CurrentEngineArch(),
			DefaultDownloadURL: DefaultEngineDownloadURL(),
		}
	}
	var verPtr *string
	if ver, err := ProbeEngineVersion(ctx, resolved); err == nil {
		verPtr = strPtr(ver)
	}
	return ExternalEngineStatus{
		IsInstalled:        true,
		ResolvedPath:       strPtr(resolved),
		Source:             source,
		VersionText:        verPtr,
		HasBackup:          hasBackup,
		Architecture:       CurrentEngineArch(),
		DefaultDownloadURL: DefaultEngineDownloadURL(),
	}
}

func DownloadAndInstallEngine(ctx context.Context, dataDir, proxyURL, customURL string) (ExternalEngineStatus, error) {
	urlStr := strings.TrimSpace(customURL)
	if urlStr == "" {
		urlStr = DefaultEngineDownloadURL()
	}
	parsed, err := url.Parse(urlStr)
	if err != nil || parsed.Host == "" {
		return ExternalEngineStatus{}, fmt.Errorf("下载链接无效：%s", urlStr)
	}
	if !strings.EqualFold(parsed.Scheme, "https") {
		return ExternalEngineStatus{}, fmt.Errorf("出于安全考虑，默认下载仅允许 HTTPS 地址：%s", urlStr)
	}

	toolsDir := ToolsDirectory(dataDir)
	if err := os.MkdirAll(toolsDir, 0o755); err != nil {
		return ExternalEngineStatus{}, err
	}
	tmpPath := TempEnginePath(dataDir)
	managedPath := ManagedEnginePath(dataDir)
	backupPath := BackupEnginePath(dataDir)
	_ = os.Remove(tmpPath)

	var proxies []string
	if strings.TrimSpace(proxyURL) != "" {
		proxies = append(proxies, strings.TrimSpace(proxyURL))
	}
	proxies = append(proxies, "")

	var lastErr error
	downloaded := false
	for _, p := range proxies {
		client, err := MakeProxyClient(p, 90*time.Second)
		if err != nil {
			lastErr = err
			continue
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, urlStr, nil)
		if err != nil {
			lastErr = err
			continue
		}
		resp, err := client.Do(req)
		if err != nil {
			lastErr = err
			continue
		}
		if resp.StatusCode < 200 || resp.StatusCode > 299 {
			resp.Body.Close()
			lastErr = fmt.Errorf("HTTP %d", resp.StatusCode)
			continue
		}
		f, err := os.Create(tmpPath)
		if err != nil {
			resp.Body.Close()
			lastErr = err
			continue
		}
		_, copyErr := io.Copy(f, io.LimitReader(resp.Body, 200*1024*1024))
		closeErr := f.Close()
		resp.Body.Close()
		if copyErr != nil || closeErr != nil {
			if copyErr != nil {
				lastErr = copyErr
			} else {
				lastErr = closeErr
			}
			_ = os.Remove(tmpPath)
			continue
		}
		downloaded = true
		break
	}
	if !downloaded {
		_ = os.Remove(tmpPath)
		msg := "未知错误"
		if lastErr != nil {
			msg = lastErr.Error()
		}
		return ExternalEngineStatus{}, fmt.Errorf("下载检测引擎失败：%s", msg)
	}

	info, err := os.Stat(tmpPath)
	if err != nil || info.Size() < UnlockTestsMinBytes {
		size := int64(0)
		if info != nil {
			size = info.Size()
		}
		_ = os.Remove(tmpPath)
		return ExternalEngineStatus{}, fmt.Errorf("下载文件过小（%d 字节），可能不完整", size)
	}
	if !IsValidExecutableHeader(tmpPath) {
		_ = os.Remove(tmpPath)
		return ExternalEngineStatus{}, fmt.Errorf("下载的文件不是有效的可执行文件（文件头校验失败）")
	}
	if runtime.GOOS != "windows" {
		_ = os.Chmod(tmpPath, 0o755)
	}
	if _, err := ProbeEngineVersion(ctx, tmpPath); err != nil {
		_ = os.Remove(tmpPath)
		return ExternalEngineStatus{}, err
	}

	if _, err := os.Stat(managedPath); err == nil {
		_ = os.Remove(backupPath)
		_ = copyFile(managedPath, backupPath)
	}
	if err := os.Rename(tmpPath, managedPath); err != nil {
		_ = os.Remove(managedPath)
		if err2 := os.Rename(tmpPath, managedPath); err2 != nil {
			_ = os.Remove(tmpPath)
			return ExternalEngineStatus{}, err2
		}
	}
	return InspectEngineStatus(ctx, dataDir, ""), nil
}

func RollbackEngineToBackup(ctx context.Context, dataDir string) (ExternalEngineStatus, error) {
	backupPath := BackupEnginePath(dataDir)
	managedPath := ManagedEnginePath(dataDir)
	if !isExecutableFile(backupPath) {
		return ExternalEngineStatus{}, fmt.Errorf("当前没有可回滚的旧版本备份")
	}
	tmpPath := TempEnginePath(dataDir)
	_ = os.Remove(tmpPath)
	if err := copyFile(backupPath, tmpPath); err != nil {
		return ExternalEngineStatus{}, err
	}
	if runtime.GOOS != "windows" {
		_ = os.Chmod(tmpPath, 0o755)
	}
	if err := os.Rename(tmpPath, managedPath); err != nil {
		_ = os.Remove(managedPath)
		if err2 := os.Rename(tmpPath, managedPath); err2 != nil {
			_ = os.Remove(tmpPath)
			return ExternalEngineStatus{}, err2
		}
	}
	return InspectEngineStatus(ctx, dataDir, ""), nil
}
