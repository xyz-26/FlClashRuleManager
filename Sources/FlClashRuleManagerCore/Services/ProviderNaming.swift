import Foundation

public enum ProviderNaming {
    public static let defaultNodeSlotCount = 16
    public static let defaultProbeSlotCount = 4
    public static let slotGroupPrefix = "FRM-Slot-"
    public static let slotProviderPrefix = "frm-slot-"
    public static let probeGroupPrefix = "FRM-Probe-"
    public static let probeListenerPrefix = "frm-probe-"
    public static let probeBasePort = 17901

    public static let builtInIds: [String: String] = [
        "REJECT-DROP": "frm-reject-drop",
        "REJECT": "frm-reject",
        "DIRECT": "frm-direct"
    ]

    public static func slotGroupName(index: Int) -> String {
        "\(slotGroupPrefix)\(index)"
    }

    public static func slotProviderId(index: Int) -> String {
        "\(slotProviderPrefix)\(index)"
    }

    public static func slotIndex(fromProviderId id: String) -> Int? {
        guard id.hasPrefix(slotProviderPrefix) else { return nil }
        let suffix = id.dropFirst(slotProviderPrefix.count)
        guard let idx = Int(suffix), idx >= 1 else { return nil }
        return idx
    }

    public static func isInternalSlotGroup(_ name: String) -> Bool {
        name.hasPrefix(slotGroupPrefix)
    }

    public static func isInternalSlotProvider(_ id: String) -> Bool {
        id.hasPrefix(slotProviderPrefix)
    }

    public static func probeGroupName(index: Int) -> String {
        "\(probeGroupPrefix)\(index)"
    }

    public static func probeListenerName(index: Int) -> String {
        "\(probeListenerPrefix)\(index)"
    }

    public static func probePort(index: Int) -> Int {
        probeBasePort + index - 1
    }

    public static func probeProxyURL(index: Int) -> String {
        "http://127.0.0.1:\(probePort(index: index))"
    }

    public static func probeIndex(fromGroupName name: String) -> Int? {
        guard name.hasPrefix(probeGroupPrefix) else { return nil }
        let suffix = name.dropFirst(probeGroupPrefix.count)
        guard let idx = Int(suffix), idx >= 1 else { return nil }
        return idx
    }

    public static func isInternalProbeGroup(_ name: String) -> Bool {
        name.hasPrefix(probeGroupPrefix)
    }

    public static func isInternalGroup(_ name: String) -> Bool {
        isInternalSlotGroup(name) || isInternalProbeGroup(name)
    }

    /// Standard 32-bit FNV-1a over UTF-8 bytes, formatted as 8 lowercase hex characters.
    public static func fnv1a32Hex(_ string: String) -> String {
        var hash: UInt32 = 0x811c9dc5
        for byte in string.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x01000193
        }
        return String(format: "%08x", hash)
    }

    /// Deterministic ASCII-safe provider ID matching the embedded pure-JS implementation in `flclash-bridge.js`.
    public static func providerId(for target: String) -> String {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if let builtIn = builtInIds[trimmed.uppercased()] {
            return builtIn
        }
        return "frm-g-\(fnv1a32Hex(trimmed))"
    }

    // MARK: - Classical Rule Serialization (no trailing target)

    public static func classicalRuleLine(for rule: AppRule) -> String {
        let content = rule.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return "" }

        let base = "\(rule.matchMode.rawValue),\(content)"
        let validSubs = rule.subConditions.filter {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !validSubs.isEmpty else {
            return base
        }

        var parts = ["(\(base))"]
        for cond in validSubs {
            let trimmedValue = cond.value.trimmingCharacters(in: .whitespacesAndNewlines)
            var inner = "\(cond.kind.rawValue),\(trimmedValue)"
            if cond.kind.supportsNoResolve && cond.noResolve {
                inner += ",no-resolve"
            }
            if cond.negated {
                parts.append("(NOT,((\(inner))))")
            } else {
                parts.append("(\(inner))")
            }
        }
        return "AND,(\(parts.joined(separator: ",")))"
    }

    public static func classicalRuleLine(for rule: GeneralRule) -> String {
        let content = rule.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return "" }

        var parts = [rule.action.rawValue, content]
        if rule.action.supportsSrc && rule.src {
            parts.append("src")
        }
        if rule.action.supportsNoResolve && rule.noResolve {
            parts.append("no-resolve")
        }
        return parts.joined(separator: ",")
    }

    // MARK: - Connection Matching (for surgical closing of stale sockets on hot reload)

    public static func globMatch(_ pattern: String, _ text: String) -> Bool {
        let p = Array(pattern.lowercased())
        let t = Array(text.lowercased())
        var pi = 0, ti = 0, star = -1, mark = 0
        while ti < t.count {
            if pi < p.count, p[pi] == t[ti] {
                pi += 1; ti += 1
            } else if pi < p.count, p[pi] == "*" {
                star = pi; mark = ti; pi += 1
            } else if star != -1 {
                pi = star + 1; mark += 1; ti = mark
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }

    public static func matchesConnection(_ conn: ClashConnection, rule: AppRule) -> Bool {
        let pattern = rule.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return false }

        let procName = conn.process.isEmpty
            ? URL(fileURLWithPath: conn.processPath).lastPathComponent
            : conn.process
        let procPath = conn.processPath

        switch rule.matchMode {
        case .processName:
            return procName.caseInsensitiveCompare(pattern) == .orderedSame
        case .processPath:
            return procPath.caseInsensitiveCompare(pattern) == .orderedSame
        case .processNameWildcard:
            return globMatch(pattern, procName)
        case .processPathWildcard:
            return !procPath.isEmpty && globMatch(pattern, procPath)
        case .processNameRegex:
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
            let range = NSRange(procName.startIndex..., in: procName)
            return regex.firstMatch(in: procName, range: range) != nil
        case .processPathRegex:
            guard !procPath.isEmpty,
                  let regex = try? NSRegularExpression(pattern: pattern) else { return false }
            let range = NSRange(procPath.startIndex..., in: procPath)
            return regex.firstMatch(in: procPath, range: range) != nil
        }
    }

    // MARK: - YAML Generation

    public static func yamlSingleQuoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "''")
        return "'\(escaped)'"
    }

    public static func generateRulesetYAML(lines: [String]) -> String {
        let cleaned = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if cleaned.isEmpty {
            return "payload: []\n"
        }
        var out = "payload:\n"
        for line in cleaned {
            out += "  - \(yamlSingleQuoted(line))\n"
        }
        return out
    }

    // MARK: - FlClash JS Bridge Script Generation

    private static func jsStringLiteral(_ string: String) -> String {
        if let data = try? JSONEncoder().encode(string),
           let json = String(data: data, encoding: .utf8) {
            return json
        }
        let escaped = string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }

    private static func jsStringArrayLiteral(_ items: [String]) -> String {
        "[\(items.map(jsStringLiteral).joined(separator: ", "))]"
    }

    /// Generates a self-contained ES2019-compatible FlClash JS override script (no TextEncoder/Node globals).
    /// Injects built-ins, a fixed pool of hidden `FRM-Slot-1..N` selector groups for zero-restart single-node routing,
    /// hidden `FRM-Probe-1..M` selector groups with loopback-only HTTP listeners for silent concurrent probing,
    /// and all user proxy groups.
    public static func generateBridgeScript(
        rulesetsDir: String,
        bucketOrder: [String],
        nodeSlotCount: Int = defaultNodeSlotCount,
        probeSlotCount: Int = defaultProbeSlotCount
    ) -> String {
        let clampedSlotCount = max(1, nodeSlotCount)
        let clampedProbeCount = max(0, probeSlotCount)
        let dirLiteral = jsStringLiteral(rulesetsDir)
        let orderLiteral = jsStringArrayLiteral(bucketOrder)

        return """
        // 由 FlClashRuleManager 自动生成，请勿手动修改 ID 算法。
        // 在 FlClash 中绑定到当前订阅的「扩展脚本」即可实现本地 RULE-SET 与单节点槽位零重启热更新。
        const FRM_RULESETS_DIR = \(dirLiteral);
        const FRM_BUCKET_ORDER = \(orderLiteral);
        const FRM_NODE_SLOT_COUNT = \(clampedSlotCount);
        const FRM_PROBE_SLOT_COUNT = \(clampedProbeCount);
        const FRM_SLOT_GROUP_PREFIX = "FRM-Slot-";
        const FRM_SLOT_PROVIDER_PREFIX = "frm-slot-";
        const FRM_PROBE_GROUP_PREFIX = "FRM-Probe-";
        const FRM_PROBE_LISTENER_PREFIX = "frm-probe-";
        const FRM_PROBE_BASE_PORT = \(probeBasePort);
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
        };
        """
    }
}
