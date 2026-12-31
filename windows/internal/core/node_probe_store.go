package core

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type NodeProbeStoreSnapshot struct {
	RuntimeInfo               *ClashRuntimeInfo               `json:"runtimeInfo,omitempty"`
	DriftConfig               DriftProbeConfig                `json:"driftConfig"`
	DriftReport               *DriftDiagnosisSummary          `json:"driftReport,omitempty"`
	AIResults                 []AIVendorProbeResult           `json:"aiResults"`
	AICheckedAt               *time.Time                      `json:"aiCheckedAt,omitempty"`
	AIEnvelopeError           *string                         `json:"aiEnvelopeError,omitempty"`
	EngineStatus              ExternalEngineStatus            `json:"engineStatus"`
	ProxyGroupDetails         []ProxyGroupDetail              `json:"proxyGroupDetails"`
	AvailableProbeSlotIndices []int                           `json:"availableProbeSlotIndices"`
	SilentProbeListenersReady bool                            `json:"silentProbeListenersReady"`
	BucketEntries             map[string]NodeBucketEntryState `json:"bucketEntries"`
	IsRunningBucketBatch      bool                            `json:"isRunningBucketBatch"`
	BucketCompletedCount      int                             `json:"bucketCompletedCount"`
	BucketTotalCount          int                             `json:"bucketTotalCount"`
	IsRefreshingRuntime       bool                            `json:"isRefreshingRuntime"`
	IsRunningDrift            bool                            `json:"isRunningDrift"`
	IsRunningAI               bool                            `json:"isRunningAI"`
	IsDownloadingEngine       bool                            `json:"isDownloadingEngine"`
	StatusMessage             string                          `json:"statusMessage"`
	StatusIsError             bool                            `json:"statusIsError"`
	CachedNodeCount           int                             `json:"cachedNodeCount"`
	DriftConfigFilePath       string                          `json:"driftConfigFilePath"`
}

type NodeProbeStore struct {
	mu      sync.RWMutex
	dataDir string
	adapter ProbeEngineAdapter

	runtimeInfo               *ClashRuntimeInfo
	driftConfig               DriftProbeConfig
	driftReport               *DriftDiagnosisSummary
	aiResults                 []AIVendorProbeResult
	aiCheckedAt               *time.Time
	aiEnvelopeError           *string
	engineStatus              ExternalEngineStatus
	proxyGroupDetails         []ProxyGroupDetail
	availableProbeSlotIndices []int
	silentProbeListenersReady bool
	bucketEntries             map[string]NodeBucketEntryState
	cachedRecords             map[string]CachedNodeProbeRecord
	lastSyncedActiveNode      string

	isRunningBucketBatch bool
	bucketCompletedCount int
	bucketTotalCount     int
	isRefreshingRuntime  bool
	isRunningDrift       bool
	isRunningAI          bool
	isDownloadingEngine  bool
	statusMessage        string
	statusIsError        bool

	driftCancel  context.CancelFunc
	aiCancel     context.CancelFunc
	bucketCancel context.CancelFunc

	driftRunID  uint64
	aiRunID     uint64
	bucketRunID uint64
}

func NewNodeProbeStore(dataDir string, adapter ProbeEngineAdapter) *NodeProbeStore {
	if dataDir == "" {
		dataDir = DefaultDataDir()
	}
	if adapter == nil {
		adapter = UnlockTestsAdapter{}
	}
	s := &NodeProbeStore{
		dataDir:                   dataDir,
		adapter:                   adapter,
		driftConfig:               LoadOrCreateDriftConfig(dataDir),
		aiResults:                 []AIVendorProbeResult{},
		proxyGroupDetails:         []ProxyGroupDetail{},
		availableProbeSlotIndices: []int{},
		bucketEntries:             map[string]NodeBucketEntryState{},
		cachedRecords:             map[string]CachedNodeProbeRecord{},
		engineStatus: ExternalEngineStatus{
			IsInstalled:        false,
			Source:             EngineNotInstalled,
			Architecture:       CurrentEngineArch(),
			DefaultDownloadURL: DefaultEngineDownloadURL(),
		},
	}
	s.loadCacheLocked()
	return s
}

func (s *NodeProbeStore) ProbeCacheFilePath() string {
	return filepath.Join(s.dataDir, "probe-cache.json")
}

func (s *NodeProbeStore) EffectiveProxyURL(override string) string {
	trimmed := strings.TrimSpace(override)
	if trimmed != "" {
		return trimmed
	}
	s.mu.RLock()
	auto := s.runtimeInfo.DefaultHTTPProxyURL()
	s.mu.RUnlock()
	if auto != "" {
		return auto
	}
	return "http://127.0.0.1:7890"
}

func IsLoopbackPortListening(port int, timeout time.Duration) bool {
	if port <= 0 || port > 65535 {
		return false
	}
	if timeout <= 0 {
		timeout = 250 * time.Millisecond
	}
	conn, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", port), timeout)
	if err != nil {
		return false
	}
	_ = conn.Close()
	return true
}

func (s *NodeProbeStore) Snapshot() NodeProbeStoreSnapshot {
	s.mu.RLock()
	defer s.mu.RUnlock()
	entries := make(map[string]NodeBucketEntryState, len(s.bucketEntries))
	for k, v := range s.bucketEntries {
		if v.AIResults == nil {
			v.AIResults = []AIVendorProbeResult{}
		}
		entries[k] = v
	}
	aiCopy := make([]AIVendorProbeResult, len(s.aiResults))
	copy(aiCopy, s.aiResults)
	return NodeProbeStoreSnapshot{
		RuntimeInfo:               s.runtimeInfo,
		DriftConfig:               s.driftConfig,
		DriftReport:               s.driftReport,
		AIResults:                 aiCopy,
		AICheckedAt:               s.aiCheckedAt,
		AIEnvelopeError:           s.aiEnvelopeError,
		EngineStatus:              s.engineStatus,
		ProxyGroupDetails:         append([]ProxyGroupDetail{}, s.proxyGroupDetails...),
		AvailableProbeSlotIndices: append([]int{}, s.availableProbeSlotIndices...),
		SilentProbeListenersReady: s.silentProbeListenersReady,
		BucketEntries:             entries,
		IsRunningBucketBatch:      s.isRunningBucketBatch,
		BucketCompletedCount:      s.bucketCompletedCount,
		BucketTotalCount:          s.bucketTotalCount,
		IsRefreshingRuntime:       s.isRefreshingRuntime,
		IsRunningDrift:            s.isRunningDrift,
		IsRunningAI:               s.isRunningAI,
		IsDownloadingEngine:       s.isDownloadingEngine,
		StatusMessage:             s.statusMessage,
		StatusIsError:             s.statusIsError,
		CachedNodeCount:           len(s.cachedRecords),
		DriftConfigFilePath:       DriftConfigFilePath(s.dataDir),
	}
}

func (s *NodeProbeStore) SetStatus(msg string, isError bool) {
	s.mu.Lock()
	s.statusMessage = msg
	s.statusIsError = isError
	s.mu.Unlock()
}

// MARK: - Cache

func (s *NodeProbeStore) loadCacheLocked() {
	data, err := os.ReadFile(s.ProbeCacheFilePath())
	if err != nil {
		s.cachedRecords = map[string]CachedNodeProbeRecord{}
		return
	}
	var file ProbeCacheFile
	if err := json.Unmarshal(data, &file); err != nil || file.Nodes == nil {
		s.cachedRecords = map[string]CachedNodeProbeRecord{}
		return
	}
	s.cachedRecords = file.Nodes
	hydrated := map[string]NodeBucketEntryState{}
	active := ""
	if s.runtimeInfo != nil {
		active = s.runtimeInfo.ActiveNodeName
	}
	for name, rec := range file.Nodes {
		aiRes := rec.AIResults
		if aiRes == nil {
			aiRes = []AIVendorProbeResult{}
		}
		hydrated[name] = NodeBucketEntryState{
			NodeName:        name,
			IsCurrentActive: active != "" && name == active,
			DriftReport:     rec.DriftReport,
			AIResults:       aiRes,
			AIEnvelopeError: rec.AIEnvelopeError,
			AICheckedAt:     rec.AICheckedAt,
		}
	}
	s.bucketEntries = hydrated
}

func (s *NodeProbeStore) saveCacheLocked() {
	_ = os.MkdirAll(s.dataDir, 0o755)
	payload := ProbeCacheFile{
		SchemaVersion: 1,
		Nodes:         s.cachedRecords,
	}
	data, err := json.MarshalIndent(payload, "", "  ")
	if err != nil {
		return
	}
	_ = atomicWriteFile(s.ProbeCacheFilePath(), data, 0o644)
}

func (s *NodeProbeStore) syncActiveNodeFromCacheLocked() {
	active := ""
	if s.runtimeInfo != nil {
		active = strings.TrimSpace(s.runtimeInfo.ActiveNodeName)
	}
	for k, e := range s.bucketEntries {
		e.IsCurrentActive = active != "" && k == active
		s.bucketEntries[k] = e
	}
	if s.isRunningDrift || s.isRunningAI || active == "" {
		return
	}
	s.lastSyncedActiveNode = active
	if rec, ok := s.cachedRecords[active]; ok {
		s.driftReport = rec.DriftReport
		if rec.AIResults != nil {
			s.aiResults = append([]AIVendorProbeResult{}, rec.AIResults...)
		} else {
			s.aiResults = []AIVendorProbeResult{}
		}
		s.aiCheckedAt = rec.AICheckedAt
		s.aiEnvelopeError = rec.AIEnvelopeError
	} else {
		s.driftReport = nil
		s.aiResults = []AIVendorProbeResult{}
		s.aiCheckedAt = nil
		s.aiEnvelopeError = nil
	}
}

func (s *NodeProbeStore) UpsertDriftCache(nodeName string, report DriftDiagnosisSummary) {
	trimmed := strings.TrimSpace(nodeName)
	if trimmed == "" {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	rec := s.cachedRecords[trimmed]
	rec.NodeName = trimmed
	rCopy := report
	rec.DriftReport = &rCopy
	if rec.AIResults == nil {
		rec.AIResults = []AIVendorProbeResult{}
	}
	rec.UpdatedAt = report.CheckedAt
	s.cachedRecords[trimmed] = rec

	entry := s.bucketEntries[trimmed]
	entry.NodeName = trimmed
	if s.runtimeInfo != nil {
		entry.IsCurrentActive = (trimmed == s.runtimeInfo.ActiveNodeName)
	}
	entry.DriftReport = &rCopy
	entry.ErrorMessage = nil
	if entry.AIResults == nil {
		entry.AIResults = []AIVendorProbeResult{}
	}
	s.bucketEntries[trimmed] = entry

	if s.runtimeInfo != nil && trimmed == s.runtimeInfo.ActiveNodeName {
		s.driftReport = &rCopy
		s.lastSyncedActiveNode = trimmed
	}
	s.saveCacheLocked()
}

func (s *NodeProbeStore) UpsertAICache(nodeName string, results []AIVendorProbeResult, envErr *string, checkedAt time.Time) {
	trimmed := strings.TrimSpace(nodeName)
	if trimmed == "" {
		return
	}
	if results == nil {
		results = []AIVendorProbeResult{}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	rec := s.cachedRecords[trimmed]
	rec.NodeName = trimmed
	rec.AIResults = append([]AIVendorProbeResult{}, results...)
	rec.AIEnvelopeError = envErr
	ct := checkedAt
	rec.AICheckedAt = &ct
	rec.UpdatedAt = checkedAt
	s.cachedRecords[trimmed] = rec

	entry := s.bucketEntries[trimmed]
	entry.NodeName = trimmed
	if s.runtimeInfo != nil {
		entry.IsCurrentActive = (trimmed == s.runtimeInfo.ActiveNodeName)
	}
	entry.AIResults = append([]AIVendorProbeResult{}, results...)
	entry.AIEnvelopeError = envErr
	entry.AICheckedAt = &ct
	s.bucketEntries[trimmed] = entry

	if s.runtimeInfo != nil && trimmed == s.runtimeInfo.ActiveNodeName {
		s.aiResults = append([]AIVendorProbeResult{}, results...)
		s.aiEnvelopeError = envErr
		s.aiCheckedAt = &ct
		s.lastSyncedActiveNode = trimmed
	}
	s.saveCacheLocked()
}

func (s *NodeProbeStore) ClearCache() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.cachedRecords = map[string]CachedNodeProbeRecord{}
	s.bucketEntries = map[string]NodeBucketEntryState{}
	s.driftReport = nil
	s.aiResults = []AIVendorProbeResult{}
	s.aiCheckedAt = nil
	s.aiEnvelopeError = nil
	s.lastSyncedActiveNode = ""
	_ = os.Remove(s.ProbeCacheFilePath())
	s.statusMessage = "已清除本地检测缓存"
	s.statusIsError = false
}

// MARK: - Refresh Context

func (s *NodeProbeStore) RefreshContext(ctx context.Context, ruleStore *RuleStore) {
	cfg := ruleStore.Config()
	s.RefreshRuntimeInfo(ctx, cfg.ControllerURL, cfg.ControllerSecret)
	s.RefreshEngineStatus(ctx, cfg.UnlockTestsCustomPath)
}

func (s *NodeProbeStore) RefreshRuntimeInfo(ctx context.Context, controllerURL, secret string) {
	s.mu.Lock()
	s.isRefreshingRuntime = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.isRefreshingRuntime = false
		s.mu.Unlock()
	}()

	client := NewClashControllerClient(controllerURL, secret, 3*time.Second)
	info, _ := client.FetchRuntimeInfo(ctx)
	groups, probeIndices, grpErr := client.FetchProxyGroupDetails(ctx)

	ready := false
	if grpErr == nil && len(probeIndices) > 0 {
		for _, idx := range probeIndices {
			if IsLoopbackPortListening(ProbePort(idx), 250*time.Millisecond) {
				ready = true
				break
			}
		}
		if !ready {
			time.Sleep(500 * time.Millisecond)
			for _, idx := range probeIndices {
				if IsLoopbackPortListening(ProbePort(idx), 250*time.Millisecond) {
					ready = true
					break
				}
			}
		}
	}

	s.mu.Lock()
	s.runtimeInfo = info
	s.syncActiveNodeFromCacheLocked()
	if grpErr == nil {
		s.proxyGroupDetails = groups
		s.availableProbeSlotIndices = probeIndices
		s.silentProbeListenersReady = ready
	} else {
		s.proxyGroupDetails = []ProxyGroupDetail{}
		s.availableProbeSlotIndices = []int{}
		s.silentProbeListenersReady = false
	}
	s.mu.Unlock()
}

func (s *NodeProbeStore) RefreshEngineStatus(ctx context.Context, customPath string) {
	status := InspectEngineStatus(ctx, s.dataDir, customPath)
	s.mu.Lock()
	s.engineStatus = status
	s.mu.Unlock()
}

func (s *NodeProbeStore) ReloadDriftConfig() {
	cfg := LoadOrCreateDriftConfig(s.dataDir)
	enabled := 0
	for _, p := range cfg.Probes {
		if p.Enabled {
			enabled++
		}
	}
	s.mu.Lock()
	s.driftConfig = cfg
	s.statusMessage = fmt.Sprintf("已重新加载检测规则（%d 项）", enabled)
	s.statusIsError = false
	s.mu.Unlock()
}

func (s *NodeProbeStore) ResetDriftConfig() error {
	cfg, err := ResetDriftConfig(s.dataDir)
	s.mu.Lock()
	defer s.mu.Unlock()
	if err != nil {
		s.statusMessage = "恢复默认规则失败：" + err.Error()
		s.statusIsError = true
		return err
	}
	s.driftConfig = cfg
	s.statusMessage = "已恢复默认检测规则"
	s.statusIsError = false
	return nil
}

// MARK: - Probes Execution (Async Cancellable)

func (s *NodeProbeStore) StartDriftCheck(ruleStore *RuleStore) {
	s.mu.Lock()
	if s.driftCancel != nil {
		s.driftCancel()
	}
	s.driftRunID++
	runID := s.driftRunID
	ctx, cancel := context.WithCancel(context.Background())
	s.driftCancel = cancel
	s.isRunningDrift = true
	s.mu.Unlock()

	go func() {
		defer func() {
			s.mu.Lock()
			if s.driftRunID == runID {
				s.isRunningDrift = false
				s.driftCancel = nil
			}
			s.mu.Unlock()
		}()
		cfg := ruleStore.Config()
		s.RefreshRuntimeInfo(ctx, cfg.ControllerURL, cfg.ControllerSecret)
		if ctx.Err() != nil {
			return
		}
		proxyURL := s.EffectiveProxyURL(cfg.ProbeProxyOverride)
		s.mu.RLock()
		nodeName := "当前出口（未读取到节点名）"
		realNode := ""
		mode := "unknown"
		if s.runtimeInfo != nil {
			if s.runtimeInfo.ActiveNodeName != "" {
				nodeName = s.runtimeInfo.ActiveNodeName
				realNode = strings.TrimSpace(s.runtimeInfo.ActiveNodeName)
			}
			mode = s.runtimeInfo.Mode
		}
		s.mu.RUnlock()

		driftCfg := LoadOrCreateDriftConfig(s.dataDir)
		s.mu.Lock()
		s.driftConfig = driftCfg
		s.mu.Unlock()

		report, err := RunDriftProbe(ctx, driftCfg, proxyURL, nodeName, mode, 10*time.Second)
		if ctx.Err() != nil {
			return
		}
		if err != nil {
			s.SetStatus("漂移检测失败："+err.Error(), true)
			return
		}
		s.mu.Lock()
		rCopy := report
		s.driftReport = &rCopy
		s.mu.Unlock()
		if realNode != "" {
			s.UpsertDriftCache(realNode, report)
		}
		s.SetStatus(report.Headline, !report.IsHealthy())
	}()
}

func (s *NodeProbeStore) StartAIProbes(ruleStore *RuleStore) {
	s.mu.Lock()
	if s.aiCancel != nil {
		s.aiCancel()
	}
	s.aiRunID++
	runID := s.aiRunID
	ctx, cancel := context.WithCancel(context.Background())
	s.aiCancel = cancel
	s.isRunningAI = true
	s.mu.Unlock()

	go func() {
		defer func() {
			s.mu.Lock()
			if s.aiRunID == runID {
				s.isRunningAI = false
				s.aiCancel = nil
			}
			s.mu.Unlock()
		}()
		cfg := ruleStore.Config()
		s.RefreshRuntimeInfo(ctx, cfg.ControllerURL, cfg.ControllerSecret)
		s.RefreshEngineStatus(ctx, cfg.UnlockTestsCustomPath)
		if ctx.Err() != nil {
			return
		}
		s.mu.RLock()
		var enginePath string
		if s.engineStatus.ResolvedPath != nil {
			enginePath = *s.engineStatus.ResolvedPath
		}
		realNode := ""
		if s.runtimeInfo != nil {
			realNode = strings.TrimSpace(s.runtimeInfo.ActiveNodeName)
		}
		s.mu.RUnlock()
		if enginePath == "" {
			s.SetStatus("尚未下载详细检测组件，请点击「下载并检测」。", true)
			return
		}
		proxyURL := s.EffectiveProxyURL(cfg.ProbeProxyOverride)
		s.SetStatus("正在执行详细检测（约 10~30 秒）...", false)

		results, _, envErr, err := s.adapter.RunAIProbes(ctx, enginePath, proxyURL, 45)
		if ctx.Err() != nil {
			return
		}
		if err != nil {
			s.SetStatus("详细检测失败："+err.Error(), true)
			return
		}
		now := time.Now()
		s.mu.Lock()
		s.aiResults = append([]AIVendorProbeResult{}, results...)
		s.aiEnvelopeError = envErr
		s.aiCheckedAt = &now
		s.mu.Unlock()
		if realNode != "" {
			s.UpsertAICache(realNode, results, envErr, now)
		}
		okCount := 0
		for _, r := range results {
			if r.Status.IsHealthy() {
				okCount++
			}
		}
		partial := ""
		if envErr != nil && *envErr != "" {
			partial = "（部分服务响应超时）"
		}
		s.SetStatus(fmt.Sprintf("详细检测完成：%d/%d 项可用%s", okCount, len(results), partial), okCount < len(results))
	}()
}

func (s *NodeProbeStore) StartDetailedCheck(ruleStore *RuleStore) {
	s.StartDriftCheck(ruleStore)
	s.StartAIProbes(ruleStore)
}

func (s *NodeProbeStore) StartBucketBatch(nodes []string, detailed bool, ruleStore *RuleStore) {
	if len(nodes) == 0 {
		s.SetStatus("当前筛选条件下没有可检测的节点", false)
		return
	}
	s.mu.Lock()
	if s.bucketCancel != nil {
		s.bucketCancel()
	}
	s.bucketRunID++
	runID := s.bucketRunID
	ctx, cancel := context.WithCancel(context.Background())
	s.bucketCancel = cancel
	s.isRunningBucketBatch = true
	s.bucketCompletedCount = 0
	s.bucketTotalCount = len(nodes)
	s.mu.Unlock()

	go func() {
		defer func() {
			s.mu.Lock()
			if s.bucketRunID == runID {
				s.isRunningBucketBatch = false
				s.bucketCancel = nil
				for _, n := range nodes {
					if e, ok := s.bucketEntries[n]; ok {
						e.IsProbingDrift = false
						e.IsProbingAI = false
						s.bucketEntries[n] = e
					}
				}
			}
			s.mu.Unlock()
		}()

		cfg := ruleStore.Config()
		s.RefreshRuntimeInfo(ctx, cfg.ControllerURL, cfg.ControllerSecret)
		if detailed {
			s.RefreshEngineStatus(ctx, cfg.UnlockTestsCustomPath)
		}
		if ctx.Err() != nil {
			return
		}

		s.mu.RLock()
		indices := append([]int{}, s.availableProbeSlotIndices...)
		var enginePath string
		if detailed && s.engineStatus.ResolvedPath != nil {
			enginePath = *s.engineStatus.ResolvedPath
		}
		s.mu.RUnlock()

		var listening []int
		for _, idx := range indices {
			if IsLoopbackPortListening(ProbePort(idx), 250*time.Millisecond) {
				listening = append(listening, idx)
			}
		}
		if len(listening) == 0 {
			s.mu.Lock()
			s.silentProbeListenersReady = false
			s.statusMessage = "尚未启用无感检测通道，请先点击「立即升级」。"
			s.statusIsError = true
			s.mu.Unlock()
			return
		}
		if detailed && enginePath == "" {
			s.SetStatus("尚未下载详细检测组件，请先点击「下载并检测」。", true)
			return
		}

		concurrency := 4
		if detailed {
			concurrency = 2
		}
		if len(listening) < concurrency {
			concurrency = len(listening)
		}
		activeSlots := listening[:concurrency]
		client := NewClashControllerClient(cfg.ControllerURL, cfg.ControllerSecret, 3*time.Second)
		driftCfg := LoadOrCreateDriftConfig(s.dataDir)
		s.mu.Lock()
		s.driftConfig = driftCfg
		s.mu.Unlock()

		queue := make(chan string, len(nodes))
		for _, n := range nodes {
			queue <- n
		}
		close(queue)

		s.SetStatus(fmt.Sprintf("正在后台无感检测 %d 个节点（不影响当前上网）...", len(nodes)), false)

		var wg sync.WaitGroup
		for _, slotIdx := range activeSlots {
			wg.Add(1)
			go func(slot int) {
				defer wg.Done()
				slotGroup := ProbeGroupName(slot)
				slotProxy := ProbeProxyURL(slot)
				defer func() {
					bgCtx, bgCancel := context.WithTimeout(context.Background(), 2*time.Second)
					defer bgCancel()
					_ = client.SelectProxy(bgCtx, slotGroup, "DIRECT")
				}()
				for nodeName := range queue {
					if ctx.Err() != nil {
						return
					}
					s.mu.Lock()
					e := s.bucketEntries[nodeName]
					e.NodeName = nodeName
					e.IsProbingDrift = true
					e.IsProbingAI = detailed && enginePath != ""
					e.ErrorMessage = nil
					if e.AIResults == nil {
						e.AIResults = []AIVendorProbeResult{}
					}
					s.bucketEntries[nodeName] = e
					s.mu.Unlock()

					if err := client.SelectProxy(ctx, slotGroup, nodeName); err != nil {
						s.mu.Lock()
						e := s.bucketEntries[nodeName]
						e.IsProbingDrift = false
						e.IsProbingAI = false
						e.ErrorMessage = strPtr(err.Error())
						s.bucketEntries[nodeName] = e
						s.bucketCompletedCount++
						s.mu.Unlock()
						continue
					}

					report, err := RunDriftProbe(ctx, driftCfg, slotProxy, nodeName, "probe", 10*time.Second)
					if err != nil {
						s.mu.Lock()
						e := s.bucketEntries[nodeName]
						e.IsProbingDrift = false
						e.ErrorMessage = strPtr(err.Error())
						s.bucketEntries[nodeName] = e
						s.mu.Unlock()
					} else {
						s.mu.Lock()
						e := s.bucketEntries[nodeName]
						e.IsProbingDrift = false
						rCopy := report
						e.DriftReport = &rCopy
						s.bucketEntries[nodeName] = e
						s.mu.Unlock()
						s.UpsertDriftCache(nodeName, report)
					}

					if ctx.Err() != nil {
						return
					}
					if detailed && enginePath != "" {
						res, _, envErr, aiErr := s.adapter.RunAIProbes(ctx, enginePath, slotProxy, 45)
						if ctx.Err() == nil {
							if aiErr != nil {
								s.mu.Lock()
								e := s.bucketEntries[nodeName]
								e.IsProbingAI = false
								e.AIEnvelopeError = strPtr(aiErr.Error())
								s.bucketEntries[nodeName] = e
								s.mu.Unlock()
							} else {
								now := time.Now()
								s.UpsertAICache(nodeName, res, envErr, now)
								s.mu.Lock()
								e := s.bucketEntries[nodeName]
								e.IsProbingAI = false
								s.bucketEntries[nodeName] = e
								s.mu.Unlock()
							}
						}
					}

					s.mu.Lock()
					s.bucketCompletedCount++
					s.mu.Unlock()
				}
			}(slotIdx)
		}
		wg.Wait()

		if ctx.Err() == nil {
			s.mu.RLock()
			healthy, issues := 0, 0
			for _, n := range nodes {
				if e, ok := s.bucketEntries[n]; ok {
					switch e.OverallHealth() {
					case HealthHealthy:
						healthy++
					case HealthIssue, HealthDrifted:
						issues++
					}
				}
			}
			s.mu.RUnlock()
			s.SetStatus(fmt.Sprintf("批量检测完成：%d 个正常，%d 个存在分流或地区漂移", healthy, issues), issues > 0)
		}
	}()
}

func (s *NodeProbeStore) CancelRunningProbes() {
	s.mu.Lock()
	if s.driftCancel != nil {
		s.driftCancel()
		s.driftCancel = nil
	}
	if s.aiCancel != nil {
		s.aiCancel()
		s.aiCancel = nil
	}
	if s.bucketCancel != nil {
		s.bucketCancel()
		s.bucketCancel = nil
	}
	s.isRunningDrift = false
	s.isRunningAI = false
	s.isRunningBucketBatch = false
	for k, e := range s.bucketEntries {
		e.IsProbingDrift = false
		e.IsProbingAI = false
		s.bucketEntries[k] = e
	}
	s.statusMessage = "已取消检测任务"
	s.statusIsError = false
	s.mu.Unlock()
}

// MARK: - External Engine Management

func (s *NodeProbeStore) StartDownloadEngine(ruleStore *RuleStore) {
	s.mu.Lock()
	if s.isDownloadingEngine {
		s.mu.Unlock()
		return
	}
	s.isDownloadingEngine = true
	s.statusMessage = "正在下载详细检测组件（约 13 MB）..."
	s.statusIsError = false
	s.mu.Unlock()

	go func() {
		defer func() {
			s.mu.Lock()
			s.isDownloadingEngine = false
			s.mu.Unlock()
		}()
		cfg := ruleStore.Config()
		proxyURL := s.EffectiveProxyURL(cfg.ProbeProxyOverride)
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
		defer cancel()
		status, err := DownloadAndInstallEngine(ctx, s.dataDir, proxyURL, cfg.UnlockTestsCustomDownloadURL)
		if err != nil {
			s.SetStatus("下载检测组件失败："+err.Error(), true)
			return
		}
		ver := ""
		if status.VersionText != nil {
			ver = *status.VersionText
		}
		s.mu.Lock()
		s.engineStatus = status
		s.statusMessage = "检测组件已就绪 " + ver
		s.statusIsError = false
		s.mu.Unlock()
	}()
}

func (s *NodeProbeStore) RollbackEngine(ctx context.Context) error {
	status, err := RollbackEngineToBackup(ctx, s.dataDir)
	if err != nil {
		s.SetStatus("回滚失败："+err.Error(), true)
		return err
	}
	ver := ""
	if status.VersionText != nil {
		ver = *status.VersionText
	}
	s.mu.Lock()
	s.engineStatus = status
	s.statusMessage = "已回滚到上一版本 " + ver
	s.statusIsError = false
	s.mu.Unlock()
	return nil
}

func (s *NodeProbeStore) SetCustomEnginePath(ctx context.Context, path string, ruleStore *RuleStore) {
	cleaned := CleanPastedPath(path)
	ruleStore.mu.Lock()
	ruleStore.config.UnlockTestsCustomPath = cleaned
	_ = ruleStore.saveConfigLocked()
	ruleStore.mu.Unlock()

	s.RefreshEngineStatus(ctx, cleaned)
	if cleaned == "" {
		s.SetStatus("已清除自定义路径，恢复自动查找", false)
		return
	}
	s.mu.RLock()
	installed := s.engineStatus.IsInstalled
	s.mu.RUnlock()
	if installed {
		s.SetStatus("已切换为自定义检测组件", false)
	} else {
		s.SetStatus("指定路径无法运行，已恢复自动查找", true)
	}
}

func (s *NodeProbeStore) SetProxyOverride(proxyURL string, ruleStore *RuleStore) {
	ruleStore.mu.Lock()
	ruleStore.config.ProbeProxyOverride = strings.TrimSpace(proxyURL)
	_ = ruleStore.saveConfigLocked()
	ruleStore.mu.Unlock()
}
