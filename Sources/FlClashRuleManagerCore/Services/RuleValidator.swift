import Foundation
import Darwin

public enum RuleValidator {
    public static func validate(appRule: AppRule) -> [String] {
        var errors: [String] = []
        let content = appRule.content.trimmingCharacters(in: .whitespacesAndNewlines)

        if content.isEmpty {
            errors.append("匹配值不能为空")
            return errors
        }
        if containsControlChars(content) {
            errors.append("匹配值不能包含换行或控制字符")
        }

        switch appRule.matchMode {
        case .processNameRegex, .processPathRegex:
            if (try? NSRegularExpression(pattern: content)) == nil {
                errors.append("正则表达式语法无效：\(content)")
            }
        case .processName, .processPath, .processNameWildcard, .processPathWildcard:
            if content.contains(",") {
                errors.append("非正则匹配值不能包含逗号 `,`")
            }
        }

        let nonEmptySubs = appRule.subConditions.filter {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !nonEmptySubs.isEmpty && !hasBalancedParentheses(content) {
            errors.append("存在细分条件时，主匹配值中的括号必须成对匹配")
        }

        for (index, cond) in appRule.subConditions.enumerated() {
            let value = cond.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { continue }
            let label = "子条件 #\(index + 1)（\(cond.kind.displayName)）"
            if containsControlChars(value) {
                errors.append("\(label)不能包含换行或控制字符")
                continue
            }
            if value.contains(",") {
                errors.append("\(label)不能包含逗号 `,`")
                continue
            }
            if !hasBalancedParentheses(value) {
                errors.append("\(label)中的括号必须成对匹配")
                continue
            }
            switch cond.kind {
            case .ipCidr:
                if !isValidCIDR(value, maxPrefix: 32, requireColon: false) {
                    errors.append("\(label)不是有效的 IPv4 CIDR（例如 100.64.0.0/10）")
                }
            case .ipCidr6:
                if !isValidCIDR(value, maxPrefix: 128, requireColon: true) {
                    errors.append("\(label)不是有效的 IPv6 CIDR（例如 ::/0）")
                }
            case .dstPort:
                if !isValidPortOrRange(value) {
                    errors.append("\(label)端口范围无效（支持 1-65535、8000-8100 或 80/443/8000-8100）")
                }
            case .network:
                let upper = value.uppercased()
                if upper != "TCP" && upper != "UDP" {
                    errors.append("\(label)只支持 TCP 或 UDP")
                }
            case .domain, .domainSuffix, .domainKeyword:
                if value.contains(where: \.isWhitespace) {
                    errors.append("\(label)不能包含空格")
                }
            }
        }

        return errors
    }

    public static func validate(generalRule: GeneralRule) -> [String] {
        var errors: [String] = []
        let content = generalRule.content.trimmingCharacters(in: .whitespacesAndNewlines)

        if content.isEmpty {
            errors.append("匹配内容不能为空")
            return errors
        }
        if containsControlChars(content) {
            errors.append("匹配内容不能包含换行或控制字符")
        }

        switch generalRule.action {
        case .and, .or, .not:
            if !hasBalancedParentheses(content) {
                errors.append("复合规则括号未配对")
            }
            if !content.hasPrefix("(") || !content.hasSuffix(")") {
                errors.append("复合规则须以 `(` 开头并以 `)` 结尾，例如 ((NETWORK,UDP),(DST-PORT,443))")
            }
        case .domainRegex:
            if (try? NSRegularExpression(pattern: content)) == nil {
                errors.append("域名正则表达式无效：\(content)")
            }
        case .ipCidr, .srcIpCidr:
            if content.contains(",") || !isValidCIDR(content, maxPrefix: 32, requireColon: false) {
                errors.append("IPv4 CIDR 格式无效（例如 100.64.0.0/10）")
            }
        case .ipCidr6:
            if content.contains(",") || !isValidCIDR(content, maxPrefix: 128, requireColon: true) {
                errors.append("IPv6 CIDR 格式无效（例如 ::/0 或 2409::/16）")
            }
        case .ipAsn:
            if content.contains(",") || Int(content) == nil || (Int(content) ?? 0) <= 0 {
                errors.append("ASN 必须为正整数（例如 13335）")
            }
        case .dstPort, .srcPort:
            if content.contains(",") || !isValidPortOrRange(content) {
                errors.append("端口格式无效（支持 1-65535、8000-8100 或 80/443/8000-8100）")
            }
        case .network:
            let upper = content.uppercased()
            if upper != "TCP" && upper != "UDP" {
                errors.append("传输协议只支持 TCP 或 UDP")
            }
        case .domain, .domainSuffix, .domainKeyword, .domainWildcard, .geosite, .geoip:
            if content.contains(",") {
                errors.append("匹配内容不能包含逗号 `,`")
            }
            if content.contains(where: \.isWhitespace) {
                errors.append("匹配内容不能包含空格")
            }
        }

        return errors
    }

    private static func containsControlChars(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    private static func hasBalancedParentheses(_ s: String) -> Bool {
        var depth = 0
        for ch in s {
            if ch == "(" { depth += 1 }
            else if ch == ")" {
                depth -= 1
                if depth < 0 { return false }
            }
        }
        return depth == 0
    }

    private static func isValidCIDR(_ value: String, maxPrefix: Int, requireColon: Bool) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let ip = String(parts[0])
        let prefixStr = String(parts[1])
        guard !ip.isEmpty,
              !prefixStr.isEmpty,
              prefixStr.allSatisfy(\.isASCII),
              prefixStr.allSatisfy(\.isNumber),
              let prefix = Int(prefixStr),
              (0...maxPrefix).contains(prefix) else {
            return false
        }
        if requireColon {
            var addr6 = in6_addr()
            return ip.withCString { inet_pton(AF_INET6, $0, &addr6) == 1 }
        } else {
            let octets = ip.split(separator: ".", omittingEmptySubsequences: false)
            guard octets.count == 4,
                  octets.allSatisfy({ !($0.count > 1 && $0.hasPrefix("0")) }) else {
                return false
            }
            var addr4 = in_addr()
            return ip.withCString { inet_pton(AF_INET, $0, &addr4) == 1 }
        }
    }

    private static func isValidPortOrRange(_ value: String) -> Bool {
        // Clash/mihomo accepts single port `443`, dash range `8000-8100`, or slash-separated lists `80/443/8000-8100`.
        let segments = value.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return false }
        for rawSeg in segments {
            let seg = String(rawSeg)
            guard !seg.isEmpty else { return false }
            if seg.contains("-") {
                let parts = seg.split(separator: "-", omittingEmptySubsequences: false)
                guard parts.count == 2,
                      let a = Int(parts[0]),
                      let b = Int(parts[1]),
                      (1...65535).contains(a),
                      (1...65535).contains(b),
                      a <= b else {
                    return false
                }
            } else {
                guard let port = Int(seg), (1...65535).contains(port) else {
                    return false
                }
            }
        }
        return true
    }
}
