package core

import (
	"fmt"
	"strings"
	"testing"
)

func TestInferWindowsAppRoot(t *testing.T) {
	cases := []struct {
		name       string
		exePath    string
		wantRoot   string
		wantShared bool
	}{
		{
			name:       "Gemini versioned app-x.y.z",
			exePath:    `C:\Users\alice\AppData\Local\Google\Gemini\app-1.29.3\Gemini.exe`,
			wantRoot:   `C:\Users\alice\AppData\Local\Google\Gemini`,
			wantShared: false,
		},
		{
			name:       "Brave Application wrapper",
			exePath:    `C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe`,
			wantRoot:   `C:\Program Files\BraveSoftware\Brave-Browser`,
			wantShared: false,
		},
		{
			name:       "WeChat bracketed version dir",
			exePath:    `C:\Program Files (x86)\Tencent\WeChat\[3.9.10.27]\WeChat.exe`,
			wantRoot:   `C:\Program Files (x86)\Tencent\WeChat`,
			wantShared: false,
		},
		{
			name:       "App nested bin inside version",
			exePath:    `D:\Tools\MyApp\v2.4.1\bin\myapp.exe`,
			wantRoot:   `D:\Tools\MyApp`,
			wantShared: false,
		},
		{
			name:       "Antigravity under Local Programs",
			exePath:    `C:\Users\alice\AppData\Local\Programs\Antigravity\Antigravity.exe`,
			wantRoot:   `C:\Users\alice\AppData\Local\Programs\Antigravity`,
			wantShared: false,
		},
		{
			name:       "System32 cmd.exe is shared",
			exePath:    `C:\Windows\System32\cmd.exe`,
			wantRoot:   `C:\Windows\System32`,
			wantShared: true,
		},
		{
			name:       "Desktop portable exe is shared",
			exePath:    `C:\Users\alice\Desktop\tool.exe`,
			wantRoot:   `C:\Users\alice\Desktop`,
			wantShared: true,
		},
		{
			name:       "go bin tool is shared",
			exePath:    `C:\Users\alice\go\bin\ut.exe`,
			wantRoot:   `C:\Users\alice\go\bin`,
			wantShared: true,
		},
		{
			name:       "nodejs shared folder",
			exePath:    `C:\Program Files\nodejs\node.exe`,
			wantRoot:   `C:\Program Files\nodejs`,
			wantShared: true,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			gotRoot, gotShared := InferWindowsAppRoot(tc.exePath)
			if gotRoot != tc.wantRoot || gotShared != tc.wantShared {
				t.Fatalf("InferWindowsAppRoot(%q) = (%q, %v), want (%q, %v)",
					tc.exePath, gotRoot, gotShared, tc.wantRoot, tc.wantShared)
			}
		})
	}
}

func TestIsProtectedWindowsDir(t *testing.T) {
	protected := []string{
		`C:\`,
		`D:\`,
		`C:\Windows`,
		`C:\Windows\System32`,
		`C:\Program Files`,
		`C:\Program Files\`,
		`C:\Program Files (x86)`,
		`C:\ProgramData`,
		`C:\Program Files\Common Files`,
		`C:\Users\alice`,
		`C:\Users\alice\Desktop`,
		`C:\Users\alice\Downloads`,
		`C:\Users\alice\Documents`,
		`C:\Users\alice\AppData`,
		`C:\Users\alice\AppData\Local`,
		`C:\Users\alice\AppData\Local\Programs`,
		`C:\Users\alice\AppData\Roaming`,
		`C:\Users\alice\AppData\Local\Temp`,
		`C:\Users\alice\AppData\Local\Microsoft\WindowsApps`,
		`C:\Users\alice\go\bin`,
		`C:\Users\alice\.cargo\bin`,
		`C:\Users\alice\.local\bin`,
		`C:\Users\alice\scoop\shims`,
		`C:\ProgramData\chocolatey\bin`,
	}
	for _, dir := range protected {
		if !IsProtectedWindowsDir(dir) {
			t.Errorf("expected %q to be protected", dir)
		}
	}

	allowed := []string{
		`C:\Program Files\Google\Chrome`,
		`C:\Users\alice\AppData\Local\Google\Gemini`,
		`C:\Users\alice\AppData\Local\Programs\Antigravity`,
		`D:\Games\MyGame`,
	}
	for _, dir := range allowed {
		if IsProtectedWindowsDir(dir) {
			t.Errorf("expected %q NOT to be protected", dir)
		}
	}
}

func TestBuildAppRuleFromPathSmartRootAndGuard(t *testing.T) {
	// Protected directory must be rejected.
	for _, dir := range []string{`C:\`, `C:\Program Files\`, `C:\Users\alice\Desktop\`, `C:\Windows\System32\`} {
		if _, err := BuildAppRuleFromPath(dir, MatchProcessPathWildcard, "DIRECT"); err == nil {
			t.Fatalf("expected error for protected dir %q", dir)
		} else if !strings.Contains(err.Error(), "安全保护") {
			t.Fatalf("expected safety error for %q, got: %v", dir, err)
		}
	}

	// Wildcard from versioned exe collapses to app root.
	rGemini, err := BuildAppRuleFromPath(`C:\Users\alice\AppData\Local\Google\Gemini\app-1.29.3\Gemini.exe`, MatchProcessPathWildcard, "Proxy")
	if err != nil {
		t.Fatal(err)
	}
	if rGemini.MatchMode != MatchProcessPathWildcard || rGemini.Content != `C:\Users\alice\AppData\Local\Google\Gemini\*` {
		t.Fatalf("unexpected Gemini rule: %+v", rGemini)
	}

	// Wildcard from shared dir exe falls back to PROCESS-PATH.
	rDesktop, err := BuildAppRuleFromPath(`C:\Users\alice\Desktop\tool.exe`, MatchProcessPathWildcard, "DIRECT")
	if err != nil {
		t.Fatal(err)
	}
	if rDesktop.MatchMode != MatchProcessPath || rDesktop.Content != `C:\Users\alice\Desktop\tool.exe` {
		t.Fatalf("expected fallback to PROCESS-PATH, got: %+v", rDesktop)
	}

	// Shortcut (.lnk) resolution via hook.
	orig := ResolveShortcutFunc
	defer func() { ResolveShortcutFunc = orig }()
	ResolveShortcutFunc = func(p string) (string, error) {
		if strings.HasSuffix(p, "Gemini.lnk") {
			return `C:\Users\alice\AppData\Local\Google\Gemini\app-1.29.3\Gemini.exe`, nil
		}
		return "", fmt.Errorf("missing")
	}
	rLnk, err := BuildAppRuleFromPath(`C:\Users\alice\Desktop\Gemini.lnk`, MatchProcessPathWildcard, "Proxy")
	if err != nil {
		t.Fatal(err)
	}
	if rLnk.MatchMode != MatchProcessPathWildcard || rLnk.Content != `C:\Users\alice\AppData\Local\Google\Gemini\*` {
		t.Fatalf("unexpected .lnk rule: %+v", rLnk)
	}
}

func TestIsNoiseShortcutNameOrPath(t *testing.T) {
	if !IsNoiseShortcutNameOrPath("Uninstall Brave", `C:\Program Files\Brave\uninstall.exe`) {
		t.Error("expected uninstaller to be noise")
	}
	if !IsNoiseShortcutNameOrPath("卸载微信", `C:\Program Files\Tencent\WeChat\uninst.exe`) {
		t.Error("expected Chinese uninstaller to be noise")
	}
	if !IsNoiseShortcutNameOrPath("smartctl", `C:\Program Files\smartmontools\bin\runcmdu.exe`) {
		t.Error("expected runcmdu.exe to be noise")
	}
	if !IsNoiseShortcutNameOrPath("Command Prompt", `C:\Windows\System32\cmd.exe`) {
		t.Error("expected cmd.exe to be noise")
	}
	if IsNoiseShortcutNameOrPath("Gemini", `C:\Users\alice\AppData\Local\Google\Gemini\Gemini.exe`) {
		t.Error("expected Gemini NOT to be noise")
	}
	if IsNoiseShortcutNameOrPath("Brave", `C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe`) {
		t.Error("expected Brave NOT to be noise")
	}
}
