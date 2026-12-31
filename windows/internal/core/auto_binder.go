package core

import (
	"crypto/rand"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

const (
	BridgeScriptID        int64 = 900_001_000_001
	BridgeScriptLabel           = "FlClashRuleManager"
	FlutterConfigKey            = "flutter.config"
	DefaultControllerBind       = "127.0.0.1:9090"
)

type FlClashControllerSettings struct {
	ControllerURL string `json:"controllerURL"`
	Secret        string `json:"secret"`
	WasModified   bool   `json:"wasModified"`
}

type AutoBindResult struct {
	BackupPath                  string `json:"backupPath"`
	PrefsBackupPath             string `json:"prefsBackupPath,omitempty"`
	ScriptPath                  string `json:"scriptPath"`
	BoundProfileCount           int    `json:"boundProfileCount"`
	ControllerURL               string `json:"controllerURL"`
	Secret                      string `json:"secret"`
	ControllerWasAutoConfigured bool   `json:"controllerWasAutoConfigured"`
	FlClashExePath              string `json:"flClashExePath"`
	PreviousPIDs                []int  `json:"previousPIDs"`
}

type UnbindResult struct {
	BackupPath          string `json:"backupPath"`
	UnboundProfileCount int    `json:"unboundProfileCount"`
	FlClashExePath      string `json:"flClashExePath"`
	PreviousPIDs        []int  `json:"previousPIDs"`
}

func NormalizeControllerURL(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return ""
	}
	lower := strings.ToLower(trimmed)
	if strings.HasPrefix(lower, "http://") || strings.HasPrefix(lower, "https://") {
		return strings.TrimRight(trimmed, "/")
	}
	if strings.HasPrefix(trimmed, ":") {
		return "http://127.0.0.1" + trimmed
	}
	if strings.HasPrefix(trimmed, "0.0.0.0:") {
		return "http://127.0.0.1:" + strings.TrimPrefix(trimmed, "0.0.0.0:")
	}
	if strings.HasPrefix(trimmed, "[::]:") {
		return "http://127.0.0.1:" + strings.TrimPrefix(trimmed, "[::]:")
	}
	return "http://" + strings.TrimRight(trimmed, "/")
}

func GenerateSecret(length int) string {
	if length <= 0 {
		length = 32
	}
	const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	buf := make([]byte, length)
	if _, err := rand.Read(buf); err != nil {
		// Fallback should practically never happen on modern OSes.
		return fmt.Sprintf("%d", time.Now().UnixNano())
	}
	out := make([]byte, length)
	for i, b := range buf {
		out[i] = alphabet[int(b)%len(alphabet)]
	}
	return string(out)
}

func PatchFlutterConfigJSON(rawJSON string, defaultController string, secretGen func() string) (string, FlClashControllerSettings, error) {
	if defaultController == "" {
		defaultController = DefaultControllerBind
	}
	if secretGen == nil {
		secretGen = func() string { return GenerateSecret(32) }
	}
	var root map[string]any
	if err := json.Unmarshal([]byte(rawJSON), &root); err != nil || root == nil {
		return "", FlClashControllerSettings{}, fmt.Errorf("flutter.config 不是有效 JSON 对象")
	}

	patch, _ := root["patchClashConfig"].(map[string]any)
	if patch == nil {
		patch = map[string]any{}
	}

	modified := false
	controller := ""
	if s, ok := patch["external-controller"].(string); ok {
		controller = strings.TrimSpace(s)
	}
	if controller == "" {
		controller = defaultController
		patch["external-controller"] = controller
		modified = true
	}

	secret := ""
	if s, ok := patch["secret"].(string); ok {
		secret = strings.TrimSpace(s)
	}
	if secret == "" {
		secret = secretGen()
		patch["secret"] = secret
		modified = true
	}

	root["patchClashConfig"] = patch

	updatedJSON := rawJSON
	if modified {
		encoded, err := json.Marshal(root)
		if err != nil {
			return "", FlClashControllerSettings{}, fmt.Errorf("无法重新编码 flutter.config: %w", err)
		}
		updatedJSON = string(encoded)
	}

	return updatedJSON, FlClashControllerSettings{
		ControllerURL: NormalizeControllerURL(controller),
		Secret:        secret,
		WasModified:   modified,
	}, nil
}

// ReadFlClashControllerSettings reads shared_preferences.json (Windows/Linux FlClash AtomicFilePreferencesStore format).
func ReadFlClashControllerSettings(flClashDir string) *FlClashControllerSettings {
	if flClashDir == "" {
		flClashDir = DefaultFlClashDataDir()
	}
	prefsPath := filepath.Join(flClashDir, "shared_preferences.json")
	data, err := os.ReadFile(prefsPath)
	if err != nil {
		return nil
	}
	var prefs map[string]any
	if err := json.Unmarshal(data, &prefs); err != nil || prefs == nil {
		return nil
	}
	raw, ok := prefs[FlutterConfigKey].(string)
	if !ok || raw == "" {
		return nil
	}
	var root map[string]any
	if err := json.Unmarshal([]byte(raw), &root); err != nil || root == nil {
		return nil
	}
	patch, ok := root["patchClashConfig"].(map[string]any)
	if !ok || patch == nil {
		return nil
	}
	rawCtrl, _ := patch["external-controller"].(string)
	rawSecret, _ := patch["secret"].(string)
	normURL := NormalizeControllerURL(rawCtrl)
	if normURL == "" {
		return nil
	}
	return &FlClashControllerSettings{
		ControllerURL: normURL,
		Secret:        strings.TrimSpace(rawSecret),
		WasModified:   false,
	}
}

func ensureFlClashControllerEnabled(flClashDir string) (FlClashControllerSettings, []byte, bool, error) {
	prefsPath := filepath.Join(flClashDir, "shared_preferences.json")
	origData, err := os.ReadFile(prefsPath)
	if err != nil {
		return FlClashControllerSettings{}, nil, false, fmt.Errorf("未找到 FlClash 偏好配置 (%s)，请先打开一次 FlClash", prefsPath)
	}
	var prefs map[string]any
	if err := json.Unmarshal(origData, &prefs); err != nil || prefs == nil {
		return FlClashControllerSettings{}, origData, true, fmt.Errorf("FlClash shared_preferences.json 格式无法解析")
	}
	raw, ok := prefs[FlutterConfigKey].(string)
	if !ok || raw == "" {
		return FlClashControllerSettings{}, origData, true, fmt.Errorf("未找到 flutter.config，请先打开一次 FlClash")
	}
	updated, settings, err := PatchFlutterConfigJSON(raw, DefaultControllerBind, nil)
	if err != nil {
		return FlClashControllerSettings{}, origData, true, err
	}
	if settings.WasModified {
		prefs[FlutterConfigKey] = updated
		encoded, err := json.Marshal(prefs)
		if err != nil {
			return FlClashControllerSettings{}, origData, true, err
		}
		if err := atomicWriteFile(prefsPath, encoded, 0o600); err != nil {
			return FlClashControllerSettings{}, origData, true, fmt.Errorf("写入 shared_preferences.json 失败: %w", err)
		}
	}
	return settings, origData, true, nil
}

// MARK: - Resolved `rule-providers` Paths

func ResolvedFrmProviderPaths(flClashDir string) map[string]string {
	if flClashDir == "" {
		flClashDir = DefaultFlClashDataDir()
	}
	data, err := os.ReadFile(filepath.Join(flClashDir, "config.yaml"))
	if err != nil {
		return map[string]string{}
	}
	return ParseFrmProviderPaths(string(data))
}

func ParseFrmProviderPaths(content string) map[string]string {
	result := map[string]string{}
	inRuleProviders := false
	currentID := ""

	lines := strings.Split(content, "\n")
	for _, rawLine := range lines {
		line := strings.ReplaceAll(rawLine, "\r", "")
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		leadingSpaces := 0
		for _, ch := range line {
			if ch == ' ' {
				leadingSpaces++
			} else {
				break
			}
		}
		if leadingSpaces == 0 {
			inRuleProviders = (trimmed == "rule-providers:")
			currentID = ""
			continue
		}
		if !inRuleProviders {
			continue
		}
		if leadingSpaces == 2 && strings.HasSuffix(trimmed, ":") {
			key := unquoteYAML(strings.TrimSpace(strings.TrimSuffix(trimmed, ":")))
			if strings.HasPrefix(key, "frm-") {
				currentID = key
			} else {
				currentID = ""
			}
			continue
		}
		if leadingSpaces >= 4 && currentID != "" && strings.HasPrefix(trimmed, "path:") {
			rawVal := strings.TrimSpace(strings.TrimPrefix(trimmed, "path:"))
			cleaned := unquoteYAML(rawVal)
			if cleaned != "" {
				result[currentID] = cleaned
			}
		}
	}
	return result
}

func unquoteYAML(value string) string {
	if len(value) >= 2 && strings.HasPrefix(value, "\"") && strings.HasSuffix(value, "\"") {
		inner := value[1 : len(value)-1]
		inner = strings.ReplaceAll(inner, `\"`, `"`)
		inner = strings.ReplaceAll(inner, `\\`, `\`)
		return inner
	}
	if len(value) >= 2 && strings.HasPrefix(value, "'") && strings.HasSuffix(value, "'") {
		inner := value[1 : len(value)-1]
		return strings.ReplaceAll(inner, "''", "'")
	}
	return value
}

// MARK: - SQLite Schema Probing & Operations

func openSQLite(dbPath string) (*sql.DB, error) {
	// Use _pragma=busy_timeout(5000) for resilience.
	dsn := dbPath + "?_pragma=busy_timeout(5000)"
	return sql.Open("sqlite", dsn)
}

func tableColumns(dbPath, table string) (map[string]bool, error) {
	db, err := openSQLite(dbPath)
	if err != nil {
		return nil, err
	}
	defer db.Close()

	rows, err := db.Query(fmt.Sprintf("PRAGMA table_info(%s);", table))
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	cols := map[string]bool{}
	for rows.Next() {
		var cid int
		var name, ctype string
		var notnull int
		var dfltValue sql.NullString
		var pk int
		if err := rows.Scan(&cid, &name, &ctype, &notnull, &dfltValue, &pk); err != nil {
			return nil, err
		}
		cols[name] = true
	}
	return cols, rows.Err()
}

func ProbeProfilesTableColumns(dbPath string) (map[string]bool, error) {
	return tableColumns(dbPath, "profiles")
}

func ProbeScriptsTableColumns(dbPath string) (map[string]bool, error) {
	return tableColumns(dbPath, "scripts")
}

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(dst)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	if err := out.Sync(); err != nil {
		out.Close()
		return err
	}
	return out.Close()
}

func checkpointSQLiteWAL(dbPath string) {
	db, err := openSQLite(dbPath)
	if err != nil {
		return
	}
	defer db.Close()
	_, _ = db.Exec("PRAGMA wal_checkpoint(TRUNCATE);")
}

func backupDatabaseFiles(dbPath, backupPath string) error {
	checkpointSQLiteWAL(dbPath)
	if err := copyFile(dbPath, backupPath); err != nil {
		return err
	}
	for _, suffix := range []string{"-wal", "-shm"} {
		src := dbPath + suffix
		if info, err := os.Stat(src); err == nil && info.Size() > 0 {
			_ = copyFile(src, backupPath+suffix)
		}
	}
	return nil
}

func restoreDatabase(backupPath, dbPath string) {
	// Always clear stale WAL/SHM files so SQLite never replays mismatched frames onto the restored DB.
	_ = os.Remove(dbPath + "-wal")
	_ = os.Remove(dbPath + "-shm")

	tmp := filepath.Join(filepath.Dir(dbPath), ".database.sqlite.restore.tmp")
	_ = os.Remove(tmp)
	if err := copyFile(backupPath, tmp); err != nil {
		_ = os.Remove(tmp)
		return
	}
	_ = os.Remove(dbPath)
	if err := os.Rename(tmp, dbPath); err != nil {
		_ = os.Remove(tmp)
		return
	}
	for _, suffix := range []string{"-wal", "-shm"} {
		bakSide := backupPath + suffix
		if info, err := os.Stat(bakSide); err == nil && info.Size() > 0 {
			_ = copyFile(bakSide, dbPath+suffix)
		}
	}
}

func atomicWriteFile(path string, data []byte, perm os.FileMode) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, perm); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		// On Windows os.Rename fails if target exists in some older cases; try remove+rename.
		_ = os.Remove(path)
		if err2 := os.Rename(tmp, path); err2 != nil {
			_ = os.Remove(tmp)
			return err2
		}
	}
	return nil
}

// MARK: - One-Click Auto Bind & Unbind

func BindBridgeScript(flClashDir, flClashExeOverride, bridgeScriptContent string, relaunch bool) (*AutoBindResult, error) {
	return bindBridgeScriptWithHooks(flClashDir, flClashExeOverride, bridgeScriptContent, relaunch, defaultBinderHooks{})
}

func UnbindFromFlClash(flClashDir, flClashExeOverride string, relaunch bool) (*UnbindResult, error) {
	return unbindFromFlClashWithHooks(flClashDir, flClashExeOverride, relaunch, defaultBinderHooks{})
}

type binderHooks interface {
	locateFlClashExe(override string) (string, error)
	currentFlClashPIDs() []int
	isFlClashCoreRunning() bool
	quitFlClashStrictly() error
	relaunchFlClash(exePath string) error
}

type defaultBinderHooks struct{}

func (defaultBinderHooks) locateFlClashExe(override string) (string, error) {
	return LocateFlClashExe(override)
}
func (defaultBinderHooks) currentFlClashPIDs() []int      { return CurrentFlClashPIDs() }
func (defaultBinderHooks) isFlClashCoreRunning() bool     { return IsFlClashCoreRunning() }
func (defaultBinderHooks) quitFlClashStrictly() error     { return QuitFlClashStrictly() }
func (defaultBinderHooks) relaunchFlClash(p string) error { return RelaunchFlClash(p) }

func bindBridgeScriptWithHooks(flClashDir, flClashExeOverride, bridgeScriptContent string, relaunch bool, hooks binderHooks) (*AutoBindResult, error) {
	if flClashDir == "" {
		flClashDir = DefaultFlClashDataDir()
	}
	dbPath := filepath.Join(flClashDir, "database.sqlite")
	scriptsDir := filepath.Join(flClashDir, "scripts")
	scriptPath := filepath.Join(scriptsDir, fmt.Sprintf("%d.js", BridgeScriptID))

	if _, err := os.Stat(flClashDir); err != nil {
		return nil, fmt.Errorf("未找到 FlClash 数据目录：%s", flClashDir)
	}
	if _, err := os.Stat(dbPath); err != nil {
		return nil, fmt.Errorf("未找到 FlClash 数据库：%s", dbPath)
	}
	exePath, err := hooks.locateFlClashExe(flClashExeOverride)
	if err != nil {
		return nil, err
	}

	// Probe schema BEFORE quitting FlClash so unsupported versions fail fast with zero disruption.
	profileCols, err := ProbeProfilesTableColumns(dbPath)
	if err != nil {
		return nil, fmt.Errorf("读取 FlClash 数据库表结构失败：%w", err)
	}
	if !profileCols["script_id"] {
		return nil, fmt.Errorf("当前 FlClash 数据库结构不受自动绑定支持（profiles 表缺少 script_id 列）")
	}
	hasExtendType := profileCols["extend_type"]
	hasTrustInbounds := profileCols["trust_inbounds"]

	scriptCols, err := ProbeScriptsTableColumns(dbPath)
	if err != nil {
		return nil, fmt.Errorf("读取 scripts 表结构失败：%w", err)
	}
	required := []string{"id", "label", "last_update_time", "url", "order"}
	var missing []string
	for _, col := range required {
		if !scriptCols[col] {
			missing = append(missing, col)
		}
	}
	if len(missing) > 0 {
		sort.Strings(missing)
		return nil, fmt.Errorf("当前 FlClash 数据库结构不受自动绑定支持（scripts 表缺少必需列：%s）", strings.Join(missing, ", "))
	}

	oldPIDs := hooks.currentFlClashPIDs()
	wasRunning := len(oldPIDs) > 0 || hooks.isFlClashCoreRunning()
	if err := hooks.quitFlClashStrictly(); err != nil {
		return nil, err
	}

	stamp := time.Now().Format("20060102-150405")
	backupPath := filepath.Join(flClashDir, "database.sqlite.bak."+stamp)
	if err := backupDatabaseFiles(dbPath, backupPath); err != nil {
		return nil, fmt.Errorf("备份 FlClash 数据库失败：%w", err)
	}

	prefsPath := filepath.Join(flClashDir, "shared_preferences.json")
	prefsBackupPath := ""
	if _, err := os.Stat(prefsPath); err == nil {
		bak := filepath.Join(flClashDir, "shared_preferences.json.bak."+stamp)
		if err := copyFile(prefsPath, bak); err == nil {
			prefsBackupPath = bak
		}
	}

	var origPrefsData []byte
	hadOrigPrefs := false
	rollback := func() {
		restoreDatabase(backupPath, dbPath)
		if hadOrigPrefs && len(origPrefsData) > 0 {
			_ = atomicWriteFile(prefsPath, origPrefsData, 0o600)
		}
		if wasRunning && exePath != "" {
			_ = hooks.relaunchFlClash(exePath)
		}
	}

	settings, origData, existed, err := ensureFlClashControllerEnabled(flClashDir)
	origPrefsData = origData
	hadOrigPrefs = existed
	if err != nil {
		rollback()
		return nil, err
	}

	if err := os.MkdirAll(scriptsDir, 0o755); err != nil {
		rollback()
		return nil, err
	}
	if err := atomicWriteFile(scriptPath, []byte(bridgeScriptContent), 0o644); err != nil {
		rollback()
		return nil, err
	}

	boundCount, err := applyBindTransaction(dbPath, hasExtendType, hasTrustInbounds)
	if err != nil {
		rollback()
		return nil, fmt.Errorf("更新 FlClash 数据库失败（已自动回滚）：%w", err)
	}

	if err := verifySQLiteIntegrity(dbPath); err != nil {
		rollback()
		return nil, fmt.Errorf("数据库完整性校验失败（已自动回滚）：%w", err)
	}
	checkpointSQLiteWAL(dbPath)

	if relaunch && exePath != "" {
		_ = hooks.relaunchFlClash(exePath)
	}

	return &AutoBindResult{
		BackupPath:                  backupPath,
		PrefsBackupPath:             prefsBackupPath,
		ScriptPath:                  scriptPath,
		BoundProfileCount:           boundCount,
		ControllerURL:               settings.ControllerURL,
		Secret:                      settings.Secret,
		ControllerWasAutoConfigured: settings.WasModified,
		FlClashExePath:              exePath,
		PreviousPIDs:                oldPIDs,
	}, nil
}

func applyBindTransaction(dbPath string, hasExtendType, hasTrustInbounds bool) (int, error) {
	db, err := openSQLite(dbPath)
	if err != nil {
		return 0, err
	}
	defer db.Close()

	tx, err := db.Begin()
	if err != nil {
		return 0, err
	}
	nowMs := time.Now().UnixMilli()
	if _, err := tx.Exec(
		`INSERT OR REPLACE INTO scripts (id, label, last_update_time, url, "order") VALUES (?, ?, ?, NULL, 0);`,
		BridgeScriptID, BridgeScriptLabel, nowMs,
	); err != nil {
		_ = tx.Rollback()
		return 0, err
	}

	var sets []string
	if hasExtendType {
		sets = append(sets, "extend_type = 'script'")
	}
	sets = append(sets, fmt.Sprintf("script_id = %d", BridgeScriptID))
	if hasTrustInbounds {
		sets = append(sets, "trust_inbounds = 1")
	}
	updateSQL := fmt.Sprintf(
		"UPDATE profiles SET %s WHERE script_id IS NULL OR script_id = %d;",
		strings.Join(sets, ", "), BridgeScriptID,
	)
	if _, err := tx.Exec(updateSQL); err != nil {
		_ = tx.Rollback()
		return 0, err
	}

	var count int
	if err := tx.QueryRow("SELECT COUNT(*) FROM profiles WHERE script_id = ?;", BridgeScriptID).Scan(&count); err != nil {
		_ = tx.Rollback()
		return 0, err
	}
	if err := tx.Commit(); err != nil {
		return 0, err
	}
	return count, nil
}

func unbindFromFlClashWithHooks(flClashDir, flClashExeOverride string, relaunch bool, hooks binderHooks) (*UnbindResult, error) {
	if flClashDir == "" {
		flClashDir = DefaultFlClashDataDir()
	}
	dbPath := filepath.Join(flClashDir, "database.sqlite")
	scriptPath := filepath.Join(flClashDir, "scripts", fmt.Sprintf("%d.js", BridgeScriptID))

	if _, err := os.Stat(dbPath); err != nil {
		return nil, fmt.Errorf("未找到 FlClash 数据库：%s", dbPath)
	}
	exePath, err := hooks.locateFlClashExe(flClashExeOverride)
	if err != nil {
		return nil, err
	}

	profileCols, err := ProbeProfilesTableColumns(dbPath)
	if err != nil {
		return nil, err
	}
	if !profileCols["script_id"] {
		return nil, fmt.Errorf("当前 FlClash 数据库结构不受自动解绑支持（profiles 表缺少 script_id 列）")
	}
	hasExtendType := profileCols["extend_type"]

	scriptCols, err := ProbeScriptsTableColumns(dbPath)
	if err != nil {
		return nil, err
	}
	if !scriptCols["id"] {
		return nil, fmt.Errorf("当前 FlClash 数据库结构不受自动解绑支持（scripts 表缺少 id 列）")
	}

	oldPIDs := hooks.currentFlClashPIDs()
	wasRunning := len(oldPIDs) > 0 || hooks.isFlClashCoreRunning()
	if err := hooks.quitFlClashStrictly(); err != nil {
		return nil, err
	}

	stamp := time.Now().Format("20060102-150405")
	backupPath := filepath.Join(flClashDir, "database.sqlite.bak.unbind-"+stamp)
	if err := backupDatabaseFiles(dbPath, backupPath); err != nil {
		return nil, fmt.Errorf("备份 FlClash 数据库失败：%w", err)
	}

	rollback := func() {
		restoreDatabase(backupPath, dbPath)
		if wasRunning && exePath != "" {
			_ = hooks.relaunchFlClash(exePath)
		}
	}

	unboundCount, err := applyUnbindTransaction(dbPath, hasExtendType)
	if err != nil {
		rollback()
		return nil, fmt.Errorf("更新 FlClash 数据库失败（已自动回滚）：%w", err)
	}

	if err := verifySQLiteIntegrity(dbPath); err != nil {
		rollback()
		return nil, fmt.Errorf("数据库完整性校验失败（已自动回滚）：%w", err)
	}
	checkpointSQLiteWAL(dbPath)

	_ = os.Remove(scriptPath)
	if relaunch && exePath != "" {
		_ = hooks.relaunchFlClash(exePath)
	}

	return &UnbindResult{
		BackupPath:          backupPath,
		UnboundProfileCount: unboundCount,
		FlClashExePath:      exePath,
		PreviousPIDs:        oldPIDs,
	}, nil
}

func applyUnbindTransaction(dbPath string, hasExtendType bool) (int, error) {
	db, err := openSQLite(dbPath)
	if err != nil {
		return 0, err
	}
	defer db.Close()

	tx, err := db.Begin()
	if err != nil {
		return 0, err
	}
	var count int
	if err := tx.QueryRow("SELECT COUNT(*) FROM profiles WHERE script_id = ?;", BridgeScriptID).Scan(&count); err != nil {
		_ = tx.Rollback()
		return 0, err
	}
	updateSQL := fmt.Sprintf("UPDATE profiles SET script_id = NULL WHERE script_id = %d;", BridgeScriptID)
	if hasExtendType {
		updateSQL = fmt.Sprintf("UPDATE profiles SET extend_type = 'standard', script_id = NULL WHERE script_id = %d;", BridgeScriptID)
	}
	if _, err := tx.Exec(updateSQL); err != nil {
		_ = tx.Rollback()
		return 0, err
	}
	if _, err := tx.Exec("DELETE FROM scripts WHERE id = ?;", BridgeScriptID); err != nil {
		_ = tx.Rollback()
		return 0, err
	}
	if err := tx.Commit(); err != nil {
		return 0, err
	}
	return count, nil
}

func verifySQLiteIntegrity(dbPath string) error {
	db, err := openSQLite(dbPath)
	if err != nil {
		return err
	}
	defer db.Close()
	var result string
	if err := db.QueryRow("PRAGMA integrity_check;").Scan(&result); err != nil {
		return err
	}
	if !strings.EqualFold(strings.TrimSpace(result), "ok") {
		return fmt.Errorf("%s", result)
	}
	return nil
}
