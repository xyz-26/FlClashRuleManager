package core

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"

	"golang.org/x/net/proxy"
)

const (
	DriftProbeConfigFileName = "drift-probes.json"
	defaultDriftUserAgent    = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

func DriftConfigFilePath(dataDir string) string {
	return filepath.Join(dataDir, DriftProbeConfigFileName)
}

func LoadOrCreateDriftConfig(dataDir string) DriftProbeConfig {
	_ = os.MkdirAll(dataDir, 0o755)
	path := DriftConfigFilePath(dataDir)
	data, err := os.ReadFile(path)
	if err == nil {
		var cfg DriftProbeConfig
		if err := json.Unmarshal(data, &cfg); err == nil && len(cfg.Probes) > 0 {
			migrated := false
			for i := range cfg.Probes {
				if cfg.Probes[i].ID == "google-terms" && strings.Contains(cfg.Probes[i].Name, "送中") {
					cfg.Probes[i].Name = "Google 归属地区"
					migrated = true
				}
			}
			if migrated {
				_ = SaveDriftConfig(cfg, dataDir)
			}
			return cfg
		}
	}
	defaults := DefaultDriftProbeConfig()
	_ = SaveDriftConfig(defaults, dataDir)
	return defaults
}

func SaveDriftConfig(cfg DriftProbeConfig, dataDir string) error {
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return err
	}
	return atomicWriteFile(DriftConfigFilePath(dataDir), data, 0o644)
}

func ResetDriftConfig(dataDir string) (DriftProbeConfig, error) {
	defaults := DefaultDriftProbeConfig()
	if err := SaveDriftConfig(defaults, dataDir); err != nil {
		return defaults, err
	}
	return defaults, nil
}

func MakeProxyClient(proxyURL string, timeout time.Duration) (*http.Client, error) {
	if timeout <= 0 {
		timeout = 10 * time.Second
	}
	transport := &http.Transport{
		DisableKeepAlives: true,
	}
	raw := strings.TrimSpace(proxyURL)
	if raw != "" {
		parsed, err := url.Parse(raw)
		if err != nil || parsed.Host == "" || parsed.Port() == "" {
			return nil, fmt.Errorf("代理地址无效：%s（示例：http://127.0.0.1:7890）", raw)
		}
		scheme := strings.ToLower(parsed.Scheme)
		switch scheme {
		case "http", "https":
			transport.Proxy = http.ProxyURL(parsed)
		case "socks5", "socks", "socks5h":
			dialer, err := proxy.SOCKS5("tcp", parsed.Host, nil, &net.Dialer{Timeout: timeout})
			if err != nil {
				return nil, fmt.Errorf("创建 SOCKS5 代理失败：%w", err)
			}
			transport.DialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
				if cd, ok := dialer.(proxy.ContextDialer); ok {
					return cd.DialContext(ctx, network, addr)
				}
				return dialer.Dial(network, addr)
			}
		default:
			return nil, fmt.Errorf("代理地址无效：%s（示例：http://127.0.0.1:7890）", raw)
		}
	}
	return &http.Client{
		Transport: transport,
		Timeout:   timeout,
	}, nil
}

// MARK: - Pure Parsers

func ParseCloudflareTrace(body string) (ip, loc, colo, warp string) {
	for _, rawLine := range strings.Split(body, "\n") {
		line := strings.TrimSpace(rawLine)
		idx := strings.IndexByte(line, '=')
		if idx < 0 {
			continue
		}
		key := strings.ToLower(line[:idx])
		val := strings.TrimSpace(line[idx+1:])
		if val == "" {
			continue
		}
		switch key {
		case "ip":
			ip = val
		case "loc":
			loc = strings.ToUpper(val)
		case "colo":
			colo = strings.ToUpper(val)
		case "warp":
			warp = val
		}
	}
	return
}

var countryNameToISO = map[string]string{
	"china": "CN", "people's republic of china": "CN", "mainland china": "CN",
	"united states": "US", "united states of america": "US", "usa": "US",
	"france": "FR", "hong kong": "HK", "hong kong sar": "HK",
	"macau": "MO", "macao": "MO", "taiwan": "TW",
	"japan": "JP", "singapore": "SG",
	"south korea": "KR", "republic of korea": "KR", "korea": "KR",
	"united kingdom": "GB", "great britain": "GB", "uk": "GB",
	"germany": "DE", "canada": "CA", "australia": "AU",
	"netherlands": "NL", "the netherlands": "NL", "switzerland": "CH",
	"sweden": "SE", "norway": "NO", "finland": "FI", "denmark": "DK",
	"ireland": "IE", "italy": "IT", "spain": "ES", "portugal": "PT",
	"belgium": "BE", "austria": "AT", "poland": "PL", "india": "IN",
	"indonesia": "ID", "malaysia": "MY", "thailand": "TH", "vietnam": "VN",
	"philippines": "PH", "brazil": "BR", "mexico": "MX", "argentina": "AR",
	"chile": "CL", "turkey": "TR", "turkiye": "TR", "türkiye": "TR",
	"russia": "RU", "ukraine": "UA", "united arab emirates": "AE",
	"israel": "IL", "south africa": "ZA", "new zealand": "NZ",
	"luxembourg": "LU", "czechia": "CZ", "czech republic": "CZ",
}

var iso3ToISO2 = map[string]string{
	"USA": "US", "CHN": "CN", "HKG": "HK", "MAC": "MO", "TWN": "TW",
	"JPN": "JP", "SGP": "SG", "KOR": "KR", "FRA": "FR", "DEU": "DE",
	"GBR": "GB", "CAN": "CA", "AUS": "AU", "NLD": "NL", "CHE": "CH",
	"SWE": "SE", "NOR": "NO", "FIN": "FI", "DNK": "DK", "IRL": "IE",
	"ITA": "IT", "ESP": "ES", "PRT": "PT", "BEL": "BE", "AUT": "AT",
	"POL": "PL", "IND": "IN", "IDN": "ID", "MYS": "MY", "THA": "TH",
	"VNM": "VN", "PHL": "PH", "BRA": "BR", "MEX": "MX", "ARG": "AR",
	"TUR": "TR", "RUS": "RU", "UKR": "UA", "ARE": "AE", "NZL": "NZ",
	"LUX": "LU", "CZE": "CZ",
}

func NormalizeCountryCode(rawLabel string) string {
	raw := strings.TrimSpace(rawLabel)
	if raw == "" {
		return ""
	}
	r := strings.NewReplacer("&amp;", "&", "&#39;", "'", "\u2019", "'")
	cleaned := strings.Trim(strings.TrimSpace(r.Replace(raw)), ".,;:")
	lower := strings.ToLower(cleaned)
	if mapped, ok := countryNameToISO[lower]; ok {
		return mapped
	}
	if len(cleaned) == 2 && unicode.IsLetter(rune(cleaned[0])) && unicode.IsLetter(rune(cleaned[1])) {
		return strings.ToUpper(cleaned)
	}
	if len(cleaned) == 3 {
		if iso2, ok := iso3ToISO2[strings.ToUpper(cleaned)]; ok {
			return iso2
		}
	}
	keys := make([]string, 0, len(countryNameToISO))
	for k := range countryNameToISO {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool { return len(keys[i]) > len(keys[j]) })
	for _, k := range keys {
		if lower == k || strings.HasPrefix(lower, k+" ") {
			return countryNameToISO[k]
		}
	}
	return ""
}

var htmlTagRe = regexp.MustCompile(`<[^>]+>`)

func ParseGoogleTermsCountry(html string) (rawLabel, countryCode string) {
	lower := strings.ToLower(html)
	idx := strings.Index(lower, "country version:")
	if idx < 0 {
		return "", ""
	}
	tail := html[idx+len("country version:"):]
	if len(tail) > 260 {
		tail = tail[:260]
	}
	stripped := htmlTagRe.ReplaceAllString(tail, "|")
	for _, tok := range strings.Split(stripped, "|") {
		t := strings.TrimSpace(tok)
		if t != "" {
			return t, NormalizeCountryCode(t)
		}
	}
	return "", ""
}

var geminiRegionPatterns = []*regexp.Regexp{
	regexp.MustCompile(`vXmutd"\s*:\s*"%\.@\.\\?"([A-Z]{2})\\?"`),
	regexp.MustCompile(`vXmutd\\?"\s*:\s*\\?"%\.@\.\\?"([A-Z]{2})\\?"`),
	regexp.MustCompile(`,2,1,200,"([A-Z]{3})"`),
	regexp.MustCompile(`,2,1,200,\\?"([A-Z]{3})\\?"`),
}

func ParseGeminiRegion(html string) string {
	for _, re := range geminiRegionPatterns {
		m := re.FindStringSubmatch(html)
		if len(m) >= 2 {
			captured := strings.ToUpper(m[1])
			if len(captured) == 2 {
				return captured
			}
			if len(captured) == 3 {
				if iso2, ok := iso3ToISO2[captured]; ok {
					return iso2
				}
				return captured
			}
		}
	}
	return ""
}

// MARK: - Diagnosis Evaluation

func EvaluateDiagnosis(rawItems []DriftProbeItemResult, proxyURL, activeNodeName, activeMode string, checkedAt time.Time) DriftDiagnosisSummary {
	var baseline *DriftProbeItemResult
	for i := range rawItems {
		if rawItems[i].IsBaseline && rawItems[i].Succeeded {
			baseline = &rawItems[i]
			break
		}
	}
	if baseline == nil {
		for i := range rawItems {
			if rawItems[i].Kind == ProbeKindCloudflareTrace && rawItems[i].Succeeded && rawItems[i].EgressIP != nil {
				baseline = &rawItems[i]
				break
			}
		}
	}

	var baselineIP, baselineCountry *string
	if baseline != nil {
		baselineIP = baseline.EgressIP
		baselineCountry = baseline.CountryCode
	}

	splitIPSet := map[string]bool{}
	hasCrossRegionSplit := false
	countrySet := map[string]bool{}
	isGoogleCN := false
	anySucceeded := false

	evaluated := make([]DriftProbeItemResult, len(rawItems))
	for i, item := range rawItems {
		item.IsSplitRouted = false
		item.IsDrifted = false
		if item.Succeeded {
			anySucceeded = true
			if item.CountryCode != nil && *item.CountryCode != "" {
				cc := strings.ToUpper(*item.CountryCode)
				countrySet[cc] = true
				if baselineCountry != nil && *baselineCountry != "" && cc != strings.ToUpper(*baselineCountry) {
					item.IsDrifted = true
				}
			}
			if item.Kind == ProbeKindCloudflareTrace && !item.IsBaseline &&
				item.EgressIP != nil && *item.EgressIP != "" &&
				baselineIP != nil && *baselineIP != "" &&
				*item.EgressIP != *baselineIP {
				item.IsSplitRouted = true
				splitIPSet[*item.EgressIP] = true
				if item.IsDrifted {
					hasCrossRegionSplit = true
				}
			}
			if item.Kind == ProbeKindGoogleTermsCountry {
				cc := ""
				if item.CountryCode != nil {
					cc = strings.ToUpper(*item.CountryCode)
				}
				label := ""
				if item.RawCountryLabel != nil {
					label = strings.ToLower(*item.RawCountryLabel)
				}
				if cc == "CN" || strings.Contains(label, "china") || strings.Contains(label, "中国") {
					isGoogleCN = true
					item.IsDrifted = true
				}
			}
		}
		evaluated[i] = item
	}

	distinctCountries := make([]string, 0, len(countrySet))
	for cc := range countrySet {
		distinctCountries = append(distinctCountries, cc)
	}
	sort.Strings(distinctCountries)

	splitIPs := make([]string, 0, len(splitIPSet))
	for ip := range splitIPSet {
		splitIPs = append(splitIPs, ip)
	}
	sort.Strings(splitIPs)

	hasSplitRouting := len(splitIPs) > 0
	hasRegionDrift := len(distinctCountries) > 1
	if !hasRegionDrift {
		for _, it := range evaluated {
			if it.IsDrifted {
				hasRegionDrift = true
				break
			}
		}
	}

	var issues []string
	if hasCrossRegionSplit {
		issues = append(issues, fmt.Sprintf("跨区域分流（%s）", strings.Join(splitIPs, ", ")))
	} else if hasSplitRouting {
		issues = append(issues, fmt.Sprintf("同区域分流（%s）", strings.Join(splitIPs, ", ")))
	}
	if isGoogleCN {
		issues = append(issues, "Google 识别为中国 (CN)")
	}
	if hasRegionDrift {
		issues = append(issues, fmt.Sprintf("地区不一致（%s）", strings.Join(distinctCountries, " / ")))
	}

	headline := ""
	if !anySucceeded {
		headline = "所有探针请求失败，请检查代理端口与网络连通性"
	} else if len(issues) == 0 {
		ipText := "未知 IP"
		if baselineIP != nil && *baselineIP != "" {
			ipText = *baselineIP
		}
		ccText := "未知地区"
		if baselineCountry != nil && *baselineCountry != "" {
			ccText = *baselineCountry
		}
		headline = fmt.Sprintf("出口一致，未检测到分流或地区漂移（%s · %s）", ipText, ccText)
	} else {
		headline = strings.Join(issues, " · ")
	}

	return DriftDiagnosisSummary{
		CheckedAt:                  checkedAt,
		ProxyURL:                   proxyURL,
		ActiveNodeName:             activeNodeName,
		ActiveMode:                 activeMode,
		BaselineIP:                 baselineIP,
		BaselineCountry:            baselineCountry,
		HasSplitRouting:            hasSplitRouting,
		HasCrossRegionSplitRouting: hasCrossRegionSplit,
		SplitEgressIPs:             splitIPs,
		IsGoogleRestrictedToCN:     isGoogleCN,
		HasRegionDrift:             hasRegionDrift,
		DistinctCountries:          distinctCountries,
		Headline:                   headline,
		Items:                      evaluated,
	}
}

// MARK: - Concurrent Execution

func RunDriftProbe(ctx context.Context, cfg DriftProbeConfig, proxyURL, activeNodeName, activeMode string, timeout time.Duration) (DriftDiagnosisSummary, error) {
	var enabled []DriftProbeDefinition
	for _, p := range cfg.Probes {
		if p.Enabled {
			enabled = append(enabled, p)
		}
	}
	if len(enabled) == 0 {
		return DriftDiagnosisSummary{}, fmt.Errorf("drift-probes.json 中没有已启用的探测项")
	}
	client, err := MakeProxyClient(proxyURL, timeout)
	if err != nil {
		return DriftDiagnosisSummary{}, err
	}
	defer client.CloseIdleConnections()

	results := make([]DriftProbeItemResult, len(enabled))
	var wg sync.WaitGroup
	for i, p := range enabled {
		wg.Add(1)
		go func(idx int, probe DriftProbeDefinition) {
			defer wg.Done()
			results[idx] = runSingleDriftProbe(ctx, client, probe)
		}(i, p)
	}
	wg.Wait()

	return EvaluateDiagnosis(results, proxyURL, activeNodeName, activeMode, time.Now()), nil
}

func runSingleDriftProbe(ctx context.Context, client *http.Client, probe DriftProbeDefinition) DriftProbeItemResult {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, probe.URL, nil)
	if err != nil {
		return DriftProbeItemResult{
			ID: probe.ID, Name: probe.Name, URL: probe.URL, Kind: probe.Kind,
			IsBaseline: probe.IsBaseline, ErrorMessage: strPtr("URL 无效"),
		}
	}
	req.Header.Set("Accept-Language", "en-US,en;q=0.9")
	req.Header.Set("User-Agent", defaultDriftUserAgent)

	start := time.Now()
	resp, err := client.Do(req)
	latency := int(time.Since(start).Milliseconds())
	if err != nil {
		return DriftProbeItemResult{
			ID: probe.ID, Name: probe.Name, URL: probe.URL, Kind: probe.Kind,
			LatencyMs: latency, IsBaseline: probe.IsBaseline, ErrorMessage: strPtr(err.Error()),
		}
	}
	defer resp.Body.Close()
	bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 2*1024*1024))
	body := string(bodyBytes)
	status := resp.StatusCode

	if status < 200 || status > 299 {
		return DriftProbeItemResult{
			ID: probe.ID, Name: probe.Name, URL: probe.URL, Kind: probe.Kind,
			HTTPStatus: intPtr(status), LatencyMs: latency, IsBaseline: probe.IsBaseline,
			ErrorMessage: strPtr(fmt.Sprintf("HTTP %d", status)),
		}
	}

	switch probe.Kind {
	case ProbeKindCloudflareTrace:
		ip, loc, colo, warp := ParseCloudflareTrace(body)
		ok := ip != "" || loc != ""
		item := DriftProbeItemResult{
			ID: probe.ID, Name: probe.Name, URL: probe.URL, Kind: probe.Kind,
			Succeeded: ok, HTTPStatus: intPtr(status), LatencyMs: latency, IsBaseline: probe.IsBaseline,
		}
		if ip != "" {
			item.EgressIP = strPtr(ip)
		}
		if loc != "" {
			item.CountryCode = strPtr(loc)
			item.RawCountryLabel = strPtr(loc)
		}
		if colo != "" {
			item.Colo = strPtr(colo)
		}
		if warp != "" {
			item.Warp = strPtr(warp)
		}
		if !ok {
			item.ErrorMessage = strPtr("未解析到 cdn-cgi/trace 字段")
		}
		return item
	case ProbeKindGoogleTermsCountry:
		rawLabel, cc := ParseGoogleTermsCountry(body)
		ok := rawLabel != "" || cc != ""
		item := DriftProbeItemResult{
			ID: probe.ID, Name: probe.Name, URL: probe.URL, Kind: probe.Kind,
			Succeeded: ok, HTTPStatus: intPtr(status), LatencyMs: latency, IsBaseline: probe.IsBaseline,
		}
		if rawLabel != "" {
			item.RawCountryLabel = strPtr(rawLabel)
		}
		if cc != "" {
			item.CountryCode = strPtr(cc)
		}
		if !ok {
			item.ErrorMessage = strPtr("未找到 Country version 字段")
		}
		return item
	case ProbeKindGeminiRegion:
		cc := ParseGeminiRegion(body)
		ok := cc != ""
		item := DriftProbeItemResult{
			ID: probe.ID, Name: probe.Name, URL: probe.URL, Kind: probe.Kind,
			Succeeded: ok, HTTPStatus: intPtr(status), LatencyMs: latency, IsBaseline: probe.IsBaseline,
		}
		if cc != "" {
			item.CountryCode = strPtr(cc)
			item.RawCountryLabel = strPtr(cc)
		} else {
			item.ErrorMessage = strPtr("未在 Gemini 页面找到地区码")
		}
		return item
	default:
		return DriftProbeItemResult{
			ID: probe.ID, Name: probe.Name, URL: probe.URL, Kind: probe.Kind,
			LatencyMs: latency, IsBaseline: probe.IsBaseline, ErrorMessage: strPtr("未知探针类型"),
		}
	}
}
