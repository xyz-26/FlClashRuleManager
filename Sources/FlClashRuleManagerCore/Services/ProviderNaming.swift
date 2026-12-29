import Foundation

public enum ProviderNaming {
    public static let builtInIds: [String: String] = [
        "REJECT-DROP": "frm-reject-drop",
        "REJECT": "frm-reject",
        "DIRECT": "frm-direct"
    ]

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
    public static func generateBridgeScript(rulesetsDir: String, bucketOrder: [String]) -> String {
        let dirLiteral = jsStringLiteral(rulesetsDir)
        let orderLiteral = jsStringArrayLiteral(bucketOrder)

        return """
        // 由 FlClashRuleManager 自动生成，请勿手动修改 ID 算法。
        // 在 FlClash 中绑定到当前订阅的「扩展脚本」即可实现本地 RULE-SET 零重启热更新。
        const FRM_RULESETS_DIR = \(dirLiteral);
        const FRM_BUCKET_ORDER = \(orderLiteral);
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

        const main = (config) => {
          if (!config || typeof config !== "object") return config;

          const groupNames = Array.isArray(config["proxy-groups"])
            ? config["proxy-groups"]
                .map((g) => (g && typeof g.name === "string" ? g.name.trim() : ""))
                .filter((name) => name.length > 0)
            : [];

          const nodeNames = Array.isArray(config["proxies"])
            ? config["proxies"]
                .map((p) => (p && typeof p.name === "string" ? p.name.trim() : ""))
                .filter((name) => name.length > 0)
            : [];

          const available = {
            "REJECT-DROP": true,
            "REJECT": true,
            "DIRECT": true
          };
          for (let i = 0; i < groupNames.length; i++) {
            available[groupNames[i]] = true;
          }
          for (let i = 0; i < nodeNames.length; i++) {
            available[nodeNames[i]] = true;
          }

          const seen = {};
          const orderedTargets = [];
          const pushTarget = (target) => {
            const name = String(target || "").trim();
            if (!name || seen[name] || !available[name]) return;
            seen[name] = true;
            orderedTargets.push(name);
          };

          // Mount built-ins, proxy groups, and only those individual nodes explicitly referenced in FRM_BUCKET_ORDER.
          for (let i = 0; i < FRM_BUCKET_ORDER.length; i++) {
            pushTarget(FRM_BUCKET_ORDER[i]);
          }
          pushTarget("REJECT-DROP");
          pushTarget("REJECT");
          pushTarget("DIRECT");
          for (let i = 0; i < groupNames.length; i++) {
            pushTarget(groupNames[i]);
          }

          config["rule-providers"] = config["rule-providers"] || {};
          const injectedRules = [];
          for (let i = 0; i < orderedTargets.length; i++) {
            const target = orderedTargets[i];
            const id = frmProviderId(target);
            config["rule-providers"][id] = {
              type: "file",
              behavior: "classical",
              format: "yaml",
              path: FRM_RULESETS_DIR + "/" + id + ".yaml"
            };
            injectedRules.push("RULE-SET," + id + "," + target);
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
