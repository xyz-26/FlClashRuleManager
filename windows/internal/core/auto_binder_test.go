package core

import (
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	_ "modernc.org/sqlite"
)

type fakeBinderHooks struct {
	exePath string
	running bool
	quitErr error
}

func (f fakeBinderHooks) locateFlClashExe(override string) (string, error) { return f.exePath, nil }
func (f fakeBinderHooks) currentFlClashPIDs() []int {
	if f.running {
		return []int{1234}
	}
	return nil
}
func (f fakeBinderHooks) isFlClashCoreRunning() bool     { return false }
func (f fakeBinderHooks) quitFlClashStrictly() error     { return f.quitErr }
func (f fakeBinderHooks) relaunchFlClash(p string) error { return nil }

func TestAutoBinderHelpers(t *testing.T) {
	if got := NormalizeControllerURL(":9090"); got != "http://127.0.0.1:9090" {
		t.Fatalf("got %q", got)
	}
	if got := NormalizeControllerURL("0.0.0.0:9090"); got != "http://127.0.0.1:9090" {
		t.Fatalf("got %q", got)
	}

	emptyRaw := `{"patchClashConfig":{"external-controller":"","secret":""},"appSettingProps":{"autoRun":false}}`
	patched, s1, err := PatchFlutterConfigJSON(emptyRaw, DefaultControllerBind, nil)
	if err != nil {
		t.Fatal(err)
	}
	if !s1.WasModified || len(s1.Secret) != 32 {
		t.Fatalf("unexpected settings: %+v", s1)
	}
	if !strings.Contains(patched, "127.0.0.1:9090") || !strings.Contains(patched, `"autoRun":false`) {
		t.Fatalf("unexpected patched JSON: %s", patched)
	}

	yaml := "rule-providers:\n  frm-direct:\n    type: \"file\"\n    path: \"C:\\\\temp\\\\a42b\"\n  other:\n    path: \"C:\\\\ignore\"\n"
	parsed := ParseFrmProviderPaths(yaml)
	if parsed["frm-direct"] != `C:\temp\a42b` || len(parsed) != 1 {
		t.Fatalf("unexpected parsed provider paths: %+v", parsed)
	}
}

func TestBindAndUnbindSQLiteRoundTrip(t *testing.T) {
	flDir := t.TempDir()
	dbPath := filepath.Join(flDir, "database.sqlite")
	prefsPath := filepath.Join(flDir, "shared_preferences.json")

	db, err := sql.Open("sqlite", dbPath)
	if err != nil {
		t.Fatal(err)
	}
	schema := `
	CREATE TABLE scripts (
		id INTEGER PRIMARY KEY,
		label TEXT NOT NULL,
		last_update_time INTEGER NOT NULL,
		url TEXT,
		"order" INTEGER NOT NULL
	);
	CREATE TABLE profiles (
		id INTEGER PRIMARY KEY,
		label TEXT NOT NULL,
		extend_type TEXT,
		script_id INTEGER,
		trust_inbounds INTEGER
	);
	INSERT INTO profiles (id, label, extend_type, script_id, trust_inbounds) VALUES (1, 'SubA', 'standard', NULL, 0);
	INSERT INTO profiles (id, label, extend_type, script_id, trust_inbounds) VALUES (2, 'SubB', 'script', 42, 0);
	`
	if _, err := db.Exec(schema); err != nil {
		db.Close()
		t.Fatal(err)
	}
	db.Close()

	prefsPayload, _ := json.Marshal(map[string]any{
		"flutter.config": `{"patchClashConfig":{"external-controller":"","secret":""},"appSettingProps":{"autoRun":false}}`,
	})
	if err := os.WriteFile(prefsPath, prefsPayload, 0o600); err != nil {
		t.Fatal(err)
	}

	hooks := fakeBinderHooks{exePath: `C:\Fake\FlClash.exe`, running: true}
	res, err := bindBridgeScriptWithHooks(flDir, "", "// bridge js", false, hooks)
	if err != nil {
		t.Fatalf("bind failed: %v", err)
	}
	if res.BoundProfileCount != 1 {
		t.Fatalf("expected 1 newly bound profile (SubA only, leaving SubB's custom script alone), got %d", res.BoundProfileCount)
	}
	if !res.ControllerWasAutoConfigured || len(res.Secret) != 32 {
		t.Fatalf("expected controller auto-configured, got %+v", res)
	}
	if settings := ReadFlClashControllerSettings(flDir); settings == nil || settings.Secret != res.Secret {
		t.Fatalf("failed to re-read shared_preferences.json settings: %+v", settings)
	}

	// Verify script file written
	if _, err := os.Stat(res.ScriptPath); err != nil {
		t.Fatalf("expected script file created: %v", err)
	}

	// Unbind
	unbindRes, err := unbindFromFlClashWithHooks(flDir, "", false, hooks)
	if err != nil {
		t.Fatalf("unbind failed: %v", err)
	}
	if unbindRes.UnboundProfileCount != 1 {
		t.Fatalf("expected 1 unbound profile, got %d", unbindRes.UnboundProfileCount)
	}
	if _, err := os.Stat(res.ScriptPath); !os.IsNotExist(err) {
		t.Fatal("expected script file removed after unbind")
	}
}

func TestBindAndUnbindWALModeSQLite(t *testing.T) {
	flDir := t.TempDir()
	dbPath := filepath.Join(flDir, "database.sqlite")
	prefsPath := filepath.Join(flDir, "shared_preferences.json")

	db, err := sql.Open("sqlite", dbPath)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`PRAGMA journal_mode=WAL;`); err != nil {
		db.Close()
		t.Fatal(err)
	}
	schema := `
	CREATE TABLE scripts (
		id INTEGER PRIMARY KEY,
		label TEXT NOT NULL,
		last_update_time INTEGER NOT NULL,
		url TEXT,
		"order" INTEGER NOT NULL
	);
	CREATE TABLE profiles (
		id INTEGER PRIMARY KEY,
		label TEXT NOT NULL,
		extend_type TEXT,
		script_id INTEGER,
		trust_inbounds INTEGER
	);
	INSERT INTO profiles (id, label, extend_type, script_id, trust_inbounds) VALUES (1, 'WAL-Sub', 'standard', NULL, 0);
	`
	if _, err := db.Exec(schema); err != nil {
		db.Close()
		t.Fatal(err)
	}
	// Keep an open reader briefly before closing so WAL file is flushed with real frames.
	var label string
	if err := db.QueryRow(`SELECT label FROM profiles WHERE id = 1;`).Scan(&label); err != nil || label != "WAL-Sub" {
		db.Close()
		t.Fatalf("unexpected row: %q %v", label, err)
	}
	db.Close()

	prefsPayload, _ := json.Marshal(map[string]any{
		"flutter.config": `{"patchClashConfig":{"external-controller":"127.0.0.1:9090","secret":"existing"},"appSettingProps":{"autoRun":true}}`,
	})
	if err := os.WriteFile(prefsPath, prefsPayload, 0o600); err != nil {
		t.Fatal(err)
	}

	hooks := fakeBinderHooks{exePath: `C:\Fake\FlClash.exe`, running: true}
	bindRes, err := bindBridgeScriptWithHooks(flDir, "", "// wal bridge", false, hooks)
	if err != nil {
		t.Fatalf("WAL bind failed: %v", err)
	}
	if bindRes.BoundProfileCount != 1 {
		t.Fatalf("expected 1 bound profile in WAL mode, got %d", bindRes.BoundProfileCount)
	}
	if bindRes.ControllerWasAutoConfigured || bindRes.Secret != "existing" {
		t.Fatalf("expected existing controller config preserved, got %+v", bindRes)
	}
	if err := verifySQLiteIntegrity(dbPath); err != nil {
		t.Fatalf("integrity check failed after WAL bind: %v", err)
	}

	unbindRes, err := unbindFromFlClashWithHooks(flDir, "", false, hooks)
	if err != nil {
		t.Fatalf("WAL unbind failed: %v", err)
	}
	if unbindRes.UnboundProfileCount != 1 {
		t.Fatalf("expected 1 unbound profile in WAL mode, got %d", unbindRes.UnboundProfileCount)
	}
	if err := verifySQLiteIntegrity(dbPath); err != nil {
		t.Fatalf("integrity check failed after WAL unbind: %v", err)
	}
	// Verify WAL data is intact after rollback helper test
	restoreDatabase(bindRes.BackupPath, dbPath)
	db2, err := openSQLite(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	defer db2.Close()
	if err := db2.QueryRow(`SELECT label FROM profiles WHERE id = 1;`).Scan(&label); err != nil || label != "WAL-Sub" {
		t.Fatalf("WAL backup restore lost row: %q %v", label, err)
	}
}
