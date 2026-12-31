package core

import (
	"encoding/json"
	"fmt"
	"strings"
	"time"
)

// MARK: - App Rules

type AppMatchMode string

const (
	MatchProcessPathWildcard AppMatchMode = "PROCESS-PATH-WILDCARD"
	MatchProcessName         AppMatchMode = "PROCESS-NAME"
	MatchProcessPath         AppMatchMode = "PROCESS-PATH"
	MatchProcessNameWildcard AppMatchMode = "PROCESS-NAME-WILDCARD"
	MatchProcessNameRegex    AppMatchMode = "PROCESS-NAME-REGEX"
	MatchProcessPathRegex    AppMatchMode = "PROCESS-PATH-REGEX"
)

func (m AppMatchMode) DisplayName() string {
	switch m {
	case MatchProcessPathWildcard:
		return "整包路径通配（推荐）"
	case MatchProcessName:
		return "进程名精确匹配"
	case MatchProcessPath:
		return "完整路径精确匹配"
	case MatchProcessNameWildcard:
		return "进程名通配"
	case MatchProcessNameRegex:
		return "进程名正则"
	case MatchProcessPathRegex:
		return "路径正则"
	default:
		return string(m)
	}
}

type SubConditionKind string

const (
	SubDomain        SubConditionKind = "DOMAIN"
	SubDomainSuffix  SubConditionKind = "DOMAIN-SUFFIX"
	SubDomainKeyword SubConditionKind = "DOMAIN-KEYWORD"
	SubIPCIDR        SubConditionKind = "IP-CIDR"
	SubIPCIDR6       SubConditionKind = "IP-CIDR6"
	SubDSTPort       SubConditionKind = "DST-PORT"
	SubNetwork       SubConditionKind = "NETWORK"
)

func (k SubConditionKind) SupportsNoResolve() bool {
	return k == SubIPCIDR || k == SubIPCIDR6
}

type AppSubCondition struct {
	ID        string           `json:"id"`
	Kind      SubConditionKind `json:"kind"`
	Value     string           `json:"value"`
	Negated   bool             `json:"negated"`
	NoResolve bool             `json:"noResolve"`
}

type AppRule struct {
	ID            string            `json:"id"`
	DisplayName   string            `json:"displayName"`
	AppBundlePath *string           `json:"appBundlePath,omitempty"`
	MatchMode     AppMatchMode      `json:"matchMode"`
	Content       string            `json:"content"`
	Target        string            `json:"target"`
	Enabled       bool              `json:"enabled"`
	Note          string            `json:"note"`
	SubConditions []AppSubCondition `json:"subConditions"`
}

func (r *AppRule) Normalize() {
	if r.SubConditions == nil {
		r.SubConditions = []AppSubCondition{}
	}
}

func (r AppRule) Equal(other AppRule) bool {
	if r.ID != other.ID ||
		r.DisplayName != other.DisplayName ||
		r.MatchMode != other.MatchMode ||
		r.Content != other.Content ||
		r.Target != other.Target ||
		r.Enabled != other.Enabled ||
		r.Note != other.Note {
		return false
	}
	if (r.AppBundlePath == nil) != (other.AppBundlePath == nil) {
		return false
	}
	if r.AppBundlePath != nil && *r.AppBundlePath != *other.AppBundlePath {
		return false
	}
	if len(r.SubConditions) != len(other.SubConditions) {
		return false
	}
	for i := range r.SubConditions {
		if r.SubConditions[i] != other.SubConditions[i] {
			return false
		}
	}
	return true
}

// MARK: - General Rules

type GeneralRuleCategory string

const (
	CategoryDomain       GeneralRuleCategory = "domain"
	CategoryIP           GeneralRuleCategory = "ip"
	CategoryPortAndLogic GeneralRuleCategory = "portAndLogic"
)

type GeneralRuleAction string

const (
	ActionDomain         GeneralRuleAction = "DOMAIN"
	ActionDomainSuffix   GeneralRuleAction = "DOMAIN-SUFFIX"
	ActionDomainKeyword  GeneralRuleAction = "DOMAIN-KEYWORD"
	ActionDomainWildcard GeneralRuleAction = "DOMAIN-WILDCARD"
	ActionDomainRegex    GeneralRuleAction = "DOMAIN-REGEX"
	ActionGeosite        GeneralRuleAction = "GEOSITE"

	ActionIPCIDR    GeneralRuleAction = "IP-CIDR"
	ActionIPCIDR6   GeneralRuleAction = "IP-CIDR6"
	ActionIPASN     GeneralRuleAction = "IP-ASN"
	ActionGeoIP     GeneralRuleAction = "GEOIP"
	ActionSrcIPCIDR GeneralRuleAction = "SRC-IP-CIDR"

	ActionDSTPort GeneralRuleAction = "DST-PORT"
	ActionSrcPort GeneralRuleAction = "SRC-PORT"
	ActionNetwork GeneralRuleAction = "NETWORK"
	ActionAND     GeneralRuleAction = "AND"
	ActionOR      GeneralRuleAction = "OR"
	ActionNOT     GeneralRuleAction = "NOT"
)

func (a GeneralRuleAction) Category() GeneralRuleCategory {
	switch a {
	case ActionDomain, ActionDomainSuffix, ActionDomainKeyword, ActionDomainWildcard, ActionDomainRegex, ActionGeosite:
		return CategoryDomain
	case ActionIPCIDR, ActionIPCIDR6, ActionIPASN, ActionGeoIP, ActionSrcIPCIDR:
		return CategoryIP
	default:
		return CategoryPortAndLogic
	}
}

func (a GeneralRuleAction) SupportsNoResolve() bool {
	switch a {
	case ActionIPCIDR, ActionIPCIDR6, ActionIPASN, ActionGeoIP, ActionSrcIPCIDR:
		return true
	default:
		return false
	}
}

func (a GeneralRuleAction) SupportsSrc() bool {
	switch a {
	case ActionIPCIDR, ActionIPCIDR6, ActionGeoIP, ActionIPASN:
		return true
	default:
		return false
	}
}

type GeneralRule struct {
	ID        string            `json:"id"`
	Action    GeneralRuleAction `json:"action"`
	Content   string            `json:"content"`
	Target    string            `json:"target"`
	NoResolve bool              `json:"noResolve"`
	Src       bool              `json:"src"`
	Enabled   bool              `json:"enabled"`
	Note      string            `json:"note"`
}

// MARK: - Persisted App Config

var DefaultBuiltInTargets = []string{"REJECT-DROP", "REJECT", "DIRECT"}

const (
	DefaultControllerURL = "http://127.0.0.1:9090"
	DefaultNodeSlotCount = 16
)

type PersistedConfig struct {
	ControllerURL                   string         `json:"controllerURL"`
	ControllerSecret                string         `json:"controllerSecret"`
	BucketOrder                     []string       `json:"bucketOrder"`
	AppRules                        []AppRule      `json:"appRules"`
	GeneralRules                    []GeneralRule  `json:"generalRules"`
	CloseAffectedConnectionsOnApply bool           `json:"closeAffectedConnectionsOnApply"`
	ProbeProxyOverride              string         `json:"probeProxyOverride"`
	UnlockTestsCustomPath           string         `json:"unlockTestsCustomPath"`
	UnlockTestsCustomDownloadURL    string         `json:"unlockTestsCustomDownloadURL"`
	NodeSlotCount                   int            `json:"nodeSlotCount"`
	NodeSlotAssignments             map[string]int `json:"nodeSlotAssignments"`
}

func DefaultPersistedConfig() PersistedConfig {
	order := make([]string, len(DefaultBuiltInTargets))
	copy(order, DefaultBuiltInTargets)
	return PersistedConfig{
		ControllerURL:                   DefaultControllerURL,
		ControllerSecret:                "",
		BucketOrder:                     order,
		AppRules:                        []AppRule{},
		GeneralRules:                    []GeneralRule{},
		CloseAffectedConnectionsOnApply: true,
		ProbeProxyOverride:              "",
		UnlockTestsCustomPath:           "",
		UnlockTestsCustomDownloadURL:    "",
		NodeSlotCount:                   DefaultNodeSlotCount,
		NodeSlotAssignments:             map[string]int{},
	}
}

func (c *PersistedConfig) Normalize() {
	if c.BucketOrder == nil {
		c.BucketOrder = append([]string{}, DefaultBuiltInTargets...)
	}
	if c.AppRules == nil {
		c.AppRules = []AppRule{}
	}
	for i := range c.AppRules {
		c.AppRules[i].Normalize()
	}
	if c.GeneralRules == nil {
		c.GeneralRules = []GeneralRule{}
	}
	if c.NodeSlotCount < 1 {
		c.NodeSlotCount = DefaultNodeSlotCount
	}
	if c.NodeSlotAssignments == nil {
		c.NodeSlotAssignments = map[string]int{}
	}
}

func (c *PersistedConfig) UnmarshalJSON(data []byte) error {
	// Start with Swift-compatible defaults so legacy rules.json files deserialize identically.
	defaults := DefaultPersistedConfig()
	type rawConfig struct {
		ControllerURL                   *string        `json:"controllerURL"`
		ControllerSecret                *string        `json:"controllerSecret"`
		BucketOrder                     *[]string      `json:"bucketOrder"`
		AppRules                        *[]AppRule     `json:"appRules"`
		GeneralRules                    *[]GeneralRule `json:"generalRules"`
		CloseAffectedConnectionsOnApply *bool          `json:"closeAffectedConnectionsOnApply"`
		ProbeProxyOverride              *string        `json:"probeProxyOverride"`
		UnlockTestsCustomPath           *string        `json:"unlockTestsCustomPath"`
		UnlockTestsCustomDownloadURL    *string        `json:"unlockTestsCustomDownloadURL"`
		NodeSlotCount                   *int           `json:"nodeSlotCount"`
		NodeSlotAssignments             map[string]int `json:"nodeSlotAssignments"`
	}
	var raw rawConfig
	if err := json.Unmarshal(data, &raw); err != nil {
		return err
	}
	if raw.ControllerURL != nil {
		defaults.ControllerURL = *raw.ControllerURL
	}
	if raw.ControllerSecret != nil {
		defaults.ControllerSecret = *raw.ControllerSecret
	}
	if raw.BucketOrder != nil {
		defaults.BucketOrder = *raw.BucketOrder
	}
	if raw.AppRules != nil {
		defaults.AppRules = *raw.AppRules
	}
	if raw.GeneralRules != nil {
		defaults.GeneralRules = *raw.GeneralRules
	}
	if raw.CloseAffectedConnectionsOnApply != nil {
		defaults.CloseAffectedConnectionsOnApply = *raw.CloseAffectedConnectionsOnApply
	}
	if raw.ProbeProxyOverride != nil {
		defaults.ProbeProxyOverride = *raw.ProbeProxyOverride
	}
	if raw.UnlockTestsCustomPath != nil {
		defaults.UnlockTestsCustomPath = *raw.UnlockTestsCustomPath
	}
	if raw.UnlockTestsCustomDownloadURL != nil {
		defaults.UnlockTestsCustomDownloadURL = *raw.UnlockTestsCustomDownloadURL
	}
	if raw.NodeSlotCount != nil && *raw.NodeSlotCount >= 1 {
		defaults.NodeSlotCount = *raw.NodeSlotCount
	}
	if raw.NodeSlotAssignments != nil {
		defaults.NodeSlotAssignments = raw.NodeSlotAssignments
	}
	defaults.Normalize()
	*c = defaults
	return nil
}

func (c PersistedConfig) Clone() PersistedConfig {
	data, _ := json.Marshal(c)
	var out PersistedConfig
	_ = json.Unmarshal(data, &out)
	out.Normalize()
	return out
}

// MARK: - Runtime / UI Discovery Models

type AppChildProcess struct {
	Name           string `json:"name"`
	ExecutableName string `json:"executableName"`
	ExecutablePath string `json:"executablePath"`
	PIDs           []int  `json:"pids"`
	ParentPID      int    `json:"parentPid"`
	ParentName     string `json:"parentName"`
	IsRunning      bool   `json:"isRunning"`
	HasWindow      bool   `json:"hasWindow"`
}

type InstalledApp struct {
	ID                  string            `json:"id"`
	Name                string            `json:"name"`
	BundlePath          string            `json:"bundlePath"`
	BundleIdentifier    *string           `json:"bundleIdentifier,omitempty"`
	ExecutableName      *string           `json:"executableName,omitempty"`
	ExecutablePath      *string           `json:"executablePath,omitempty"`
	WildcardPath        string            `json:"wildcardPath"`
	IsRunning           bool              `json:"isRunning"`
	Source              string            `json:"source"`
	IsSharedDirectory   bool              `json:"isSharedDirectory"`
	HasWindow           bool              `json:"hasWindow"`
	RunningProcessCount int               `json:"runningProcessCount"`
	ChildProcesses      []AppChildProcess `json:"childProcesses"`
}

type RunningProcessEntry struct {
	ID                string            `json:"id"`
	Name              string            `json:"name"`
	ExecutableName    string            `json:"executableName"`
	ExecutablePath    string            `json:"executablePath"`
	AppRoot           string            `json:"appRoot"`
	IsSharedDirectory bool              `json:"isSharedDirectory"`
	PIDs              []int             `json:"pids"`
	ParentPID         int               `json:"parentPid"`
	ParentName        string            `json:"parentName"`
	HasWindow         bool              `json:"hasWindow"`
	IsSystemNoise     bool              `json:"isSystemNoise"`
	Children          []AppChildProcess `json:"children"`
}

type ClashConnection struct {
	ID              string   `json:"id"`
	Process         string   `json:"process"`
	ProcessPath     string   `json:"processPath"`
	Network         string   `json:"network"`
	Host            string   `json:"host"`
	DestinationIP   string   `json:"destinationIP"`
	DestinationPort string   `json:"destinationPort"`
	Rule            string   `json:"rule"`
	RulePayload     string   `json:"rulePayload"`
	Chains          []string `json:"chains"`
	UploadBytes     int64    `json:"uploadBytes"`
	DownloadBytes   int64    `json:"downloadBytes"`
}

func (c ClashConnection) DisplayDestination() string {
	dest := c.Host
	if dest == "" {
		dest = c.DestinationIP
	}
	if c.DestinationPort == "" {
		return dest
	}
	return dest + ":" + c.DestinationPort
}

type RuleProviderInfo struct {
	Name      string  `json:"name"`
	Behavior  string  `json:"behavior"`
	RuleCount int     `json:"ruleCount"`
	UpdatedAt *string `json:"updatedAt,omitempty"`
}

type ProxyTargets struct {
	Groups []string `json:"groups"`
	Nodes  []string `json:"nodes"`
}

type ProxyGroupDetail struct {
	Name string   `json:"name"`
	Type string   `json:"type"`
	Now  *string  `json:"now,omitempty"`
	All  []string `json:"all"`
}

type ClashRuntimeInfo struct {
	Mode            string   `json:"mode"`
	FindProcessMode string   `json:"findProcessMode"`
	MixedPort       int      `json:"mixedPort"`
	HTTPPort        int      `json:"httpPort"`
	SocksPort       int      `json:"socksPort"`
	ActiveExitChain []string `json:"activeExitChain"`
	ActiveNodeName  string   `json:"activeNodeName"`
}

func (r *ClashRuntimeInfo) DefaultHTTPProxyURL() string {
	if r == nil {
		return ""
	}
	if r.MixedPort > 0 {
		return fmt.Sprintf("http://127.0.0.1:%d", r.MixedPort)
	}
	if r.HTTPPort > 0 {
		return fmt.Sprintf("http://127.0.0.1:%d", r.HTTPPort)
	}
	return ""
}

// MARK: - L1 Drift Probe Models

type DriftProbeKind string

const (
	ProbeKindCloudflareTrace    DriftProbeKind = "cloudflareTrace"
	ProbeKindGoogleTermsCountry DriftProbeKind = "googleTermsCountry"
	ProbeKindGeminiRegion       DriftProbeKind = "geminiRegion"
)

type DriftProbeDefinition struct {
	ID         string         `json:"id"`
	Name       string         `json:"name"`
	Kind       DriftProbeKind `json:"kind"`
	URL        string         `json:"url"`
	IsBaseline bool           `json:"isBaseline"`
	Enabled    bool           `json:"enabled"`
}

type DriftProbeConfig struct {
	SchemaVersion int                    `json:"schemaVersion"`
	Probes        []DriftProbeDefinition `json:"probes"`
}

func DefaultDriftProbeConfig() DriftProbeConfig {
	return DriftProbeConfig{
		SchemaVersion: 1,
		Probes: []DriftProbeDefinition{
			{
				ID:         "cf-main",
				Name:       "主出口 (Cloudflare)",
				Kind:       ProbeKindCloudflareTrace,
				URL:        "https://www.cloudflare.com/cdn-cgi/trace",
				IsBaseline: true,
				Enabled:    true,
			},
			{
				ID:      "chatgpt-trace",
				Name:    "ChatGPT",
				Kind:    ProbeKindCloudflareTrace,
				URL:     "https://chatgpt.com/cdn-cgi/trace",
				Enabled: true,
			},
			{
				ID:      "openai-trace",
				Name:    "OpenAI",
				Kind:    ProbeKindCloudflareTrace,
				URL:     "https://openai.com/cdn-cgi/trace",
				Enabled: true,
			},
			{
				ID:      "claude-trace",
				Name:    "Claude",
				Kind:    ProbeKindCloudflareTrace,
				URL:     "https://claude.ai/cdn-cgi/trace",
				Enabled: true,
			},
			{
				ID:      "perplexity-trace",
				Name:    "Perplexity",
				Kind:    ProbeKindCloudflareTrace,
				URL:     "https://perplexity.ai/cdn-cgi/trace",
				Enabled: true,
			},
			{
				ID:      "google-terms",
				Name:    "Google 归属地区",
				Kind:    ProbeKindGoogleTermsCountry,
				URL:     "https://policies.google.com/terms",
				Enabled: true,
			},
			{
				ID:      "gemini-app",
				Name:    "Gemini 识别地区",
				Kind:    ProbeKindGeminiRegion,
				URL:     "https://gemini.google.com/app",
				Enabled: true,
			},
		},
	}
}

type DriftProbeItemResult struct {
	ID              string         `json:"id"`
	Name            string         `json:"name"`
	URL             string         `json:"url"`
	Kind            DriftProbeKind `json:"kind"`
	Succeeded       bool           `json:"succeeded"`
	HTTPStatus      *int           `json:"httpStatus,omitempty"`
	LatencyMs       int            `json:"latencyMs"`
	EgressIP        *string        `json:"egressIP,omitempty"`
	CountryCode     *string        `json:"countryCode,omitempty"`
	RawCountryLabel *string        `json:"rawCountryLabel,omitempty"`
	Colo            *string        `json:"colo,omitempty"`
	Warp            *string        `json:"warp,omitempty"`
	IsBaseline      bool           `json:"isBaseline"`
	IsSplitRouted   bool           `json:"isSplitRouted"`
	IsDrifted       bool           `json:"isDrifted"`
	ErrorMessage    *string        `json:"errorMessage,omitempty"`
}

type DriftDiagnosisSummary struct {
	CheckedAt                  time.Time              `json:"checkedAt"`
	ProxyURL                   string                 `json:"proxyURL"`
	ActiveNodeName             string                 `json:"activeNodeName"`
	ActiveMode                 string                 `json:"activeMode"`
	BaselineIP                 *string                `json:"baselineIP,omitempty"`
	BaselineCountry            *string                `json:"baselineCountry,omitempty"`
	HasSplitRouting            bool                   `json:"hasSplitRouting"`
	HasCrossRegionSplitRouting bool                   `json:"hasCrossRegionSplitRouting"`
	SplitEgressIPs             []string               `json:"splitEgressIPs"`
	IsGoogleRestrictedToCN     bool                   `json:"isGoogleRestrictedToCN"`
	HasRegionDrift             bool                   `json:"hasRegionDrift"`
	DistinctCountries          []string               `json:"distinctCountries"`
	Headline                   string                 `json:"headline"`
	Items                      []DriftProbeItemResult `json:"items"`
}

func (s *DriftDiagnosisSummary) IsHealthy() bool {
	if s == nil {
		return false
	}
	if s.HasSplitRouting || s.IsGoogleRestrictedToCN || s.HasRegionDrift {
		return false
	}
	for _, it := range s.Items {
		if it.Succeeded {
			return true
		}
	}
	return false
}

// MARK: - L2 External AI Vendor Probe Models

type AIVendorProbeStatus string

const (
	AIStatusYes          AIVendorProbeStatus = "yes"
	AIStatusNo           AIVendorProbeStatus = "no"
	AIStatusBanned       AIVendorProbeStatus = "banned"
	AIStatusRestricted   AIVendorProbeStatus = "restricted"
	AIStatusRateLimited  AIVendorProbeStatus = "rateLimited"
	AIStatusNetworkError AIVendorProbeStatus = "networkError"
	AIStatusUnknown      AIVendorProbeStatus = "unknown"
)

func (s AIVendorProbeStatus) DisplayName() string {
	switch s {
	case AIStatusYes:
		return "可用"
	case AIStatusNo:
		return "不可用"
	case AIStatusBanned:
		return "已封禁"
	case AIStatusRestricted:
		return "受限"
	case AIStatusRateLimited:
		return "限流 (429)"
	case AIStatusNetworkError:
		return "网络错误"
	default:
		return "未知"
	}
}

func (s AIVendorProbeStatus) IsHealthy() bool {
	return s == AIStatusYes
}

type AIVendorProbeResult struct {
	ID         string              `json:"id"`
	Name       string              `json:"name"`
	Status     AIVendorProbeStatus `json:"status"`
	Region     *string             `json:"region,omitempty"`
	UnlockType *string             `json:"unlockType,omitempty"`
	Info       *string             `json:"info,omitempty"`
	Error      *string             `json:"error,omitempty"`
	IPVersion  *string             `json:"ipVersion,omitempty"`
}

// MARK: - External Engine Status

type ExternalEngineSource string

const (
	EngineManagedTools ExternalEngineSource = "managedTools"
	EngineSystemPath   ExternalEngineSource = "systemPath"
	EngineCustomPath   ExternalEngineSource = "customPath"
	EngineNotInstalled ExternalEngineSource = "notInstalled"
)

type ExternalEngineStatus struct {
	IsInstalled        bool                 `json:"isInstalled"`
	ResolvedPath       *string              `json:"resolvedPath,omitempty"`
	Source             ExternalEngineSource `json:"source"`
	VersionText        *string              `json:"versionText,omitempty"`
	HasBackup          bool                 `json:"hasBackup"`
	Architecture       string               `json:"architecture"`
	DefaultDownloadURL string               `json:"defaultDownloadURL"`
}

// MARK: - Bucket-Level Detection Models

type ProbeDotState string

const (
	DotUnknown ProbeDotState = "unknown"
	DotOK      ProbeDotState = "ok"
	DotWarn    ProbeDotState = "warn"
	DotBad     ProbeDotState = "bad"
)

type BucketNodeHealth string

const (
	HealthIdle    BucketNodeHealth = "idle"
	HealthProbing BucketNodeHealth = "probing"
	HealthHealthy BucketNodeHealth = "healthy"
	HealthDrifted BucketNodeHealth = "drifted"
	HealthIssue   BucketNodeHealth = "issue"
	HealthFailed  BucketNodeHealth = "failed"
)

type NodeBucketEntryState struct {
	NodeName        string                 `json:"nodeName"`
	IsCurrentActive bool                   `json:"isCurrentActive"`
	IsProbingDrift  bool                   `json:"isProbingDrift"`
	IsProbingAI     bool                   `json:"isProbingAI"`
	DriftReport     *DriftDiagnosisSummary `json:"driftReport,omitempty"`
	AIResults       []AIVendorProbeResult  `json:"aiResults"`
	AIEnvelopeError *string                `json:"aiEnvelopeError,omitempty"`
	AICheckedAt     *time.Time             `json:"aiCheckedAt,omitempty"`
	ErrorMessage    *string                `json:"errorMessage,omitempty"`
}

func (e NodeBucketEntryState) IsProbing() bool {
	return e.IsProbingDrift || e.IsProbingAI
}

func (e NodeBucketEntryState) OverallHealth() BucketNodeHealth {
	if e.IsProbing() {
		return HealthProbing
	}
	if e.DriftReport != nil {
		anyOK := false
		for _, it := range e.DriftReport.Items {
			if it.Succeeded {
				anyOK = true
				break
			}
		}
		if !anyOK {
			return HealthFailed
		}
		if e.DriftReport.IsGoogleRestrictedToCN || e.DriftReport.HasCrossRegionSplitRouting {
			return HealthIssue
		}
		if e.DriftReport.HasSplitRouting || e.DriftReport.HasRegionDrift {
			return HealthDrifted
		}
		return HealthHealthy
	}
	if e.ErrorMessage != nil {
		return HealthFailed
	}
	return HealthIdle
}

func (e NodeBucketEntryState) SplitState() ProbeDotState {
	if e.DriftReport == nil {
		return DotUnknown
	}
	anyOK := false
	for _, it := range e.DriftReport.Items {
		if it.Succeeded {
			anyOK = true
			break
		}
	}
	if !anyOK {
		return DotUnknown
	}
	if !e.DriftReport.HasSplitRouting {
		return DotOK
	}
	if e.DriftReport.HasCrossRegionSplitRouting {
		return DotBad
	}
	return DotWarn
}

func (e NodeBucketEntryState) GoogleState() ProbeDotState {
	if e.DriftReport == nil {
		return DotUnknown
	}
	for _, it := range e.DriftReport.Items {
		if it.Kind != ProbeKindGoogleTermsCountry {
			continue
		}
		if !it.Succeeded {
			return DotUnknown
		}
		label := ""
		if it.RawCountryLabel != nil {
			label = strings.ToLower(*it.RawCountryLabel)
		}
		cc := ""
		if it.CountryCode != nil {
			cc = strings.ToUpper(*it.CountryCode)
		}
		if cc == "CN" || strings.Contains(label, "china") || strings.Contains(label, "中国") {
			return DotBad
		}
		if it.IsDrifted {
			return DotWarn
		}
		return DotOK
	}
	return DotUnknown
}

func (e NodeBucketEntryState) GeminiState() ProbeDotState {
	for _, ai := range e.AIResults {
		if !strings.Contains(strings.ToLower(ai.Name), "gemini") {
			continue
		}
		switch ai.Status {
		case AIStatusBanned, AIStatusNo:
			return DotBad
		case AIStatusYes:
			if e.DriftReport != nil && e.DriftReport.BaselineCountry != nil && ai.Region != nil {
				if strings.ToUpper(*e.DriftReport.BaselineCountry) != strings.ToUpper(*ai.Region) {
					return DotWarn
				}
			}
			return DotOK
		case AIStatusRestricted, AIStatusRateLimited:
			return DotWarn
		}
	}
	if e.DriftReport == nil {
		return DotUnknown
	}
	for _, it := range e.DriftReport.Items {
		if it.Kind != ProbeKindGeminiRegion {
			continue
		}
		if !it.Succeeded {
			return DotBad
		}
		if it.IsDrifted {
			return DotWarn
		}
		return DotOK
	}
	return DotUnknown
}

func (e NodeBucketEntryState) BestLatencyMs() *int {
	if e.DriftReport == nil {
		return nil
	}
	for _, it := range e.DriftReport.Items {
		if it.IsBaseline && it.Succeeded {
			v := it.LatencyMs
			return &v
		}
	}
	var best *int
	for _, it := range e.DriftReport.Items {
		if !it.Succeeded {
			continue
		}
		if best == nil || it.LatencyMs < *best {
			v := it.LatencyMs
			best = &v
		}
	}
	return best
}

func (e NodeBucketEntryState) RegionSummary() string {
	if e.DriftReport == nil || len(e.DriftReport.DistinctCountries) == 0 {
		return ""
	}
	return strings.Join(e.DriftReport.DistinctCountries, "/")
}

func (e NodeBucketEntryState) AIHealthySummary() string {
	if len(e.AIResults) == 0 {
		return ""
	}
	ok := 0
	for _, r := range e.AIResults {
		if r.Status.IsHealthy() {
			ok++
		}
	}
	return fmt.Sprintf("%d/%d", ok, len(e.AIResults))
}

var infoPlaceholderKeywords = []string{
	"剩余流量", "套餐到期", "到期：", "到期:", "官网", "网址", "直连地址",
	"tg群", "telegram群", "电报", "邀请好友", "返佣", "无法使用", "请升级",
	"只有新加坡", "流量重置", "距离下次重置", "更新订阅",
}

func IsLikelyInfoPlaceholderNode(name string) bool {
	lower := strings.ToLower(name)
	for _, kw := range infoPlaceholderKeywords {
		if strings.Contains(lower, kw) {
			return true
		}
	}
	return false
}

// MARK: - Local Probe Cache

type CachedNodeProbeRecord struct {
	NodeName        string                 `json:"nodeName"`
	DriftReport     *DriftDiagnosisSummary `json:"driftReport,omitempty"`
	AIResults       []AIVendorProbeResult  `json:"aiResults"`
	AIEnvelopeError *string                `json:"aiEnvelopeError,omitempty"`
	AICheckedAt     *time.Time             `json:"aiCheckedAt,omitempty"`
	UpdatedAt       time.Time              `json:"updatedAt"`
}

type ProbeCacheFile struct {
	SchemaVersion int                              `json:"schemaVersion"`
	Nodes         map[string]CachedNodeProbeRecord `json:"nodes"`
}

func strPtr(s string) *string { return &s }
func intPtr(i int) *int       { return &i }
