package core

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
)

type deletedRuleRecord struct {
	isApp bool
	app   AppRule
	gen   GeneralRule
	index int
}

type RuleStoreSnapshot struct {
	Config                PersistedConfig       `json:"config"`
	InstalledApps         []InstalledApp        `json:"installedApps"`
	RunningProcesses      []RunningProcessEntry `json:"runningProcesses"`
	AvailableProxyGroups  []string              `json:"availableProxyGroups"`
	AvailableNodes        []string              `json:"availableNodes"`
	AllTargets            []string              `json:"allTargets"`
	MountedProviders      []RuleProviderInfo    `json:"mountedProviders"`
	MountedSlotCount      int                   `json:"mountedSlotCount"`
	OverflowSingleNodes   []string              `json:"overflowSingleNodeTargets"`
	UnmountedRuleTargets  []string              `json:"unmountedRuleTargets"`
	ConflictingAppRuleIDs []string              `json:"conflictingAppRuleIds"`
	IsControllerConnected bool                  `json:"isControllerConnected"`
	ControllerVersion     string                `json:"controllerVersion"`
	Connections           []ClashConnection     `json:"connections"`
	HasUnsavedChanges     bool                  `json:"hasUnsavedChanges"`
	IsApplying            bool                  `json:"isApplying"`
	IsBinding             bool                  `json:"isBinding"`
	IsRefreshing          bool                  `json:"isRefreshingController"`
	StatusMessage         string                `json:"statusMessage"`
	StatusIsError         bool                  `json:"statusIsError"`
	CanUndoDelete         bool                  `json:"canUndoDelete"`
	DataDirectory         string                `json:"dataDirectory"`
	FlClashDataDirectory  string                `json:"flClashDataDirectory"`
	RulesFilePath         string                `json:"rulesFilePath"`
	RulesetsDirectory     string                `json:"rulesetsDirectory"`
	BridgeScriptPath      string                `json:"bridgeScriptPath"`
}

type ArtifactsPreview struct {
	BridgeScriptPath string            `json:"bridgeScriptPath"`
	BridgeScript     string            `json:"bridgeScript"`
	Rulesets         map[string]string `json:"rulesets"`
}

type RuleStore struct {
	mu sync.RWMutex

	dataDir            string
	flClashDir         string
	flClashExeOverride string
	rulesFilePath      string
	rulesetsDir        string
	bridgeScriptPath   string
	enableIntegration  bool

	config                PersistedConfig
	installedApps         []InstalledApp
	runningProcesses      []RunningProcessEntry
	availableProxyGroups  []string
	availableNodes        []string
	mountedProviders      []RuleProviderInfo
	mountedSlotCount      int
	overflowSingleNodes   []string
	unmountedRuleTargets  []string
	isControllerConnected bool
	controllerVersion     string
	connections           []ClashConnection
	hasUnsavedChanges     bool
	isApplying            bool
	isBinding             bool
	isRefreshing          bool
	statusMessage         string
	statusIsError         bool

	lastAppliedAppRules     []AppRule
	lastAppliedGeneralRules []GeneralRule
	lastDeleted             *deletedRuleRecord
}

func NewRuleStore(dataDir, flClashDir, flClashExeOverride string, enableIntegration bool) *RuleStore {
	if dataDir == "" {
		dataDir = DefaultDataDir()
	}
	if flClashDir == "" && enableIntegration {
		flClashDir = DefaultFlClashDataDir()
	}
	s := &RuleStore{
		dataDir:              dataDir,
		flClashDir:           flClashDir,
		flClashExeOverride:   flClashExeOverride,
		rulesFilePath:        filepath.Join(dataDir, "rules.json"),
		rulesetsDir:          filepath.Join(dataDir, "rulesets"),
		bridgeScriptPath:     filepath.Join(dataDir, "flclash-bridge.js"),
		enableIntegration:    enableIntegration,
		config:               DefaultPersistedConfig(),
		installedApps:        []InstalledApp{},
		runningProcesses:     []RunningProcessEntry{},
		availableProxyGroups: []string{},
		availableNodes:       []string{},
		mountedProviders:     []RuleProviderInfo{},
		overflowSingleNodes:  []string{},
		unmountedRuleTargets: []string{},
		connections:          []ClashConnection{},
	}

	s.ensureDirs()
	loadFailed := s.loadConfigLocked()
	if enableIntegration && !loadFailed {
		s.autoFillControllerLocked()
	}
	s.syncBucketOrderLocked()
	if enableIntegration && !loadFailed {
		_, _ = s.WriteLocalArtifacts()
		go s.RefreshInstalledApps()
	} else if enableIntegration {
		go s.RefreshInstalledApps()
	}
	return s
}

func (s *RuleStore) DataDirectory() string { return s.dataDir }

func (s *RuleStore) FlClashDataDirectory() string { return s.flClashDir }

func (s *RuleStore) ensureDirs() {
	_ = os.MkdirAll(s.dataDir, 0o755)
	_ = os.MkdirAll(s.rulesetsDir, 0o755)
}

func (s *RuleStore) loadConfigLocked() bool {
	data, err := os.ReadFile(s.rulesFilePath)
	if err != nil {
		return false
	}
	var decoded PersistedConfig
	if err := json.Unmarshal(data, &decoded); err != nil {
		backupPath := fmt.Sprintf("%s.corrupt.%s", s.rulesFilePath, time.Now().Format("20060102-150405"))
		_ = atomicWriteFile(backupPath, data, 0o600)
		s.setStatusLocked(fmt.Sprintf("读取规则配置失败，已备份损坏文件至 %s：%s", filepath.Base(backupPath), err.Error()), true)
		return true
	}
	decoded.Normalize()
	s.config = decoded
	s.lastAppliedAppRules = append([]AppRule{}, decoded.AppRules...)
	s.lastAppliedGeneralRules = append([]GeneralRule{}, decoded.GeneralRules...)
	s.hasUnsavedChanges = false
	return false
}

func (s *RuleStore) saveConfigLocked() error {
	s.ensureDirs()
	s.config.Normalize()
	data, err := json.MarshalIndent(s.config, "", "  ")
	if err != nil {
		return err
	}
	return atomicWriteFile(s.rulesFilePath, data, 0o600)
}

func (s *RuleStore) SaveConfig() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.saveConfigLocked()
}

func (s *RuleStore) Config() PersistedConfig {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.config.Clone()
}

func (s *RuleStore) Snapshot() RuleStoreSnapshot {
	s.mu.RLock()
	defer s.mu.RUnlock()
	conflicts := s.conflictingAppRuleIDsLocked()
	if conflicts == nil {
		conflicts = []string{}
	}
	return RuleStoreSnapshot{
		Config:                s.config.Clone(),
		InstalledApps:         append([]InstalledApp{}, s.installedApps...),
		RunningProcesses:      append([]RunningProcessEntry{}, s.runningProcesses...),
		AvailableProxyGroups:  append([]string{}, s.availableProxyGroups...),
		AvailableNodes:        append([]string{}, s.availableNodes...),
		AllTargets:            s.allTargetsLocked(),
		MountedProviders:      append([]RuleProviderInfo{}, s.mountedProviders...),
		MountedSlotCount:      s.mountedSlotCount,
		OverflowSingleNodes:   append([]string{}, s.overflowSingleNodes...),
		UnmountedRuleTargets:  append([]string{}, s.unmountedRuleTargets...),
		ConflictingAppRuleIDs: conflicts,
		IsControllerConnected: s.isControllerConnected,
		ControllerVersion:     s.controllerVersion,
		Connections:           append([]ClashConnection{}, s.connections...),
		HasUnsavedChanges:     s.hasUnsavedChanges,
		IsApplying:            s.isApplying,
		IsBinding:             s.isBinding,
		IsRefreshing:          s.isRefreshing,
		StatusMessage:         s.statusMessage,
		StatusIsError:         s.statusIsError,
		CanUndoDelete:         s.lastDeleted != nil,
		DataDirectory:         s.dataDir,
		FlClashDataDirectory:  s.flClashDir,
		RulesFilePath:         s.rulesFilePath,
		RulesetsDirectory:     s.rulesetsDir,
		BridgeScriptPath:      s.bridgeScriptPath,
	}
}

func (s *RuleStore) ExportConfigData(includeSecret bool) ([]byte, error) {
	s.mu.RLock()
	copyCfg := s.config.Clone()
	s.mu.RUnlock()
	if !includeSecret {
		copyCfg.ControllerSecret = ""
	}
	copyCfg.Normalize()
	return json.MarshalIndent(copyCfg, "", "  ")
}

func (s *RuleStore) ImportConfig(data []byte) error {
	var decoded PersistedConfig
	if err := json.Unmarshal(data, &decoded); err != nil {
		return fmt.Errorf("无法解析导入的 JSON 配置：%w", err)
	}
	decoded.Normalize()

	s.mu.Lock()
	defer s.mu.Unlock()
	if strings.TrimSpace(decoded.ControllerSecret) == "" {
		decoded.ControllerSecret = s.config.ControllerSecret
	}
	if strings.TrimSpace(decoded.ControllerURL) == "" {
		decoded.ControllerURL = s.config.ControllerURL
	}
	s.config = decoded
	s.syncBucketOrderLocked()
	s.markDirtyLocked()
	s.setStatusLocked("已导入备份配置（已保留本机控制器连接设置），点击「应用并热更新」使其生效", false)
	return nil
}

// MARK: - Targets, Buckets & Slots

func containsStr(slice []string, target string) bool {
	for _, s := range slice {
		if s == target {
			return true
		}
	}
	return false
}

func (s *RuleStore) isSingleNodeTargetLocked(target string) bool {
	trimmed := strings.TrimSpace(target)
	if trimmed == "" {
		return false
	}
	if containsStr(DefaultBuiltInTargets, strings.ToUpper(trimmed)) {
		return false
	}
	if IsInternalSlotGroup(trimmed) {
		return false
	}
	if containsStr(s.availableProxyGroups, trimmed) {
		return false
	}
	return containsStr(s.availableNodes, trimmed)
}

func (s *RuleStore) allTargetsLocked() []string {
	result := []string{}
	seen := map[string]bool{}
	appendUnique := func(target string) {
		trimmed := strings.TrimSpace(target)
		if trimmed == "" || IsInternalSlotGroup(trimmed) || s.isSingleNodeTargetLocked(trimmed) || seen[trimmed] {
			return
		}
		seen[trimmed] = true
		result = append(result, trimmed)
	}
	for _, t := range s.config.BucketOrder {
		appendUnique(t)
	}
	for _, t := range DefaultBuiltInTargets {
		appendUnique(t)
	}
	for _, t := range s.availableProxyGroups {
		appendUnique(t)
	}
	for _, r := range s.config.AppRules {
		if !s.isSingleNodeTargetLocked(r.Target) {
			appendUnique(r.Target)
		}
	}
	for _, r := range s.config.GeneralRules {
		if !s.isSingleNodeTargetLocked(r.Target) {
			appendUnique(r.Target)
		}
	}
	return result
}

func (s *RuleStore) syncBucketOrderLocked() {
	merged := s.allTargetsLocked()
	s.config.BucketOrder = merged
}

func (s *RuleStore) activeSingleNodeTargetsLocked() []string {
	seen := map[string]bool{}
	var result []string
	record := func(target string) {
		trimmed := strings.TrimSpace(target)
		if !s.isSingleNodeTargetLocked(trimmed) || seen[trimmed] {
			return
		}
		seen[trimmed] = true
		result = append(result, trimmed)
	}
	for _, r := range s.config.AppRules {
		if r.Enabled {
			record(r.Target)
		}
	}
	for _, r := range s.config.GeneralRules {
		if r.Enabled {
			record(r.Target)
		}
	}
	sort.Slice(result, func(i, j int) bool { return strings.ToLower(result[i]) < strings.ToLower(result[j]) })
	return result
}

func (s *RuleStore) ActiveSingleNodeTargets() []string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.activeSingleNodeTargetsLocked()
}

func (s *RuleStore) reconcileNodeSlotAssignmentsLocked() map[string]int {
	activeNodes := s.activeSingleNodeTargetsLocked()
	activeSet := map[string]bool{}
	for _, n := range activeNodes {
		activeSet[n] = true
	}
	capacity := s.config.NodeSlotCount
	if s.mountedSlotCount > capacity {
		capacity = s.mountedSlotCount
	}
	if capacity < 1 {
		capacity = 1
	}

	updated := map[string]int{}
	usedSlots := map[int]bool{}
	for node, slot := range s.config.NodeSlotAssignments {
		if !activeSet[node] || slot < 1 || slot > capacity || usedSlots[slot] {
			continue
		}
		updated[node] = slot
		usedSlots[slot] = true
	}
	for _, node := range activeNodes {
		if _, exists := updated[node]; exists {
			continue
		}
		for i := 1; i <= capacity; i++ {
			if !usedSlots[i] {
				updated[node] = i
				usedSlots[i] = true
				break
			}
		}
	}
	s.config.NodeSlotAssignments = updated
	return updated
}

func computeMountedSlotCount(providers []RuleProviderInfo) int {
	maxIdx := 0
	for _, p := range providers {
		if idx, ok := SlotIndexFromProviderID(p.Name); ok && idx > maxIdx {
			maxIdx = idx
		}
	}
	return maxIdx
}

func (s *RuleStore) recomputeUnmountedTargetsLocked() {
	assignments := s.reconcileNodeSlotAssignmentsLocked()
	activeNodes := s.activeSingleNodeTargetsLocked()
	if len(activeNodes) == 0 {
		s.unmountedRuleTargets = []string{}
		s.overflowSingleNodes = []string{}
		return
	}
	if s.mountedSlotCount == 0 {
		mountedIDs := map[string]bool{}
		for _, p := range s.mountedProviders {
			mountedIDs[p.Name] = true
		}
		missing := []string{}
		for _, node := range activeNodes {
			if !mountedIDs[ProviderID(node)] {
				missing = append(missing, node)
			}
		}
		s.unmountedRuleTargets = missing
		s.overflowSingleNodes = []string{}
		return
	}
	overflow := []string{}
	for _, node := range activeNodes {
		slot, ok := assignments[node]
		if !ok || slot > s.mountedSlotCount {
			overflow = append(overflow, node)
		}
	}
	s.overflowSingleNodes = overflow
	s.unmountedRuleTargets = overflow
}

func (s *RuleStore) markDirtyLocked() {
	s.hasUnsavedChanges = true
	s.recomputeUnmountedTargetsLocked()
}

func (s *RuleStore) setStatusLocked(msg string, isError bool) {
	s.statusMessage = msg
	s.statusIsError = isError
}

func (s *RuleStore) SetStatus(msg string, isError bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.setStatusLocked(msg, isError)
}

func (s *RuleStore) MoveBucket(target string, delta int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	idx := -1
	for i, t := range s.config.BucketOrder {
		if t == target {
			idx = i
			break
		}
	}
	if idx < 0 {
		return
	}
	dst := idx + delta
	if dst < 0 || dst >= len(s.config.BucketOrder) {
		return
	}
	s.config.BucketOrder[idx], s.config.BucketOrder[dst] = s.config.BucketOrder[dst], s.config.BucketOrder[idx]
	s.markDirtyLocked()
}

// MARK: - Artifacts Generation

func (s *RuleStore) generatedRulesetBucketsLocked() map[string][]string {
	buckets := map[string][]string{}
	for _, t := range s.allTargetsLocked() {
		buckets[t] = []string{}
	}
	for _, r := range s.config.AppRules {
		if !r.Enabled || s.isSingleNodeTargetLocked(r.Target) {
			continue
		}
		line := ClassicalRuleLineForApp(r)
		if line != "" {
			buckets[r.Target] = append(buckets[r.Target], line)
		}
	}
	for _, r := range s.config.GeneralRules {
		if !r.Enabled || s.isSingleNodeTargetLocked(r.Target) {
			continue
		}
		line := ClassicalRuleLineForGeneral(r)
		if line != "" {
			buckets[r.Target] = append(buckets[r.Target], line)
		}
	}
	return buckets
}

func (s *RuleStore) generatedSlotRulesetsLocked() map[int][]string {
	assignments := s.reconcileNodeSlotAssignmentsLocked()
	capSlot := s.config.NodeSlotCount
	if s.mountedSlotCount > capSlot {
		capSlot = s.mountedSlotCount
	}
	if capSlot < 1 {
		capSlot = 1
	}
	slots := map[int][]string{}
	for i := 1; i <= capSlot; i++ {
		slots[i] = []string{}
	}
	for _, r := range s.config.AppRules {
		if !r.Enabled || !s.isSingleNodeTargetLocked(r.Target) {
			continue
		}
		slot, ok := assignments[strings.TrimSpace(r.Target)]
		if !ok || slot < 1 || slot > capSlot {
			continue
		}
		line := ClassicalRuleLineForApp(r)
		if line != "" {
			slots[slot] = append(slots[slot], line)
		}
	}
	for _, r := range s.config.GeneralRules {
		if !r.Enabled || !s.isSingleNodeTargetLocked(r.Target) {
			continue
		}
		slot, ok := assignments[strings.TrimSpace(r.Target)]
		if !ok || slot < 1 || slot > capSlot {
			continue
		}
		line := ClassicalRuleLineForGeneral(r)
		if line != "" {
			slots[slot] = append(slots[slot], line)
		}
	}
	return slots
}

func (s *RuleStore) PreviewArtifacts() ArtifactsPreview {
	s.mu.Lock()
	defer s.mu.Unlock()
	buckets := s.generatedRulesetBucketsLocked()
	slots := s.generatedSlotRulesetsLocked()
	rulesets := map[string]string{}
	for target, lines := range buckets {
		id := ProviderID(target)
		rulesets[id+".yaml"] = GenerateRulesetYAML(lines)
	}
	for idx, lines := range slots {
		id := SlotProviderID(idx)
		rulesets[id+".yaml"] = GenerateRulesetYAML(lines)
	}
	script := GenerateBridgeScript(s.rulesetsDir, s.allTargetsLocked(), s.config.NodeSlotCount, DefaultProbeSlotCount)
	return ArtifactsPreview{
		BridgeScriptPath: s.bridgeScriptPath,
		BridgeScript:     script,
		Rulesets:         rulesets,
	}
}

func (s *RuleStore) WriteLocalArtifacts() (map[string]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.writeLocalArtifactsLocked()
}

func (s *RuleStore) writeLocalArtifactsLocked() (map[string]string, error) {
	s.ensureDirs()
	_ = s.reconcileNodeSlotAssignmentsLocked()
	if err := s.saveConfigLocked(); err != nil {
		return nil, err
	}

	buckets := s.generatedRulesetBucketsLocked()
	slotBuckets := s.generatedSlotRulesetsLocked()
	resolved := map[string]string{}
	if s.enableIntegration {
		resolved = ResolvedFrmProviderPaths(s.flClashDir)
	}
	written := map[string]string{}

	writeOne := func(id string, lines []string) error {
		yamlText := GenerateRulesetYAML(lines)
		path := filepath.Join(s.rulesetsDir, id+".yaml")
		if err := atomicWriteFile(path, []byte(yamlText), 0o644); err != nil {
			return err
		}
		if resolvedPath, ok := resolved[id]; ok && resolvedPath != "" {
			if err := atomicWriteFile(resolvedPath, []byte(yamlText), 0o644); err != nil {
				return err
			}
		}
		return nil
	}

	for target, lines := range buckets {
		id := ProviderID(target)
		if err := writeOne(id, lines); err != nil {
			return nil, err
		}
		written[target] = id
	}
	for idx, lines := range slotBuckets {
		id := SlotProviderID(idx)
		if err := writeOne(id, lines); err != nil {
			return nil, err
		}
		written[SlotGroupName(idx)] = id
	}

	script := GenerateBridgeScript(s.rulesetsDir, s.allTargetsLocked(), s.config.NodeSlotCount, DefaultProbeSlotCount)
	if err := atomicWriteFile(s.bridgeScriptPath, []byte(script), 0o644); err != nil {
		return nil, err
	}
	return written, nil
}

// MARK: - Rule Mutations

func (s *RuleStore) conflictingAppRuleIDsLocked() []string {
	grouped := map[string][]string{}
	for _, r := range s.config.AppRules {
		if !r.Enabled {
			continue
		}
		key := strings.ToLower(strings.TrimSpace(ClassicalRuleLineForApp(r)))
		if key == "" {
			continue
		}
		grouped[key] = append(grouped[key], r.ID)
	}
	seen := map[string]bool{}
	out := []string{}
	for _, ids := range grouped {
		if len(ids) > 1 {
			for _, id := range ids {
				if !seen[id] {
					seen[id] = true
					out = append(out, id)
				}
			}
		}
	}
	sort.Strings(out)
	return out
}

func (s *RuleStore) AddAppRule(rule AppRule) AppRule {
	s.mu.Lock()
	defer s.mu.Unlock()
	if rule.ID == "" {
		rule.ID = uuid.NewString()
	}
	rule.Normalize()
	for i := range rule.SubConditions {
		if rule.SubConditions[i].ID == "" {
			rule.SubConditions[i].ID = uuid.NewString()
		}
	}
	s.config.AppRules = append(s.config.AppRules, rule)
	s.syncBucketOrderLocked()
	s.markDirtyLocked()
	return rule
}

func (s *RuleStore) AddAppRules(rules []AppRule) []AppRule {
	s.mu.Lock()
	defer s.mu.Unlock()
	added := make([]AppRule, 0, len(rules))
	for _, r := range rules {
		if r.ID == "" {
			r.ID = uuid.NewString()
		}
		r.Normalize()
		for i := range r.SubConditions {
			if r.SubConditions[i].ID == "" {
				r.SubConditions[i].ID = uuid.NewString()
			}
		}
		s.config.AppRules = append(s.config.AppRules, r)
		added = append(added, r)
	}
	s.syncBucketOrderLocked()
	s.markDirtyLocked()
	return added
}

func (s *RuleStore) UpdateAppRule(rule AppRule) {
	s.mu.Lock()
	defer s.mu.Unlock()
	rule.Normalize()
	for i := range rule.SubConditions {
		if rule.SubConditions[i].ID == "" {
			rule.SubConditions[i].ID = uuid.NewString()
		}
	}
	found := false
	for i := range s.config.AppRules {
		if s.config.AppRules[i].ID == rule.ID {
			s.config.AppRules[i] = rule
			found = true
			break
		}
	}
	if !found {
		if rule.ID == "" {
			rule.ID = uuid.NewString()
		}
		s.config.AppRules = append(s.config.AppRules, rule)
	}
	s.syncBucketOrderLocked()
	s.markDirtyLocked()
}

func (s *RuleStore) DeleteAppRule(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, r := range s.config.AppRules {
		if r.ID == id {
			s.config.AppRules = append(s.config.AppRules[:i], s.config.AppRules[i+1:]...)
			s.lastDeleted = &deletedRuleRecord{isApp: true, app: r, index: i}
			s.markDirtyLocked()
			s.setStatusLocked("已删除应用规则「"+r.DisplayName+"」", false)
			return true
		}
	}
	return false
}

func (s *RuleStore) ToggleAppRule(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i := range s.config.AppRules {
		if s.config.AppRules[i].ID == id {
			s.config.AppRules[i].Enabled = !s.config.AppRules[i].Enabled
			s.markDirtyLocked()
			return true
		}
	}
	return false
}

func (s *RuleStore) AddGeneralRule(rule GeneralRule) GeneralRule {
	s.mu.Lock()
	defer s.mu.Unlock()
	if rule.ID == "" {
		rule.ID = uuid.NewString()
	}
	s.config.GeneralRules = append(s.config.GeneralRules, rule)
	s.syncBucketOrderLocked()
	s.markDirtyLocked()
	return rule
}

func (s *RuleStore) UpdateGeneralRule(rule GeneralRule) {
	s.mu.Lock()
	defer s.mu.Unlock()
	found := false
	for i := range s.config.GeneralRules {
		if s.config.GeneralRules[i].ID == rule.ID {
			s.config.GeneralRules[i] = rule
			found = true
			break
		}
	}
	if !found {
		if rule.ID == "" {
			rule.ID = uuid.NewString()
		}
		s.config.GeneralRules = append(s.config.GeneralRules, rule)
	}
	s.syncBucketOrderLocked()
	s.markDirtyLocked()
}

func (s *RuleStore) DeleteGeneralRule(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, r := range s.config.GeneralRules {
		if r.ID == id {
			s.config.GeneralRules = append(s.config.GeneralRules[:i], s.config.GeneralRules[i+1:]...)
			s.lastDeleted = &deletedRuleRecord{isApp: false, gen: r, index: i}
			s.markDirtyLocked()
			s.setStatusLocked("已删除通用规则「"+string(r.Action)+"」", false)
			return true
		}
	}
	return false
}

func (s *RuleStore) ToggleGeneralRule(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i := range s.config.GeneralRules {
		if s.config.GeneralRules[i].ID == id {
			s.config.GeneralRules[i].Enabled = !s.config.GeneralRules[i].Enabled
			s.markDirtyLocked()
			return true
		}
	}
	return false
}

func (s *RuleStore) UndoLastDelete() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.lastDeleted == nil {
		return false
	}
	rec := s.lastDeleted
	s.lastDeleted = nil
	if rec.isApp {
		idx := rec.index
		if idx < 0 {
			idx = 0
		}
		if idx > len(s.config.AppRules) {
			idx = len(s.config.AppRules)
		}
		s.config.AppRules = append(s.config.AppRules[:idx], append([]AppRule{rec.app}, s.config.AppRules[idx:]...)...)
		s.syncBucketOrderLocked()
		s.markDirtyLocked()
		s.setStatusLocked("已撤销删除「"+rec.app.DisplayName+"」", false)
	} else {
		idx := rec.index
		if idx < 0 {
			idx = 0
		}
		if idx > len(s.config.GeneralRules) {
			idx = len(s.config.GeneralRules)
		}
		s.config.GeneralRules = append(s.config.GeneralRules[:idx], append([]GeneralRule{rec.gen}, s.config.GeneralRules[idx:]...)...)
		s.syncBucketOrderLocked()
		s.markDirtyLocked()
		s.setStatusLocked("已撤销删除「"+string(rec.gen.Action)+"」", false)
	}
	return true
}

// MARK: - Presets (Idempotent)

type presetItem struct {
	action    GeneralRuleAction
	content   string
	target    string
	noResolve bool
	note      string
}

func (s *RuleStore) addPresetItems(items []presetItem) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	added := 0
	for _, it := range items {
		exists := false
		for _, r := range s.config.GeneralRules {
			if r.Action == it.action &&
				strings.EqualFold(strings.TrimSpace(r.Content), it.content) &&
				r.Target == it.target {
				exists = true
				break
			}
		}
		if !exists {
			s.config.GeneralRules = append(s.config.GeneralRules, GeneralRule{
				ID:        uuid.NewString(),
				Action:    it.action,
				Content:   it.content,
				Target:    it.target,
				NoResolve: it.noResolve,
				Src:       false,
				Enabled:   true,
				Note:      it.note,
			})
			added++
		}
	}
	if added > 0 {
		s.syncBucketOrderLocked()
		s.markDirtyLocked()
		s.setStatusLocked(fmt.Sprintf("已添加 %d 条预设规则，点击「应用并热更新」生效", added), false)
	} else {
		s.setStatusLocked("该预设规则已存在，无需重复添加", false)
	}
	return added
}

func (s *RuleStore) AddPresetTailscaleDirect() int {
	return s.addPresetItems([]presetItem{
		{ActionIPCIDR, "100.64.0.0/10", "DIRECT", true, "Tailscale IPv4 网段 & MagicDNS 直连"},
		{ActionIPCIDR6, "fd7a:115c:a1e0::/48", "DIRECT", true, "Tailscale IPv6 网段直连"},
	})
}

func (s *RuleStore) AddPresetEasyTierDirect() int {
	return s.addPresetItems([]presetItem{
		{ActionIPCIDR, "10.126.126.0/24", "DIRECT", true, "EasyTier 默认虚拟网段直连"},
	})
}

func (s *RuleStore) AddPresetLANDirect() int {
	return s.addPresetItems([]presetItem{
		{ActionGeosite, "private", "DIRECT", false, "局域网私有域名直连"},
		{ActionGeoIP, "LAN", "DIRECT", true, "局域网 IP 段直连"},
	})
}

func (s *RuleStore) AddPresetBlockQUIC() int {
	return s.addPresetItems([]presetItem{
		{ActionAND, "((NETWORK,UDP),(DST-PORT,443))", "REJECT-DROP", false, "全局禁用 QUIC（UDP 443）"},
	})
}

// MARK: - App Discovery

func (s *RuleStore) RefreshInstalledApps() {
	apps, procs := ScanWindowsEnvironment()
	if apps == nil {
		apps = []InstalledApp{}
	}
	if procs == nil {
		procs = []RunningProcessEntry{}
	}
	s.mu.Lock()
	s.installedApps = apps
	s.runningProcesses = procs
	s.mu.Unlock()
}

// MARK: - Controller Integration

func (s *RuleStore) autoFillControllerLocked() {
	needsFill := strings.TrimSpace(s.config.ControllerSecret) == "" ||
		strings.TrimSpace(s.config.ControllerURL) == "" ||
		s.config.ControllerURL == DefaultControllerURL
	if !needsFill {
		return
	}
	detected := ReadFlClashControllerSettings(s.flClashDir)
	if detected == nil {
		return
	}
	if s.config.ControllerURL != detected.ControllerURL || s.config.ControllerSecret != detected.Secret {
		s.config.ControllerURL = detected.ControllerURL
		s.config.ControllerSecret = detected.Secret
		_ = s.saveConfigLocked()
	}
}

func (s *RuleStore) SyncControllerFromFlClash() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	detected := ReadFlClashControllerSettings(s.flClashDir)
	if detected == nil {
		s.setStatusLocked("未在 FlClash 配置中检测到已开启的外部控制器，请点击「一键自动接入 FlClash」。", true)
		return false
	}
	s.config.ControllerURL = detected.ControllerURL
	s.config.ControllerSecret = detected.Secret
	_ = s.saveConfigLocked()
	return true
}

func (s *RuleStore) UpdateControllerSettings(urlStr, secret string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.config.ControllerURL = strings.TrimSpace(urlStr)
	s.config.ControllerSecret = strings.TrimSpace(secret)
	_ = s.saveConfigLocked()
}

func (s *RuleStore) SetCloseAffectedConnectionsOnApply(enabled bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.config.CloseAffectedConnectionsOnApply = enabled
	_ = s.saveConfigLocked()
}

func (s *RuleStore) SetFindProcessMode(ctx context.Context, mode string) error {
	normalized := strings.ToLower(strings.TrimSpace(mode))
	if normalized != "always" && normalized != "strict" && normalized != "off" {
		return fmt.Errorf("不支持的进程查找模式：%s", mode)
	}
	if err := s.makeClient().SetFindProcessMode(ctx, normalized); err != nil {
		s.SetStatus("切换进程查找模式失败："+err.Error(), true)
		return err
	}
	return nil
}

func (s *RuleStore) makeClient() *ClashControllerClient {
	s.mu.RLock()
	urlStr, secret := s.config.ControllerURL, s.config.ControllerSecret
	s.mu.RUnlock()
	return NewClashControllerClient(urlStr, secret, 3*time.Second)
}

func (s *RuleStore) RefreshControllerState(ctx context.Context, showStatus bool) {
	s.mu.Lock()
	s.isRefreshing = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.isRefreshing = false
		s.mu.Unlock()
	}()

	client := s.makeClient()
	version, err := client.FetchVersion(ctx)
	if err != nil {
		s.mu.Lock()
		s.isControllerConnected = false
		s.controllerVersion = ""
		s.mountedProviders = []RuleProviderInfo{}
		s.mountedSlotCount = 0
		s.overflowSingleNodes = []string{}
		s.unmountedRuleTargets = []string{}
		if showStatus {
			s.setStatusLocked(fmt.Sprintf("连接失败：%s（请确认已在 FlClash 中开启外部控制器）", err.Error()), true)
		}
		s.mu.Unlock()
		return
	}

	targets, _ := client.FetchProxyTargets(ctx)
	providers, _ := client.FetchRuleProviders(ctx)
	mounted := []RuleProviderInfo{}
	for _, p := range providers {
		if strings.HasPrefix(p.Name, "frm-") {
			mounted = append(mounted, p)
		}
	}

	s.mu.Lock()
	s.isControllerConnected = true
	s.controllerVersion = version
	s.availableProxyGroups = targets.Groups
	s.availableNodes = targets.Nodes
	s.mountedProviders = mounted
	s.mountedSlotCount = computeMountedSlotCount(mounted)
	s.syncBucketOrderLocked()
	s.recomputeUnmountedTargetsLocked()
	if showStatus {
		s.setStatusLocked(fmt.Sprintf("已连接 FlClash (%s)：%d 个策略组、%d 个节点", version, len(targets.Groups), len(targets.Nodes)), false)
	}
	s.mu.Unlock()
}

func (s *RuleStore) expandSlotsConfigLocked() {
	needed := len(s.activeSingleNodeTargetsLocked())
	if needed > s.config.NodeSlotCount {
		s.config.NodeSlotCount = max(s.config.NodeSlotCount+8, needed)
	} else if len(s.overflowSingleNodes) > 0 {
		s.config.NodeSlotCount = max(s.config.NodeSlotCount+8, s.mountedSlotCount+len(s.overflowSingleNodes))
	}
	_ = s.saveConfigLocked()
}

func (s *RuleStore) ExpandNodeSlotsAndRebind(ctx context.Context) {
	s.mu.Lock()
	s.expandSlotsConfigLocked()
	s.mu.Unlock()
	s.AutoBindToFlClash(ctx)
}

func (s *RuleStore) StartExpandNodeSlotsAndRebind(timeout time.Duration, after func(context.Context)) bool {
	s.mu.Lock()
	if s.isBinding {
		s.mu.Unlock()
		return false
	}
	s.isBinding = true
	s.expandSlotsConfigLocked()
	s.setStatusLocked("正在扩容单节点槽位并重新接入 FlClash...", false)
	s.mu.Unlock()

	go func() {
		defer func() {
			s.mu.Lock()
			s.isBinding = false
			s.mu.Unlock()
		}()
		ctx, cancel := context.WithTimeout(context.Background(), timeout)
		defer cancel()
		s.autoBindWork(ctx)
		if after != nil {
			after(ctx)
		}
	}()
	return true
}

func (s *RuleStore) StartAutoBind(timeout time.Duration, after func(context.Context)) bool {
	s.mu.Lock()
	if s.isBinding {
		s.mu.Unlock()
		return false
	}
	s.isBinding = true
	s.setStatusLocked("正在自动接入 FlClash（备份配置、绑定脚本并重启 FlClash）...", false)
	s.mu.Unlock()

	go func() {
		defer func() {
			s.mu.Lock()
			s.isBinding = false
			s.mu.Unlock()
		}()
		ctx, cancel := context.WithTimeout(context.Background(), timeout)
		defer cancel()
		s.autoBindWork(ctx)
		if after != nil {
			after(ctx)
		}
	}()
	return true
}

func (s *RuleStore) StartUnbind(timeout time.Duration, after func(context.Context)) bool {
	s.mu.Lock()
	if s.isBinding {
		s.mu.Unlock()
		return false
	}
	s.isBinding = true
	s.setStatusLocked("正在解除 FlClash 绑定并重启 FlClash...", false)
	s.mu.Unlock()

	go func() {
		defer func() {
			s.mu.Lock()
			s.isBinding = false
			s.mu.Unlock()
		}()
		ctx, cancel := context.WithTimeout(context.Background(), timeout)
		defer cancel()
		s.unbindWork(ctx)
		if after != nil {
			after(ctx)
		}
	}()
	return true
}

func (s *RuleStore) ApplyAndHotReload(ctx context.Context) {
	s.mu.Lock()
	s.isApplying = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.isApplying = false
		s.mu.Unlock()
	}()

	client := s.makeClient()
	if targets, err := client.FetchProxyTargets(ctx); err == nil {
		s.mu.Lock()
		s.availableProxyGroups = targets.Groups
		s.availableNodes = targets.Nodes
		s.syncBucketOrderLocked()
		s.mu.Unlock()
	}

	written, err := s.WriteLocalArtifacts()
	if err != nil {
		s.SetStatus("写入本地规则文件失败："+err.Error(), true)
		return
	}
	s.mu.Lock()
	s.hasUnsavedChanges = false
	s.mu.Unlock()

	providers, err := client.FetchRuleProviders(ctx)
	if err != nil {
		s.mu.Lock()
		s.isControllerConnected = false
		s.setStatusLocked(fmt.Sprintf("本地规则文件已保存（%d 个规则集），但未连接到 FlClash 外部控制器（%s）。", len(written), err.Error()), true)
		s.mu.Unlock()
		return
	}

	mounted := []RuleProviderInfo{}
	for _, p := range providers {
		if strings.HasPrefix(p.Name, "frm-") {
			mounted = append(mounted, p)
		}
	}

	s.mu.Lock()
	s.mountedProviders = mounted
	s.mountedSlotCount = computeMountedSlotCount(mounted)
	s.isControllerConnected = true
	s.recomputeUnmountedTargetsLocked()
	s.mu.Unlock()

	if len(mounted) == 0 {
		s.SetStatus(fmt.Sprintf("本地规则文件已保存（%d 个规则集），但 FlClash 尚未挂载 frm-* 脚本。请点击「一键自动接入 FlClash」。", len(written)), false)
		return
	}

	_, _ = s.WriteLocalArtifacts()

	s.mu.Lock()
	assignments := s.reconcileNodeSlotAssignmentsLocked()
	mountedSlots := s.mountedSlotCount
	s.mu.Unlock()

	var boundNodes []string
	var failures []string
	usedSlots := map[int]bool{}

	if mountedSlots > 0 {
		type kv struct {
			node string
			slot int
		}
		var ordered []kv
		for node, slot := range assignments {
			if slot <= mountedSlots {
				ordered = append(ordered, kv{node, slot})
			}
		}
		sort.Slice(ordered, func(i, j int) bool { return ordered[i].slot < ordered[j].slot })
		for _, item := range ordered {
			usedSlots[item.slot] = true
			if err := client.SelectProxy(ctx, SlotGroupName(item.slot), item.node); err != nil {
				failures = append(failures, fmt.Sprintf("槽位%d(%s): %s", item.slot, item.node, err.Error()))
			} else {
				boundNodes = append(boundNodes, item.node)
			}
		}
		for i := 1; i <= mountedSlots; i++ {
			if !usedSlots[i] {
				_ = client.SelectProxy(ctx, SlotGroupName(i), "DIRECT")
			}
		}
	}

	reloaded := 0
	for _, p := range mounted {
		if err := client.ReloadRuleProvider(ctx, p.Name); err != nil {
			failures = append(failures, fmt.Sprintf("%s: %s", p.Name, err.Error()))
		} else {
			reloaded++
		}
	}

	if refreshed, err := client.FetchRuleProviders(ctx); err == nil {
		m := []RuleProviderInfo{}
		for _, p := range refreshed {
			if strings.HasPrefix(p.Name, "frm-") {
				m = append(m, p)
			}
		}
		s.mu.Lock()
		s.mountedProviders = m
		s.mountedSlotCount = computeMountedSlotCount(m)
		s.recomputeUnmountedTargetsLocked()
		s.mu.Unlock()
	}

	closedCount := 0
	s.mu.RLock()
	shouldClose := s.config.CloseAffectedConnectionsOnApply
	s.mu.RUnlock()
	if shouldClose && len(failures) == 0 {
		closedCount = s.closeAffectedConnections(ctx, client)
	}

	s.mu.Lock()
	if len(failures) == 0 {
		s.lastAppliedAppRules = append([]AppRule{}, s.config.AppRules...)
		s.lastAppliedGeneralRules = append([]GeneralRule{}, s.config.GeneralRules...)
	}
	overflowCount := len(s.overflowSingleNodes)
	unmountedCopy := append([]string{}, s.unmountedRuleTargets...)
	mountedSlotsNow := s.mountedSlotCount

	closedNote := ""
	if closedCount > 0 {
		closedNote = fmt.Sprintf("（已自动断开 %d 条受影响旧连接）", closedCount)
	}
	slotNote := ""
	if len(boundNodes) > 0 {
		limit := min(2, len(boundNodes))
		preview := strings.Join(boundNodes[:limit], "、")
		suffix := ""
		if len(boundNodes) > 2 {
			suffix = fmt.Sprintf(" 等 %d 个", len(boundNodes))
		}
		slotNote = "，已生效单节点：" + preview + suffix
	}

	switch {
	case len(failures) > 0:
		s.setStatusLocked(fmt.Sprintf("已热更新 %d 个，失败 %d 个（%s）", reloaded, len(failures), failures[0]), true)
	case overflowCount > 0:
		s.setStatusLocked(fmt.Sprintf("已热更新 %d 个规则集%s%s；另有 %d 个单节点超出上限，请点击顶部「扩容并更新」。", reloaded, slotNote, closedNote, overflowCount), false)
	case len(unmountedCopy) > 0 && mountedSlotsNow == 0:
		limit := min(2, len(unmountedCopy))
		preview := strings.Join(unmountedCopy[:limit], "、")
		s.setStatusLocked(fmt.Sprintf("已保存并热更新 %d 个规则集%s；升级一次配置脚本后即可免重启使用单节点（待生效：%s）。", reloaded, closedNote, preview), false)
	default:
		s.setStatusLocked(fmt.Sprintf("已保存并热更新%s%s", slotNote, closedNote), false)
	}
	s.mu.Unlock()
}

func (s *RuleStore) AutoBindToFlClash(ctx context.Context) {
	s.mu.Lock()
	s.isBinding = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.isBinding = false
		s.mu.Unlock()
	}()
	s.autoBindWork(ctx)
}

func (s *RuleStore) autoBindWork(ctx context.Context) {
	if _, err := s.WriteLocalArtifacts(); err != nil {
		s.SetStatus("生成桥接脚本失败："+err.Error(), true)
		return
	}
	s.mu.RLock()
	script := GenerateBridgeScript(s.rulesetsDir, s.allTargetsLocked(), s.config.NodeSlotCount, DefaultProbeSlotCount)
	flDir := s.flClashDir
	flExe := s.flClashExeOverride
	s.mu.RUnlock()

	res, err := BindBridgeScript(flDir, flExe, script, true)
	if err != nil {
		s.SetStatus("自动接入失败："+err.Error(), true)
		return
	}

	s.mu.Lock()
	s.config.ControllerURL = res.ControllerURL
	s.config.ControllerSecret = res.Secret
	_ = s.saveConfigLocked()
	s.mu.Unlock()

	client := s.makeClient()
	connected := false
	for i := 0; i < 30; i++ {
		if _, err := client.FetchVersion(ctx); err == nil {
			connected = true
			break
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(500 * time.Millisecond):
		}
	}

	ctrlNote := ""
	if res.ControllerWasAutoConfigured {
		ctrlNote = "，并已开启控制器"
	}
	if connected {
		time.Sleep(600 * time.Millisecond)
		s.RefreshControllerState(ctx, false)
		s.ApplyAndHotReload(ctx)
		s.SetStatus(fmt.Sprintf("已升级并接入 FlClash（%d 个订阅%s），配置已自动生效", res.BoundProfileCount, ctrlNote), false)
	} else {
		s.RefreshControllerState(ctx, false)
		s.SetStatus(fmt.Sprintf("已升级配置并重新拉起 FlClash%s。若 FlClash 未开启自动启动代理，请在窗口点击启动后刷新状态。", ctrlNote), false)
	}
}

func (s *RuleStore) UnbindFromFlClash(ctx context.Context) {
	s.mu.Lock()
	s.isBinding = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.isBinding = false
		s.mu.Unlock()
	}()
	s.unbindWork(ctx)
}

func (s *RuleStore) unbindWork(ctx context.Context) {
	s.mu.RLock()
	flDir := s.flClashDir
	flExe := s.flClashExeOverride
	s.mu.RUnlock()

	res, err := UnbindFromFlClash(flDir, flExe, true)
	if err != nil {
		s.SetStatus("解除绑定失败："+err.Error(), true)
		return
	}

	client := s.makeClient()
	for i := 0; i < 24; i++ {
		if _, err := client.FetchVersion(ctx); err == nil {
			break
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(500 * time.Millisecond):
		}
	}
	s.RefreshControllerState(ctx, false)
	s.SetStatus(fmt.Sprintf("已解除 FlClash 绑定（还原 %d 个订阅并备份数据库），已重新打开 FlClash", res.UnboundProfileCount), false)
}

func (s *RuleStore) RefreshConnections(ctx context.Context) {
	client := s.makeClient()
	list, err := client.FetchConnections(ctx)
	s.mu.Lock()
	defer s.mu.Unlock()
	if err != nil {
		s.isControllerConnected = false
		return
	}
	s.connections = list
	s.isControllerConnected = true
}

func (s *RuleStore) closeAffectedConnections(ctx context.Context, client *ClashControllerClient) int {
	s.mu.RLock()
	oldApps := map[string]AppRule{}
	for _, r := range s.lastAppliedAppRules {
		oldApps[r.ID] = r
	}
	newApps := map[string]AppRule{}
	for _, r := range s.config.AppRules {
		newApps[r.ID] = r
	}
	var affectedAppRules []AppRule
	for id, nr := range newApps {
		if or, ok := oldApps[id]; ok {
			if !or.Equal(nr) {
				affectedAppRules = append(affectedAppRules, or, nr)
			}
		} else {
			affectedAppRules = append(affectedAppRules, nr)
		}
	}
	for id, or := range oldApps {
		if _, ok := newApps[id]; !ok {
			affectedAppRules = append(affectedAppRules, or)
		}
	}

	oldGen := map[string]GeneralRule{}
	for _, r := range s.lastAppliedGeneralRules {
		oldGen[r.ID] = r
	}
	newGen := map[string]GeneralRule{}
	for _, r := range s.config.GeneralRules {
		newGen[r.ID] = r
	}
	affectedProviderIDs := map[string]bool{}
	recordIDs := func(target string) {
		affectedProviderIDs[ProviderID(target)] = true
		if slotIdx, ok := s.config.NodeSlotAssignments[strings.TrimSpace(target)]; ok {
			affectedProviderIDs[SlotProviderID(slotIdx)] = true
		}
	}
	for id, nr := range newGen {
		if or, ok := oldGen[id]; ok {
			if or != nr {
				recordIDs(or.Target)
				recordIDs(nr.Target)
			}
		} else {
			recordIDs(nr.Target)
		}
	}
	for id, or := range oldGen {
		if _, ok := newGen[id]; !ok {
			recordIDs(or.Target)
		}
	}
	s.mu.RUnlock()

	if len(affectedAppRules) == 0 && len(affectedProviderIDs) == 0 {
		return 0
	}
	list, err := client.FetchConnections(ctx)
	if err != nil {
		return 0
	}
	closed := 0
	for _, conn := range list {
		matchApp := false
		for _, r := range affectedAppRules {
			if MatchesConnection(conn, r) {
				matchApp = true
				break
			}
		}
		if matchApp || affectedProviderIDs[conn.RulePayload] {
			if err := client.CloseConnection(ctx, conn.ID); err == nil {
				closed++
			}
		}
	}
	return closed
}

func (s *RuleStore) CloseConnection(ctx context.Context, id string) error {
	client := s.makeClient()
	if err := client.CloseConnection(ctx, id); err != nil {
		s.SetStatus("断开连接失败："+err.Error(), true)
		return err
	}
	s.mu.Lock()
	filtered := make([]ClashConnection, 0, len(s.connections))
	for _, c := range s.connections {
		if c.ID != id {
			filtered = append(filtered, c)
		}
	}
	s.connections = filtered
	s.mu.Unlock()
	return nil
}

func (s *RuleStore) CloseAllConnections(ctx context.Context) error {
	client := s.makeClient()
	if err := client.CloseAllConnections(ctx); err != nil {
		s.SetStatus("断开全部连接失败："+err.Error(), true)
		return err
	}
	s.mu.Lock()
	s.connections = []ClashConnection{}
	s.setStatusLocked("已断开全部活跃连接", false)
	s.mu.Unlock()
	return nil
}
