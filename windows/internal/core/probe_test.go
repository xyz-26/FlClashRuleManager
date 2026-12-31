package core

import (
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestParseCloudflareTrace(t *testing.T) {
	trace := "fl=1279f68\nh=www.cloudflare.com\nip=104.218.233.77\ncolo=SEA\nloc=us\nwarp=off\n"
	ip, loc, colo, warp := ParseCloudflareTrace(trace)
	if ip != "104.218.233.77" || loc != "US" || colo != "SEA" || warp != "off" {
		t.Fatalf("unexpected parse: ip=%s loc=%s colo=%s warp=%s", ip, loc, colo, warp)
	}
}

func TestParseGoogleTermsCountry(t *testing.T) {
	html := `<div>Country version:</span><span>China</span><span>What’s covered</span></div>`
	raw, cc := ParseGoogleTermsCountry(html)
	if raw != "China" || cc != "CN" {
		t.Fatalf("got raw=%q cc=%q", raw, cc)
	}

	usHTML := `<a data-name="country-version">Country version:</a><p>United States</p>`
	raw, cc = ParseGoogleTermsCountry(usHTML)
	if raw != "United States" || cc != "US" {
		t.Fatalf("got raw=%q cc=%q", raw, cc)
	}
}

func TestParseGeminiRegion(t *testing.T) {
	escaped := `window.WIZ_global_data = {"vXmutd":"%.@.\"FR\",\"ZZ\",\"D8w7IQ\u003d\u003d\"]"};`
	if got := ParseGeminiRegion(escaped); got != "FR" {
		t.Fatalf("got %q, want FR", got)
	}
	fallback := `[1,2,1,200,"USA",0]`
	if got := ParseGeminiRegion(fallback); got != "US" {
		t.Fatalf("got %q, want US", got)
	}
}

func TestEvaluateDiagnosisCases(t *testing.T) {
	now := time.Unix(1_798_600_000, 0)

	// Same-region split -> drifted / warn
	sameItems := []DriftProbeItemResult{
		{ID: "cf-main", Kind: ProbeKindCloudflareTrace, Succeeded: true, EgressIP: strPtr("1.1.1.1"), CountryCode: strPtr("US"), IsBaseline: true},
		{ID: "chatgpt", Kind: ProbeKindCloudflareTrace, Succeeded: true, EgressIP: strPtr("2.2.2.2"), CountryCode: strPtr("US")},
	}
	same := EvaluateDiagnosis(sameItems, "http://127.0.0.1:7890", "Node", "probe", now)
	if !same.HasSplitRouting || same.HasCrossRegionSplitRouting {
		t.Fatalf("unexpected same-region diagnosis: %+v", same)
	}
	sameEntry := NodeBucketEntryState{NodeName: "Node", DriftReport: &same}
	if sameEntry.SplitState() != DotWarn || sameEntry.OverallHealth() != HealthDrifted {
		t.Fatalf("unexpected dot/health: %s / %s", sameEntry.SplitState(), sameEntry.OverallHealth())
	}

	// Cross-region split -> issue / bad
	crossItems := []DriftProbeItemResult{
		{ID: "cf-main", Kind: ProbeKindCloudflareTrace, Succeeded: true, EgressIP: strPtr("1.1.1.1"), CountryCode: strPtr("US"), IsBaseline: true},
		{ID: "chatgpt", Kind: ProbeKindCloudflareTrace, Succeeded: true, EgressIP: strPtr("3.3.3.3"), CountryCode: strPtr("JP")},
	}
	cross := EvaluateDiagnosis(crossItems, "http://127.0.0.1:7890", "Node", "probe", now)
	if !cross.HasCrossRegionSplitRouting {
		t.Fatalf("expected cross-region split")
	}
	crossEntry := NodeBucketEntryState{NodeName: "Node", DriftReport: &cross}
	if crossEntry.SplitState() != DotBad || crossEntry.OverallHealth() != HealthIssue {
		t.Fatalf("unexpected dot/health: %s / %s", crossEntry.SplitState(), crossEntry.OverallHealth())
	}

	// Google CN restriction -> issue / bad
	cnItems := []DriftProbeItemResult{
		{ID: "cf-main", Kind: ProbeKindCloudflareTrace, Succeeded: true, EgressIP: strPtr("1.2.3.4"), CountryCode: strPtr("US"), IsBaseline: true},
		{ID: "google", Kind: ProbeKindGoogleTermsCountry, Succeeded: true, CountryCode: strPtr("CN"), RawCountryLabel: strPtr("China")},
	}
	cn := EvaluateDiagnosis(cnItems, "http://127.0.0.1:7890", "Node", "rule", now)
	if !cn.IsGoogleRestrictedToCN || cn.IsHealthy() {
		t.Fatalf("expected Google CN restriction flag")
	}
}

func TestUnlockTestsJSONParser(t *testing.T) {
	raw := `{"schema_version":"goecs.unlocktests/v1","results":[{"name":"ChatGPT","status":"Timeout","error":"timeout","ip_version":"ipv4"},{"name":"Claude","status":"Banned","error":"blocked","ip_version":"ipv4"},{"name":"Perplexity AI","status":"Yes","region":"us","ip_version":"ipv4"}],"error":"context deadline exceeded"}`
	res, envErr, err := ParseUnlockTestsJSON(raw)
	if err != nil {
		t.Fatal(err)
	}
	if len(res) != 3 {
		t.Fatalf("expected 3 results, got %d", len(res))
	}
	if envErr == nil || *envErr != "context deadline exceeded" {
		t.Fatalf("expected partial envelope error, got %v", envErr)
	}
	byName := map[string]AIVendorProbeResult{}
	for _, r := range res {
		byName[r.Name] = r
	}
	if byName["ChatGPT"].Status != AIStatusNetworkError {
		t.Fatalf("expected ChatGPT networkError, got %s", byName["ChatGPT"].Status)
	}
	if byName["Claude"].Status != AIStatusBanned {
		t.Fatalf("expected Claude banned, got %s", byName["Claude"].Status)
	}
	if byName["Perplexity AI"].Status != AIStatusYes || byName["Perplexity AI"].Region == nil || *byName["Perplexity AI"].Region != "US" {
		t.Fatalf("unexpected Perplexity result: %+v", byName["Perplexity AI"])
	}
}

func TestProbeCachePersistenceAndIsolation(t *testing.T) {
	tmp := t.TempDir()
	store := NewNodeProbeStore(tmp, nil)
	reportA := DriftDiagnosisSummary{
		CheckedAt:       time.Unix(1_798_600_000, 0),
		ActiveNodeName:  "Node-A",
		BaselineIP:      strPtr("1.2.3.4"),
		BaselineCountry: strPtr("US"),
		Items: []DriftProbeItemResult{
			{ID: "cf-main", Succeeded: true, LatencyMs: 120, EgressIP: strPtr("1.2.3.4"), CountryCode: strPtr("US"), IsBaseline: true},
		},
	}
	store.UpsertDriftCache("Node-A", reportA)

	reloaded := NewNodeProbeStore(tmp, nil)
	snap := reloaded.Snapshot()
	if snap.CachedNodeCount != 1 {
		t.Fatalf("expected 1 cached node, got %d", snap.CachedNodeCount)
	}
	if snap.BucketEntries["Node-A"].DriftReport == nil {
		t.Fatal("expected Node-A drift report hydrated from cache")
	}
}

func TestExternalEnginePathsAndURL(t *testing.T) {
	urlStr := DefaultEngineDownloadURL()
	if strings.HasSuffix(strings.ToLower(urlStr), ".exe") {
		t.Fatalf("UnlockTests release assets have no .exe suffix, got %q", urlStr)
	}
	tmp := TempEnginePath(t.TempDir())
	if runtime.GOOS == "windows" && !strings.HasSuffix(strings.ToLower(tmp), ".exe") {
		t.Fatalf("expected Windows TempEnginePath to end with .exe, got %q", tmp)
	}
}
