package core

import (
	"os/exec"
	"strings"
	"testing"
)

func TestAppRuleSimpleSerialization(t *testing.T) {
	rule := AppRule{
		DisplayName: "Telegram",
		MatchMode:   MatchProcessPathWildcard,
		Content:     "/Applications/Telegram.app/*",
		Target:      "DIRECT",
	}
	got := ClassicalRuleLineForApp(rule)
	want := "PROCESS-PATH-WILDCARD,/Applications/Telegram.app/*"
	if got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestAppRuleWithAndNotAndIPv6Conditions(t *testing.T) {
	rule := AppRule{
		DisplayName: "WeChat",
		MatchMode:   MatchProcessPathWildcard,
		Content:     "/Applications/WeChat.app/*",
		Target:      "REJECT",
		SubConditions: []AppSubCondition{
			{Kind: SubIPCIDR6, Value: "::/0", Negated: false, NoResolve: true},
			{Kind: SubIPCIDR, Value: "100.64.0.0/10", Negated: true, NoResolve: true},
		},
	}
	got := ClassicalRuleLineForApp(rule)
	want := "AND,((PROCESS-PATH-WILDCARD,/Applications/WeChat.app/*),(IP-CIDR6,::/0,no-resolve),(NOT,((IP-CIDR,100.64.0.0/10,no-resolve))))"
	if got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestGeneralRuleSerialization(t *testing.T) {
	ipRule := GeneralRule{Action: ActionIPCIDR, Content: "100.64.0.0/10", Target: "DIRECT", NoResolve: true}
	if got := ClassicalRuleLineForGeneral(ipRule); got != "IP-CIDR,100.64.0.0/10,no-resolve" {
		t.Fatalf("got %q", got)
	}

	srcRule := GeneralRule{Action: ActionIPCIDR, Content: "192.168.1.0/24", Target: "DIRECT", NoResolve: true, Src: true}
	if got := ClassicalRuleLineForGeneral(srcRule); got != "IP-CIDR,192.168.1.0/24,src,no-resolve" {
		t.Fatalf("got %q", got)
	}

	domainRule := GeneralRule{Action: ActionDomainSuffix, Content: "github.com", Target: "Proxy", NoResolve: true}
	if got := ClassicalRuleLineForGeneral(domainRule); got != "DOMAIN-SUFFIX,github.com" {
		t.Fatalf("got %q", got)
	}
}

func TestYAMLEscapingAndEmptyPayload(t *testing.T) {
	if got := GenerateRulesetYAML(nil); got != "payload: []\n" {
		t.Fatalf("got %q", got)
	}
	yaml := GenerateRulesetYAML([]string{"PROCESS-PATH-WILDCARD,/Applications/Bob's App.app/*"})
	want := "payload:\n  - 'PROCESS-PATH-WILDCARD,/Applications/Bob''s App.app/*'\n"
	if yaml != want {
		t.Fatalf("got %q, want %q", yaml, want)
	}
}

func TestMatchesConnectionWindowsAndMac(t *testing.T) {
	winConn := ClashConnection{
		ID:          "w1",
		Process:     "chrome.exe",
		ProcessPath: `C:\Program Files\Google\Chrome\Application\chrome.exe`,
	}
	winNameRule := AppRule{MatchMode: MatchProcessName, Content: "CHROME.EXE"}
	if !MatchesConnection(winConn, winNameRule) {
		t.Fatal("expected Windows process name match (case-insensitive)")
	}
	winWildRule := AppRule{MatchMode: MatchProcessPathWildcard, Content: `C:\Program Files\Google\Chrome\*`}
	if !MatchesConnection(winConn, winWildRule) {
		t.Fatal("expected Windows process path wildcard match")
	}

	helper := "/Applications/Microsoft Edge.app/Contents/Frameworks/Microsoft Edge Framework.framework/Versions/159.0/Helpers/Microsoft Edge Helper.app/Contents/MacOS/Microsoft Edge Helper"
	if got := ExtractAppBundleRoot(helper); got != "/Applications/Microsoft Edge.app" {
		t.Fatalf("ExtractAppBundleRoot got %q", got)
	}
	macConn := ClashConnection{ID: "c1", Process: "Microsoft Edge Helper", ProcessPath: helper}
	macRule := AppRule{MatchMode: MatchProcessPathWildcard, Content: "/Applications/Microsoft Edge.app/*"}
	if !MatchesConnection(macConn, macRule) {
		t.Fatal("expected macOS helper path match")
	}
}

func TestBridgeScriptMatchesGoFNV1aAndExecutesInNode(t *testing.T) {
	nodeBin, err := exec.LookPath("node")
	if err != nil {
		t.Skip("node not installed")
	}
	script := GenerateBridgeScript(`C:\Users\Test\AppData\Roaming\FlClashRuleManager\rulesets`, []string{"REJECT-DROP", "DIRECT", "🚀 节点选择"}, 16, 4)
	if !strings.Contains(script, "C:/Users/Test/AppData/Roaming/FlClashRuleManager/rulesets") {
		t.Fatalf("expected forward-slash normalized Windows path in bridge script")
	}
	expectedID := ProviderID("🚀 节点选择")
	testJS := script + `
const out = main({
  "proxy-groups": [{ name: "🚀 节点选择", type: "select", proxies: ["US-1"] }],
  "proxies": [{ name: "US-1", type: "ss" }],
  "rules": ["MATCH,DIRECT"]
});
console.log(JSON.stringify({
  id: frmProviderId("🚀 节点选择"),
  slotCount: out["proxy-groups"].filter(g => g.name.startsWith("FRM-Slot-")).length,
  probeCount: out["proxy-groups"].filter(g => g.name.startsWith("FRM-Probe-")).length,
  listenerCount: out["listeners"].length,
  firstRule: out["rules"][0]
}));
`
	cmd := exec.Command(nodeBin, "-e", testJS)
	raw, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("node execution failed: %v\n%s", err, string(raw))
	}
	outStr := string(raw)
	if !strings.Contains(outStr, expectedID) {
		t.Fatalf("expected JS provider ID %s to match Go FNV-1a, got: %s", expectedID, outStr)
	}
	if !strings.Contains(outStr, `"slotCount":16`) || !strings.Contains(outStr, `"probeCount":4`) || !strings.Contains(outStr, `"listenerCount":4`) {
		t.Fatalf("unexpected bridge output: %s", outStr)
	}
}
