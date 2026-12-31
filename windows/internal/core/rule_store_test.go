package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestPersistedConfigBackwardCompatibility(t *testing.T) {
	legacy := `{"controllerURL":"http://127.0.0.1:9090","controllerSecret":"","bucketOrder":["DIRECT"],"appRules":[],"generalRules":[]}`
	var decoded PersistedConfig
	if err := json.Unmarshal([]byte(legacy), &decoded); err != nil {
		t.Fatal(err)
	}
	if !decoded.CloseAffectedConnectionsOnApply {
		t.Fatal("expected closeAffectedConnectionsOnApply to default to true")
	}
	if decoded.NodeSlotCount != DefaultNodeSlotCount {
		t.Fatalf("expected default slot count %d, got %d", DefaultNodeSlotCount, decoded.NodeSlotCount)
	}
	if decoded.NodeSlotAssignments == nil {
		t.Fatal("expected non-nil nodeSlotAssignments map")
	}
}

func TestExportImportAndSecretPreservation(t *testing.T) {
	tmp := t.TempDir()
	store := NewRuleStore(tmp, "", "", false)
	store.UpdateControllerSettings("http://127.0.0.1:9090", "super-secret")
	store.AddAppRule(AppRule{DisplayName: "Edge", MatchMode: MatchProcessName, Content: "msedge.exe", Target: "DIRECT", Enabled: true})

	exported, err := store.ExportConfigData(false)
	if err != nil {
		t.Fatal(err)
	}
	var decoded PersistedConfig
	if err := json.Unmarshal(exported, &decoded); err != nil {
		t.Fatal(err)
	}
	if decoded.ControllerSecret != "" {
		t.Fatalf("expected empty secret on export, got %q", decoded.ControllerSecret)
	}

	if err := store.ImportConfig(exported); err != nil {
		t.Fatal(err)
	}
	if store.Config().ControllerSecret != "super-secret" {
		t.Fatal("expected local secret to be preserved on import")
	}
	if !store.Snapshot().HasUnsavedChanges {
		t.Fatal("expected hasUnsavedChanges after import")
	}
}

func TestConflictDetectionAndUndoLastDelete(t *testing.T) {
	tmp := t.TempDir()
	store := NewRuleStore(tmp, "", "", false)

	r1 := store.AddAppRule(AppRule{DisplayName: "Edge 1", MatchMode: MatchProcessName, Content: "msedge.exe", Target: "DIRECT", Enabled: true})
	r2 := store.AddAppRule(AppRule{DisplayName: "Curl", MatchMode: MatchProcessName, Content: "curl.exe", Target: "DIRECT", Enabled: true})
	r3 := store.AddAppRule(AppRule{DisplayName: "Edge 2", MatchMode: MatchProcessName, Content: "MSEDGE.EXE", Target: "REJECT", Enabled: true})

	snap := store.Snapshot()
	if len(snap.ConflictingAppRuleIDs) != 2 {
		t.Fatalf("expected 2 conflicting rules, got %v", snap.ConflictingAppRuleIDs)
	}
	conflictMap := map[string]bool{}
	for _, id := range snap.ConflictingAppRuleIDs {
		conflictMap[id] = true
	}
	if !conflictMap[r1.ID] || !conflictMap[r3.ID] || conflictMap[r2.ID] {
		t.Fatalf("unexpected conflicts: %v", snap.ConflictingAppRuleIDs)
	}

	if !store.DeleteAppRule(r2.ID) {
		t.Fatal("expected delete to succeed")
	}
	if !store.Snapshot().CanUndoDelete {
		t.Fatal("expected canUndoDelete true")
	}
	if !store.UndoLastDelete() {
		t.Fatal("expected undo to succeed")
	}
	if store.Snapshot().Config.AppRules[1].ID != r2.ID {
		t.Fatal("expected deleted rule restored at original index")
	}
}

func TestPresetsIdempotent(t *testing.T) {
	tmp := t.TempDir()
	store := NewRuleStore(tmp, "", "", false)

	if n := store.AddPresetTailscaleDirect(); n != 2 {
		t.Fatalf("expected 2 tailscale rules added, got %d", n)
	}
	if n := store.AddPresetTailscaleDirect(); n != 0 {
		t.Fatalf("expected 0 duplicate tailscale rules, got %d", n)
	}
	if n := store.AddPresetEasyTierDirect(); n != 1 {
		t.Fatalf("expected 1 easytier rule, got %d", n)
	}
	if n := store.AddPresetLANDirect(); n != 2 {
		t.Fatalf("expected 2 LAN rules, got %d", n)
	}
	if n := store.AddPresetBlockQUIC(); n != 1 {
		t.Fatalf("expected 1 QUIC rule, got %d", n)
	}

	// Write local artifacts and verify files exist.
	written, err := store.WriteLocalArtifacts()
	if err != nil {
		t.Fatal(err)
	}
	if len(written) == 0 {
		t.Fatal("expected written rulesets")
	}
	if _, err := os.Stat(filepath.Join(tmp, "flclash-bridge.js")); err != nil {
		t.Fatalf("missing bridge script: %v", err)
	}
	if _, err := os.Stat(filepath.Join(tmp, "rules.json")); err != nil {
		t.Fatalf("missing rules.json: %v", err)
	}
}

func TestRuleMutationsStageUntilWriteLocalArtifacts(t *testing.T) {
	tmp := t.TempDir()
	store := NewRuleStore(tmp, "", "", false)

	r1 := store.AddAppRule(AppRule{
		DisplayName: "Gemini",
		MatchMode:   MatchProcessPathWildcard,
		Content:     `C:\Users\alice\AppData\Local\Google\Gemini\*`,
		Target:      "DIRECT",
		Enabled:     true,
	})
	batch := store.AddAppRules([]AppRule{
		{
			DisplayName: "Edge",
			MatchMode:   MatchProcessName,
			Content:     "msedge.exe",
			Target:      "DIRECT",
			Enabled:     true,
		},
		{
			DisplayName: "TempTool",
			MatchMode:   MatchProcessPath,
			Content:     `C:\Users\alice\Desktop\temp.exe`,
			Target:      "REJECT",
			Enabled:     true,
		},
	})
	g1 := store.AddGeneralRule(GeneralRule{
		Action:  ActionDomainSuffix,
		Content: "example.com",
		Target:  "DIRECT",
		Enabled: true,
		Note:    "stage-test",
	})

	if !store.ToggleAppRule(r1.ID) {
		t.Fatal("expected toggle to succeed")
	}
	if !store.DeleteAppRule(batch[1].ID) {
		t.Fatal("expected delete to succeed")
	}
	if !store.Snapshot().HasUnsavedChanges {
		t.Fatal("expected hasUnsavedChanges to be true before apply/write")
	}
	if _, err := os.Stat(filepath.Join(tmp, "rules.json")); err == nil {
		t.Fatal("expected rules.json not to be written before WriteLocalArtifacts")
	}

	if _, err := store.WriteLocalArtifacts(); err != nil {
		t.Fatal(err)
	}

	reloaded := NewRuleStore(tmp, "", "", false)
	cfg := reloaded.Config()
	if len(cfg.AppRules) != 2 {
		t.Fatalf("expected 2 persisted app rules after write, got %d", len(cfg.AppRules))
	}
	if cfg.AppRules[0].ID != r1.ID || cfg.AppRules[0].Enabled {
		t.Fatalf("expected r1 disabled and persisted, got %+v", cfg.AppRules[0])
	}
	if cfg.AppRules[1].ID != batch[0].ID || !cfg.AppRules[1].Enabled {
		t.Fatalf("expected batch[0] enabled and persisted, got %+v", cfg.AppRules[1])
	}
	if len(cfg.GeneralRules) != 1 || cfg.GeneralRules[0].ID != g1.ID {
		t.Fatalf("expected persisted general rule %s, got %+v", g1.ID, cfg.GeneralRules)
	}
}

func TestCorruptRulesJSONIsBackedUpNotOverwritten(t *testing.T) {
	tmp := t.TempDir()
	rulesPath := filepath.Join(tmp, "rules.json")
	if err := os.WriteFile(rulesPath, []byte("{not-valid-json"), 0o600); err != nil {
		t.Fatal(err)
	}

	store := NewRuleStore(tmp, "", "", false)
	snap := store.Snapshot()
	if !snap.StatusIsError {
		t.Fatal("expected status error when rules.json is corrupt")
	}
	entries, err := os.ReadDir(tmp)
	if err != nil {
		t.Fatal(err)
	}
	foundBackup := false
	for _, e := range entries {
		if len(e.Name()) > len("rules.json.corrupt.") && e.Name()[:len("rules.json.corrupt.")] == "rules.json.corrupt." {
			foundBackup = true
			break
		}
	}
	if !foundBackup {
		t.Fatal("expected corrupt backup file to be created")
	}
	data, err := os.ReadFile(rulesPath)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "{not-valid-json" {
		t.Fatalf("expected original corrupt rules.json not to be overwritten on load, got %q", string(data))
	}
}
