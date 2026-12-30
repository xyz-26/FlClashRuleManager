import Foundation

public enum DriftProbeError: LocalizedError {
    case invalidProxyURL(String)
    case noEnabledProbes

    public var errorDescription: String? {
        switch self {
        case .invalidProxyURL(let raw):
            return "代理地址无效：\(raw)（示例：http://127.0.0.1:7890）"
        case .noEnabledProbes:
            return "drift-probes.json 中没有已启用的探测项"
        }
    }
}

public enum DriftProbeRunner {
    public static let configFileName = "drift-probes.json"
    private static let defaultUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    // MARK: - External Rules File (`drift-probes.json`)

    public static func configFileURL(in dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent(configFileName)
    }

    public static func loadOrCreateConfig(in dataDirectory: URL) -> DriftProbeConfig {
        let fm = FileManager.default
        try? fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let url = configFileURL(in: dataDirectory)
        if fm.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           var decoded = try? JSONDecoder().decode(DriftProbeConfig.self, from: data),
           !decoded.probes.isEmpty {
            // Migrate legacy wording automatically while preserving user edits.
            var migrated = false
            for idx in decoded.probes.indices {
                if decoded.probes[idx].id == "google-terms" && decoded.probes[idx].name.contains("\u{9001}\u{4E2D}") {
                    decoded.probes[idx].name = "Google 归属地区"
                    migrated = true
                }
            }
            if migrated {
                try? saveConfig(decoded, in: dataDirectory)
            }
            return decoded
        }
        let defaults = DriftProbeConfig.defaultConfig
        try? saveConfig(defaults, in: dataDirectory)
        return defaults
    }

    public static func saveConfig(_ config: DriftProbeConfig, in dataDirectory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: configFileURL(in: dataDirectory), options: .atomic)
    }

    @discardableResult
    public static func resetConfig(in dataDirectory: URL) throws -> DriftProbeConfig {
        let defaults = DriftProbeConfig.defaultConfig
        try saveConfig(defaults, in: dataDirectory)
        return defaults
    }

    // MARK: - Proxy-Configured URLSession

    public static func makeProxySession(proxyURL: String?, timeout: TimeInterval = 10) throws -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 5
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false

        if let raw = proxyURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            guard let parsed = URL(string: raw),
                  let scheme = parsed.scheme?.lowercased(),
                  let host = parsed.host, !host.isEmpty,
                  let port = parsed.port, port > 0 && port <= 65535 else {
                throw DriftProbeError.invalidProxyURL(raw)
            }
            if scheme == "http" || scheme == "https" {
                cfg.connectionProxyDictionary = [
                    kCFNetworkProxiesHTTPEnable: 1,
                    kCFNetworkProxiesHTTPProxy: host,
                    kCFNetworkProxiesHTTPPort: port,
                    kCFNetworkProxiesHTTPSEnable: 1,
                    kCFNetworkProxiesHTTPSProxy: host,
                    kCFNetworkProxiesHTTPSPort: port
                ]
            } else if scheme == "socks5" || scheme == "socks" || scheme == "socks5h" {
                cfg.connectionProxyDictionary = [
                    kCFNetworkProxiesSOCKSEnable: 1,
                    kCFNetworkProxiesSOCKSProxy: host,
                    kCFNetworkProxiesSOCKSPort: port
                ]
            } else {
                throw DriftProbeError.invalidProxyURL(raw)
            }
        }
        return URLSession(configuration: cfg)
    }

    // MARK: - Pure Parsers (Unit-Testable)

    public static func parseCloudflareTrace(_ body: String) -> (ip: String?, loc: String?, colo: String?, warp: String?) {
        var ip: String?
        var loc: String?
        var colo: String?
        var warp: String?
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].lowercased()
            let val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if val.isEmpty { continue }
            switch key {
            case "ip": ip = val
            case "loc": loc = val.uppercased()
            case "colo": colo = val.uppercased()
            case "warp": warp = val
            default: break
            }
        }
        return (ip, loc, colo, warp)
    }

    private static let countryNameToISO: [String: String] = [
        "china": "CN",
        "people's republic of china": "CN",
        "mainland china": "CN",
        "united states": "US",
        "united states of america": "US",
        "usa": "US",
        "france": "FR",
        "hong kong": "HK",
        "hong kong sar": "HK",
        "macau": "MO",
        "macao": "MO",
        "taiwan": "TW",
        "japan": "JP",
        "singapore": "SG",
        "south korea": "KR",
        "republic of korea": "KR",
        "korea": "KR",
        "united kingdom": "GB",
        "great britain": "GB",
        "uk": "GB",
        "germany": "DE",
        "canada": "CA",
        "australia": "AU",
        "netherlands": "NL",
        "the netherlands": "NL",
        "switzerland": "CH",
        "sweden": "SE",
        "norway": "NO",
        "finland": "FI",
        "denmark": "DK",
        "ireland": "IE",
        "italy": "IT",
        "spain": "ES",
        "portugal": "PT",
        "belgium": "BE",
        "austria": "AT",
        "poland": "PL",
        "india": "IN",
        "indonesia": "ID",
        "malaysia": "MY",
        "thailand": "TH",
        "vietnam": "VN",
        "philippines": "PH",
        "brazil": "BR",
        "mexico": "MX",
        "argentina": "AR",
        "chile": "CL",
        "turkey": "TR",
        "turkiye": "TR",
        "türkiye": "TR",
        "russia": "RU",
        "ukraine": "UA",
        "united arab emirates": "AE",
        "israel": "IL",
        "south africa": "ZA",
        "new zealand": "NZ",
        "luxembourg": "LU",
        "czechia": "CZ",
        "czech republic": "CZ"
    ]

    private static let iso3ToISO2: [String: String] = [
        "USA": "US", "CHN": "CN", "HKG": "HK", "MAC": "MO", "TWN": "TW",
        "JPN": "JP", "SGP": "SG", "KOR": "KR", "FRA": "FR", "DEU": "DE",
        "GBR": "GB", "CAN": "CA", "AUS": "AU", "NLD": "NL", "CHE": "CH",
        "SWE": "SE", "NOR": "NO", "FIN": "FI", "DNK": "DK", "IRL": "IE",
        "ITA": "IT", "ESP": "ES", "PRT": "PT", "BEL": "BE", "AUT": "AT",
        "POL": "PL", "IND": "IN", "IDN": "ID", "MYS": "MY", "THA": "TH",
        "VNM": "VN", "PHL": "PH", "BRA": "BR", "MEX": "MX", "ARG": "AR",
        "TUR": "TR", "RUS": "RU", "UKR": "UA", "ARE": "AE", "NZL": "NZ",
        "LUX": "LU", "CZE": "CZ"
    ]

    public static func normalizeCountryCode(_ rawLabel: String?) -> String? {
        guard let raw = rawLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let cleaned = raw.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:")))
        let lower = cleaned.lowercased()
        if let mapped = countryNameToISO[lower] {
            return mapped
        }
        if cleaned.count == 2, cleaned.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) {
            return cleaned.uppercased()
        }
        if cleaned.count == 3, let iso2 = iso3ToISO2[cleaned.uppercased()] {
            return iso2
        }
        // Prefix match for strings like "China What's covered in these terms..."
        let sortedKeys = countryNameToISO.keys.sorted { $0.count > $1.count }
        for key in sortedKeys {
            if lower.hasPrefix(key + " ") || lower == key {
                return countryNameToISO[key]
            }
        }
        return nil
    }

    public static func parseGoogleTermsCountry(_ html: String) -> (rawLabel: String?, countryCode: String?) {
        guard let range = html.range(of: "Country version:", options: [.caseInsensitive]) else {
            return (nil, nil)
        }
        let tail = String(html[range.upperBound...].prefix(260))
        // Prefer the first non-empty text token after stripping tags.
        let stripped = tail
            .replacingOccurrences(of: "<[^>]+>", with: "|", options: .regularExpression)
        let tokens = stripped.components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = tokens.first else {
            return (nil, nil)
        }
        let code = normalizeCountryCode(first)
        return (first, code)
    }

    public static func parseGeminiRegion(_ html: String) -> String? {
        let patterns = [
            #"vXmutd"\s*:\s*"%\.@\.\\?"([A-Z]{2})\\?""#,
            #"vXmutd\\?"\s*:\s*\\?"%\.@\.\\?"([A-Z]{2})\\?""#,
            #",2,1,200,"([A-Z]{3})""#,
            #",2,1,200,\\?"([A-Z]{3})\\?""#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               match.numberOfRanges >= 2,
               let r = Range(match.range(at: 1), in: html) {
                let captured = String(html[r]).uppercased()
                if captured.count == 2 {
                    return captured
                }
                if captured.count == 3 {
                    return iso3ToISO2[captured] ?? captured
                }
            }
        }
        return nil
    }

    // MARK: - Diagnosis Evaluation (Unit-Testable)

    public static func evaluateDiagnosis(
        items rawItems: [DriftProbeItemResult],
        proxyURL: String,
        activeNodeName: String,
        activeMode: String,
        checkedAt: Date = Date()
    ) -> DriftDiagnosisSummary {
        let baselineItem = rawItems.first(where: { $0.isBaseline && $0.succeeded })
            ?? rawItems.first(where: { $0.kind == .cloudflareTrace && $0.succeeded && ($0.egressIP != nil) })
        let baselineIP = baselineItem?.egressIP
        let baselineCountry = baselineItem?.countryCode

        var splitIPSet: Set<String> = []
        var hasCrossRegionSplitRouting = false
        var countrySet: Set<String> = []
        var isGoogleRestrictedToCN = false

        var evaluated: [DriftProbeItemResult] = []
        evaluated.reserveCapacity(rawItems.count)

        for var item in rawItems {
            item.isSplitRouted = false
            item.isDrifted = false

            if item.succeeded {
                if let cc = item.countryCode?.uppercased(), !cc.isEmpty {
                    countrySet.insert(cc)
                    if let baseCC = baselineCountry?.uppercased(), !baseCC.isEmpty, cc != baseCC {
                        item.isDrifted = true
                    }
                }
                if item.kind == .cloudflareTrace,
                   !item.isBaseline,
                   let ip = item.egressIP, !ip.isEmpty,
                   let baseIP = baselineIP, !baseIP.isEmpty,
                   ip != baseIP {
                    item.isSplitRouted = true
                    splitIPSet.insert(ip)
                    if item.isDrifted {
                        hasCrossRegionSplitRouting = true
                    }
                }
                if item.kind == .googleTermsCountry {
                    let cc = item.countryCode?.uppercased()
                    let label = item.rawCountryLabel?.lowercased() ?? ""
                    if cc == "CN" || label.contains("china") || label.contains("中国") {
                        isGoogleRestrictedToCN = true
                        item.isDrifted = true
                    }
                }
            }
            evaluated.append(item)
        }

        let distinctCountries = countrySet.sorted()
        let splitEgressIPs = splitIPSet.sorted()
        let hasSplitRouting = !splitEgressIPs.isEmpty
        let hasRegionDrift = distinctCountries.count > 1 || evaluated.contains(where: \.isDrifted)

        var issues: [String] = []
        if hasCrossRegionSplitRouting {
            issues.append("跨区域分流（\(splitEgressIPs.joined(separator: ", "))）")
        } else if hasSplitRouting {
            issues.append("同区域分流（\(splitEgressIPs.joined(separator: ", "))）")
        }
        if isGoogleRestrictedToCN {
            issues.append("Google 识别为中国 (CN)")
        }
        if hasRegionDrift {
            issues.append("地区不一致（\(distinctCountries.joined(separator: " / "))）")
        }

        let anySucceeded = evaluated.contains(where: \.succeeded)
        let headline: String
        if !anySucceeded {
            headline = "所有探针请求失败，请检查代理端口与网络连通性"
        } else if issues.isEmpty {
            let ipText = baselineIP ?? "未知 IP"
            let ccText = baselineCountry ?? "未知地区"
            headline = "出口一致，未检测到分流或地区漂移（\(ipText) · \(ccText)）"
        } else {
            headline = issues.joined(separator: " · ")
        }

        return DriftDiagnosisSummary(
            checkedAt: checkedAt,
            proxyURL: proxyURL,
            activeNodeName: activeNodeName,
            activeMode: activeMode,
            baselineIP: baselineIP,
            baselineCountry: baselineCountry,
            hasSplitRouting: hasSplitRouting,
            hasCrossRegionSplitRouting: hasCrossRegionSplitRouting,
            splitEgressIPs: splitEgressIPs,
            isGoogleRestrictedToCN: isGoogleRestrictedToCN,
            hasRegionDrift: hasRegionDrift,
            distinctCountries: distinctCountries,
            headline: headline,
            items: evaluated
        )
    }

    // MARK: - Concurrent Execution

    public static func run(
        config: DriftProbeConfig,
        proxyURL: String,
        activeNodeName: String,
        activeMode: String,
        timeout: TimeInterval = 10
    ) async throws -> DriftDiagnosisSummary {
        let enabledProbes = config.probes.filter(\.enabled)
        guard !enabledProbes.isEmpty else {
            throw DriftProbeError.noEnabledProbes
        }

        let session = try makeProxySession(proxyURL: proxyURL, timeout: timeout)
        defer { session.finishTasksAndInvalidate() }

        let indexedResults: [(Int, DriftProbeItemResult)] = await withTaskGroup(
            of: (Int, DriftProbeItemResult).self
        ) { group in
            for (idx, probe) in enabledProbes.enumerated() {
                group.addTask {
                    let result = await runSingleProbe(probe, session: session)
                    return (idx, result)
                }
            }
            var collected: [(Int, DriftProbeItemResult)] = []
            for await pair in group {
                collected.append(pair)
            }
            return collected
        }

        let ordered = indexedResults.sorted { $0.0 < $1.0 }.map { $0.1 }
        return evaluateDiagnosis(
            items: ordered,
            proxyURL: proxyURL,
            activeNodeName: activeNodeName,
            activeMode: activeMode
        )
    }

    private static func runSingleProbe(
        _ probe: DriftProbeDefinition,
        session: URLSession
    ) async -> DriftProbeItemResult {
        guard let url = URL(string: probe.url) else {
            return DriftProbeItemResult(
                id: probe.id,
                name: probe.name,
                url: probe.url,
                kind: probe.kind,
                succeeded: false,
                latencyMs: 0,
                isBaseline: probe.isBaseline,
                errorMessage: "URL 无效"
            )
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")

        let start = DispatchTime.now()
        do {
            let (data, response) = try await session.data(for: req)
            let elapsedNs = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
            let latencyMs = Int(elapsedNs / 1_000_000)
            let httpStatus = (response as? HTTPURLResponse)?.statusCode
            let body = String(data: data, encoding: .utf8) ?? ""

            guard let code = httpStatus, (200...299).contains(code) else {
                return DriftProbeItemResult(
                    id: probe.id,
                    name: probe.name,
                    url: probe.url,
                    kind: probe.kind,
                    succeeded: false,
                    httpStatus: httpStatus,
                    latencyMs: latencyMs,
                    isBaseline: probe.isBaseline,
                    errorMessage: "HTTP \(httpStatus ?? -1)"
                )
            }

            switch probe.kind {
            case .cloudflareTrace:
                let parsed = parseCloudflareTrace(body)
                let ok = parsed.ip != nil || parsed.loc != nil
                return DriftProbeItemResult(
                    id: probe.id,
                    name: probe.name,
                    url: probe.url,
                    kind: probe.kind,
                    succeeded: ok,
                    httpStatus: code,
                    latencyMs: latencyMs,
                    egressIP: parsed.ip,
                    countryCode: parsed.loc,
                    rawCountryLabel: parsed.loc,
                    colo: parsed.colo,
                    warp: parsed.warp,
                    isBaseline: probe.isBaseline,
                    errorMessage: ok ? nil : "未解析到 cdn-cgi/trace 字段"
                )
            case .googleTermsCountry:
                let parsed = parseGoogleTermsCountry(body)
                let ok = parsed.rawLabel != nil || parsed.countryCode != nil
                return DriftProbeItemResult(
                    id: probe.id,
                    name: probe.name,
                    url: probe.url,
                    kind: probe.kind,
                    succeeded: ok,
                    httpStatus: code,
                    latencyMs: latencyMs,
                    countryCode: parsed.countryCode,
                    rawCountryLabel: parsed.rawLabel,
                    isBaseline: probe.isBaseline,
                    errorMessage: ok ? nil : "未找到 Country version 字段"
                )
            case .geminiRegion:
                let cc = parseGeminiRegion(body)
                let ok = cc != nil
                return DriftProbeItemResult(
                    id: probe.id,
                    name: probe.name,
                    url: probe.url,
                    kind: probe.kind,
                    succeeded: ok,
                    httpStatus: code,
                    latencyMs: latencyMs,
                    countryCode: cc,
                    rawCountryLabel: cc,
                    isBaseline: probe.isBaseline,
                    errorMessage: ok ? nil : "未在 Gemini 页面找到地区码"
                )
            }
        } catch {
            let elapsedNs = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
            let latencyMs = Int(elapsedNs / 1_000_000)
            return DriftProbeItemResult(
                id: probe.id,
                name: probe.name,
                url: probe.url,
                kind: probe.kind,
                succeeded: false,
                latencyMs: latencyMs,
                isBaseline: probe.isBaseline,
                errorMessage: error.localizedDescription
            )
        }
    }
}
