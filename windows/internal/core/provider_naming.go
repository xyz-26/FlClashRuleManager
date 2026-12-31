package core

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

const (
	DefaultProbeSlotCount = 4
	SlotGroupPrefix       = "FRM-Slot-"
	SlotProviderPrefix    = "frm-slot-"
	ProbeGroupPrefix      = "FRM-Probe-"
	ProbeListenerPrefix   = "frm-probe-"
	ProbeBasePort         = 17901
)

var BuiltInProviderIDs = map[string]string{
	"REJECT-DROP": "frm-reject-drop",
	"REJECT":      "frm-reject",
	"DIRECT":      "frm-direct",
}

func SlotGroupName(index int) string {
	return fmt.Sprintf("%s%d", SlotGroupPrefix, index)
}

func SlotProviderID(index int) string {
	return fmt.Sprintf("%s%d", SlotProviderPrefix, index)
}

func SlotIndexFromProviderID(id string) (int, bool) {
	if !strings.HasPrefix(id, SlotProviderPrefix) {
		return 0, false
	}
	suffix := strings.TrimPrefix(id, SlotProviderPrefix)
	idx, err := strconv.Atoi(suffix)
	if err != nil || idx < 1 {
		return 0, false
	}
	return idx, true
}

func IsInternalSlotGroup(name string) bool {
	return strings.HasPrefix(name, SlotGroupPrefix)
}

func IsInternalSlotProvider(id string) bool {
	return strings.HasPrefix(id, SlotProviderPrefix)
}

func ProbeGroupName(index int) string {
	return fmt.Sprintf("%s%d", ProbeGroupPrefix, index)
}

func ProbeListenerName(index int) string {
	return fmt.Sprintf("%s%d", ProbeListenerPrefix, index)
}

func ProbePort(index int) int {
	return ProbeBasePort + index - 1
}

func ProbeProxyURL(index int) string {
	return fmt.Sprintf("http://127.0.0.1:%d", ProbePort(index))
}

func ProbeIndexFromGroupName(name string) (int, bool) {
	if !strings.HasPrefix(name, ProbeGroupPrefix) {
		return 0, false
	}
	suffix := strings.TrimPrefix(name, ProbeGroupPrefix)
	idx, err := strconv.Atoi(suffix)
	if err != nil || idx < 1 {
		return 0, false
	}
	return idx, true
}

func IsInternalProbeGroup(name string) bool {
	return strings.HasPrefix(name, ProbeGroupPrefix)
}

func IsInternalGroup(name string) bool {
	return IsInternalSlotGroup(name) || IsInternalProbeGroup(name)
}

// FNV1a32Hex computes standard 32-bit FNV-1a over UTF-8 bytes formatted as 8 lowercase hex chars.
// Must match Swift ProviderNaming.fnv1a32Hex and embedded JS frmFnv1a32Hex.
func FNV1a32Hex(s string) string {
	var hash uint32 = 0x811c9dc5
	for i := 0; i < len(s); i++ {
		hash ^= uint32(s[i])
		hash *= 0x01000193
	}
	return fmt.Sprintf("%08x", hash)
}

func ProviderID(target string) string {
	trimmed := strings.TrimSpace(target)
	if builtIn, ok := BuiltInProviderIDs[strings.ToUpper(trimmed)]; ok {
		return builtIn
	}
	return "frm-g-" + FNV1a32Hex(trimmed)
}

// MARK: - Classical Rule Serialization (no trailing target)

func ClassicalRuleLineForApp(rule AppRule) string {
	content := strings.TrimSpace(rule.Content)
	if content == "" {
		return ""
	}
	base := fmt.Sprintf("%s,%s", rule.MatchMode, content)

	var parts []string
	for _, cond := range rule.SubConditions {
		val := strings.TrimSpace(cond.Value)
		if val == "" {
			continue
		}
		inner := fmt.Sprintf("%s,%s", cond.Kind, val)
		if cond.Kind.SupportsNoResolve() && cond.NoResolve {
			inner += ",no-resolve"
		}
		if cond.Negated {
			parts = append(parts, fmt.Sprintf("(NOT,((%s)))", inner))
		} else {
			parts = append(parts, fmt.Sprintf("(%s)", inner))
		}
	}
	if len(parts) == 0 {
		return base
	}
	all := append([]string{fmt.Sprintf("(%s)", base)}, parts...)
	return fmt.Sprintf("AND,(%s)", strings.Join(all, ","))
}

func ClassicalRuleLineForGeneral(rule GeneralRule) string {
	content := strings.TrimSpace(rule.Content)
	if content == "" {
		return ""
	}
	parts := []string{string(rule.Action), content}
	if rule.Action.SupportsSrc() && rule.Src {
		parts = append(parts, "src")
	}
	if rule.Action.SupportsNoResolve() && rule.NoResolve {
		parts = append(parts, "no-resolve")
	}
	return strings.Join(parts, ",")
}

// MARK: - Connection Matching

// GlobMatch performs case-insensitive `*` wildcard matching.
func GlobMatch(pattern, text string) bool {
	p := []rune(strings.ToLower(pattern))
	t := []rune(strings.ToLower(text))
	pi, ti, star, mark := 0, 0, -1, 0
	for ti < len(t) {
		if pi < len(p) && p[pi] == t[ti] {
			pi++
			ti++
		} else if pi < len(p) && p[pi] == '*' {
			star = pi
			mark = ti
			pi++
		} else if star != -1 {
			pi = star + 1
			mark++
			ti = mark
		} else {
			return false
		}
	}
	for pi < len(p) && p[pi] == '*' {
		pi++
	}
	return pi == len(p)
}

func extractBaseName(path string) string {
	norm := strings.ReplaceAll(path, "\\", "/")
	if idx := strings.LastIndex(norm, "/"); idx >= 0 {
		return norm[idx+1:]
	}
	return norm
}

func normalizePathForMatch(p string) string {
	return strings.ReplaceAll(p, "\\", "/")
}

func MatchesConnection(conn ClashConnection, rule AppRule) bool {
	pattern := strings.TrimSpace(rule.Content)
	if pattern == "" {
		return false
	}
	procName := conn.Process
	if procName == "" {
		procName = extractBaseName(conn.ProcessPath)
	}
	procPath := conn.ProcessPath

	switch rule.MatchMode {
	case MatchProcessName:
		return strings.EqualFold(procName, pattern)
	case MatchProcessPath:
		return strings.EqualFold(normalizePathForMatch(procPath), normalizePathForMatch(pattern))
	case MatchProcessNameWildcard:
		return GlobMatch(pattern, procName)
	case MatchProcessPathWildcard:
		return procPath != "" && GlobMatch(normalizePathForMatch(pattern), normalizePathForMatch(procPath))
	case MatchProcessNameRegex:
		re, err := regexp.Compile(pattern)
		if err != nil {
			return false
		}
		return re.MatchString(procName)
	case MatchProcessPathRegex:
		if procPath == "" {
			return false
		}
		re, err := regexp.Compile(pattern)
		if err != nil {
			return false
		}
		return re.MatchString(procPath)
	default:
		return false
	}
}

// MARK: - YAML Generation

func YAMLSingleQuoted(value string) string {
	return "'" + strings.ReplaceAll(value, "'", "''") + "'"
}

func GenerateRulesetYAML(lines []string) string {
	var cleaned []string
	for _, line := range lines {
		trimmed := strings.TrimSpace(line)
		if trimmed != "" {
			cleaned = append(cleaned, trimmed)
		}
	}
	if len(cleaned) == 0 {
		return "payload: []\n"
	}
	var b strings.Builder
	b.WriteString("payload:\n")
	for _, line := range cleaned {
		b.WriteString("  - ")
		b.WriteString(YAMLSingleQuoted(line))
		b.WriteByte('\n')
	}
	return b.String()
}

// MARK: - FlClash JS Bridge Script Generation

func jsStringLiteral(s string) string {
	data, err := json.Marshal(s)
	if err == nil {
		return string(data)
	}
	r := strings.NewReplacer("\\", "\\\\", "\"", "\\\"", "\n", "\\n", "\r", "\\r")
	return `"` + r.Replace(s) + `"`
}

func jsStringArrayLiteral(items []string) string {
	if len(items) == 0 {
		return "[]"
	}
	parts := make([]string, len(items))
	for i, item := range items {
		parts[i] = jsStringLiteral(item)
	}
	return "[" + strings.Join(parts, ", ") + "]"
}

// GenerateBridgeScript emits an ES2019-compatible FlClash JS override script matching Swift exactly.
// rulesetsDir is normalized to forward slashes so Windows paths work safely inside JS & Mihomo YAML.
func GenerateBridgeScript(rulesetsDir string, bucketOrder []string, nodeSlotCount, probeSlotCount int) string {
	if nodeSlotCount < 1 {
		nodeSlotCount = 1
	}
	if probeSlotCount < 0 {
		probeSlotCount = 0
	}
	normalizedDir := filepath.ToSlash(strings.ReplaceAll(rulesetsDir, "\\", "/"))
	dirLiteral := jsStringLiteral(normalizedDir)
	orderLiteral := jsStringArrayLiteral(bucketOrder)

	return fmt.Sprintf(`// 由 FlClashRuleManager 自动生成，请勿手动修改 ID 算法。
// 在 FlClash 中绑定到当前订阅的「扩展脚本」即可实现本地 RULE-SET 与单节点槽位零重启热更新。
const FRM_RULESETS_DIR = %s;
const FRM_BUCKET_ORDER = %s;
const FRM_NODE_SLOT_COUNT = %d;
const FRM_PROBE_SLOT_COUNT = %d;
const FRM_SLOT_GROUP_PREFIX = "FRM-Slot-";
const FRM_SLOT_PROVIDER_PREFIX = "frm-slot-";
const FRM_PROBE_GROUP_PREFIX = "FRM-Probe-";
const FRM_PROBE_LISTENER_PREFIX = "frm-probe-";
const FRM_PROBE_BASE_PORT = %d;
const FRM_BUILT_INS = {
  "REJECT-DROP": "frm-reject-drop",
  "REJECT": "frm-reject",
  "DIRECT": "frm-direct"
};

function frmUtf8Bytes(str) {
  const bytes = [];
  for (let i = 0; i < str.length; i++) {
    let code = str.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < str.length) {
      const next = str.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        i++;
      }
    }
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code < 0x10000) {
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      bytes.push(
        0xf0 | (code >> 18),
        0x80 | ((code >> 12) & 0x3f),
        0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f)
      );
    }
  }
  return bytes;
}

function frmFnv1a32Hex(str) {
  const bytes = frmUtf8Bytes(str);
  let hash = 0x811c9dc5;
  for (let i = 0; i < bytes.length; i++) {
    hash ^= bytes[i];
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return ("00000000" + (hash >>> 0).toString(16)).slice(-8);
}

function frmProviderId(target) {
  const trimmed = String(target || "").trim();
  const upper = trimmed.toUpperCase();
  if (Object.prototype.hasOwnProperty.call(FRM_BUILT_INS, upper)) {
    return FRM_BUILT_INS[upper];
  }
  return "frm-g-" + frmFnv1a32Hex(trimmed);
}

function frmIsSlotGroup(name) {
  return typeof name === "string" && name.indexOf(FRM_SLOT_GROUP_PREFIX) === 0;
}

function frmIsProbeGroup(name) {
  return typeof name === "string" && name.indexOf(FRM_PROBE_GROUP_PREFIX) === 0;
}

function frmIsInternalGroup(name) {
  return frmIsSlotGroup(name) || frmIsProbeGroup(name);
}

function frmIsProbeListener(name) {
  return typeof name === "string" && name.indexOf(FRM_PROBE_LISTENER_PREFIX) === 0;
}

const main = (config) => {
  if (!config || typeof config !== "object") return config;

  const rawGroups = Array.isArray(config["proxy-groups"]) ? config["proxy-groups"] : [];
  const userGroups = rawGroups.filter((g) => {
    if (!g || typeof g.name !== "string") return true;
    return !frmIsInternalGroup(g.name.trim());
  });

  const groupNames = userGroups
    .map((g) => (g && typeof g.name === "string" ? g.name.trim() : ""))
    .filter((name) => name.length > 0);

  const nodeNames = Array.isArray(config["proxies"])
    ? config["proxies"]
        .map((p) => (p && typeof p.name === "string" ? p.name.trim() : ""))
        .filter((name) => name.length > 0)
    : [];

  const slotProxies = ["DIRECT"];
  const seenProxy = { "DIRECT": true };
  for (let i = 0; i < nodeNames.length; i++) {
    const n = nodeNames[i];
    if (!seenProxy[n]) {
      seenProxy[n] = true;
      slotProxies.push(n);
    }
  }

  const probeProxies = ["DIRECT"];
  const seenProbeProxy = { "DIRECT": true };
  for (let i = 0; i < groupNames.length; i++) {
    const g = groupNames[i];
    if (!seenProbeProxy[g]) {
      seenProbeProxy[g] = true;
      probeProxies.push(g);
    }
  }
  for (let i = 0; i < nodeNames.length; i++) {
    const n = nodeNames[i];
    if (!seenProbeProxy[n]) {
      seenProbeProxy[n] = true;
      probeProxies.push(n);
    }
  }

  const slotGroups = [];
  for (let i = 1; i <= FRM_NODE_SLOT_COUNT; i++) {
    slotGroups.push({
      name: FRM_SLOT_GROUP_PREFIX + i,
      type: "select",
      hidden: true,
      proxies: slotProxies.slice()
    });
  }

  const probeGroups = [];
  for (let i = 1; i <= FRM_PROBE_SLOT_COUNT; i++) {
    probeGroups.push({
      name: FRM_PROBE_GROUP_PREFIX + i,
      type: "select",
      hidden: true,
      proxies: probeProxies.slice()
    });
  }
  config["proxy-groups"] = userGroups.concat(slotGroups).concat(probeGroups);

  const existingListeners = Array.isArray(config["listeners"]) ? config["listeners"] : [];
  const userListeners = existingListeners.filter((l) => {
    if (!l || typeof l.name !== "string") return true;
    return !frmIsProbeListener(l.name.trim());
  });
  const probeListeners = [];
  for (let i = 1; i <= FRM_PROBE_SLOT_COUNT; i++) {
    probeListeners.push({
      name: FRM_PROBE_LISTENER_PREFIX + i,
      type: "http",
      port: FRM_PROBE_BASE_PORT + i - 1,
      listen: "127.0.0.1",
      proxy: FRM_PROBE_GROUP_PREFIX + i
    });
  }
  config["listeners"] = userListeners.concat(probeListeners);

  const builtInAvailable = {
    "REJECT-DROP": true,
    "REJECT": true,
    "DIRECT": true
  };
  const userGroupAvailable = {};
  for (let i = 0; i < groupNames.length; i++) {
    userGroupAvailable[groupNames[i]] = true;
  }

  const seenBuiltIn = {};
  const orderedBuiltIns = [];
  const pushBuiltIn = (target) => {
    const name = String(target || "").trim().toUpperCase();
    if (!name || seenBuiltIn[name] || !builtInAvailable[name]) return;
    seenBuiltIn[name] = true;
    orderedBuiltIns.push(name);
  };

  const seenGroup = {};
  const orderedGroups = [];
  const pushGroup = (target) => {
    const name = String(target || "").trim();
    if (!name || frmIsInternalGroup(name) || seenGroup[name] || !userGroupAvailable[name]) return;
    seenGroup[name] = true;
    orderedGroups.push(name);
  };

  for (let i = 0; i < FRM_BUCKET_ORDER.length; i++) {
    const item = String(FRM_BUCKET_ORDER[i] || "").trim();
    if (builtInAvailable[item.toUpperCase()]) {
      pushBuiltIn(item);
    } else if (userGroupAvailable[item]) {
      pushGroup(item);
    }
  }
  pushBuiltIn("REJECT-DROP");
  pushBuiltIn("REJECT");
  pushBuiltIn("DIRECT");
  for (let i = 0; i < groupNames.length; i++) {
    pushGroup(groupNames[i]);
  }

  config["rule-providers"] = config["rule-providers"] || {};
  const injectedRules = [];
  const attachTarget = (id, target) => {
    config["rule-providers"][id] = {
      type: "file",
      behavior: "classical",
      format: "yaml",
      path: FRM_RULESETS_DIR + "/" + id + ".yaml"
    };
    injectedRules.push("RULE-SET," + id + "," + target);
  };

  // Priority: built-in safety rules -> hidden single-node slots -> user proxy groups -> existing subscription rules
  for (let i = 0; i < orderedBuiltIns.length; i++) {
    const t = orderedBuiltIns[i];
    attachTarget(frmProviderId(t), t);
  }
  for (let i = 1; i <= FRM_NODE_SLOT_COUNT; i++) {
    attachTarget(FRM_SLOT_PROVIDER_PREFIX + i, FRM_SLOT_GROUP_PREFIX + i);
  }
  for (let i = 0; i < orderedGroups.length; i++) {
    const t = orderedGroups[i];
    attachTarget(frmProviderId(t), t);
  }

  const existingRules = Array.isArray(config.rules) ? config.rules : [];
  const filteredExisting = existingRules.filter((r) => {
    return typeof r !== "string" || r.indexOf("RULE-SET,frm-") !== 0;
  });
  config.rules = injectedRules.concat(filteredExisting);
  return config;
};`, dirLiteral, orderLiteral, nodeSlotCount, probeSlotCount, ProbeBasePort)
}
