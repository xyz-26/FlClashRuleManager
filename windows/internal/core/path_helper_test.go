package core

import (
	"path/filepath"
	"testing"
)

func TestCleanPastedPath(t *testing.T) {
	if got := CleanPastedPath(`  "C:\Program Files\App\app.exe"  `); got != `C:\Program Files\App\app.exe` {
		t.Fatalf("got %q", got)
	}
	if got := CleanPastedPath(`'C:\Tools\my tool.exe'`); got != `C:\Tools\my tool.exe` {
		t.Fatalf("got %q", got)
	}
	if got := CleanPastedPath("  \n  "); got != "" {
		t.Fatalf("expected empty, got %q", got)
	}
}

func TestBuildAppRuleFromPath(t *testing.T) {
	// Quoted Windows executable path -> PROCESS-PATH
	r, err := BuildAppRuleFromPath(`"C:\Program Files\Foo\bar.exe"`, "", "DIRECT")
	if err != nil {
		t.Fatal(err)
	}
	if r.MatchMode != MatchProcessPath || r.Content != `C:\Program Files\Foo\bar.exe` || r.DisplayName != "bar" {
		t.Fatalf("unexpected rule: %+v", r)
	}

	// Same path with preferred PROCESS-NAME
	rName, err := BuildAppRuleFromPath(`C:\Program Files\Foo\bar.exe`, MatchProcessName, "Proxy")
	if err != nil {
		t.Fatal(err)
	}
	if rName.MatchMode != MatchProcessName || rName.Content != "bar.exe" || rName.DisplayName != "bar" {
		t.Fatalf("unexpected name rule: %+v", rName)
	}

	// Same path with preferred PROCESS-PATH-WILDCARD
	rWild, err := BuildAppRuleFromPath(`C:\Program Files\Foo\bar.exe`, MatchProcessPathWildcard, "Proxy")
	if err != nil {
		t.Fatal(err)
	}
	if rWild.MatchMode != MatchProcessPathWildcard || rWild.Content != `C:\Program Files\Foo\*` {
		t.Fatalf("unexpected wildcard rule: %+v", rWild)
	}

	// Directory with trailing backslash
	rDir, err := BuildAppRuleFromPath(`"D:\Games\MyGame\"`, "", "DIRECT")
	if err != nil {
		t.Fatal(err)
	}
	if rDir.MatchMode != MatchProcessPathWildcard || rDir.Content != `D:\Games\MyGame\*` || rDir.DisplayName != "MyGame" {
		t.Fatalf("unexpected dir rule: %+v", rDir)
	}

	// Real temp directory on disk (no trailing slash)
	tmpDir := t.TempDir()
	rRealDir, err := BuildAppRuleFromPath(tmpDir, "", "DIRECT")
	if err != nil {
		t.Fatal(err)
	}
	if rRealDir.MatchMode != MatchProcessPathWildcard || rRealDir.DisplayName != filepath.Base(tmpDir) {
		t.Fatalf("unexpected real dir rule: %+v", rRealDir)
	}

	// Already wildcard
	rPat, err := BuildAppRuleFromPath(`C:\Apps\Steam\*`, "", "DIRECT")
	if err != nil {
		t.Fatal(err)
	}
	if rPat.MatchMode != MatchProcessPathWildcard || rPat.Content != `C:\Apps\Steam\*` || rPat.DisplayName != "Steam" {
		t.Fatalf("unexpected wildcard pattern rule: %+v", rPat)
	}

	// macOS .app bundle
	rApp, err := BuildAppRuleFromPath(`/Applications/Telegram.app`, "", "DIRECT")
	if err != nil {
		t.Fatal(err)
	}
	if rApp.MatchMode != MatchProcessPathWildcard || rApp.Content != `/Applications/Telegram.app/*` || rApp.DisplayName != "Telegram" {
		t.Fatalf("unexpected .app rule: %+v", rApp)
	}
}
