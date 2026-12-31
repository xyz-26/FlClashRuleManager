import Foundation

public enum ClashControllerError: LocalizedError {
    case invalidURL(String)
    case httpError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "外部控制器地址无效：\(raw)"
        case .httpError(let status, let body):
            let suffix = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if suffix.isEmpty {
                return "请求失败（HTTP \(status)）"
            }
            return "请求失败（HTTP \(status)）：\(suffix)"
        case .invalidResponse:
            return "无法解析 FlClash 返回的数据"
        }
    }
}

public struct ProxyTargets: Sendable, Equatable {
    public let groups: [String]
    public let nodes: [String]

    public init(groups: [String], nodes: [String]) {
        self.groups = groups
        self.nodes = nodes
    }
}

public struct ProxyGroupDetail: Identifiable, Sendable, Equatable {
    public var id: String { name }
    public let name: String
    public let type: String
    public let now: String?
    public let all: [String]

    public init(name: String, type: String, now: String?, all: [String]) {
        self.name = name
        self.type = type
        self.now = now
        self.all = all
    }
}

public struct ClashRuntimeInfo: Sendable, Equatable {
    public let mode: String
    public let findProcessMode: String
    public let mixedPort: Int
    public let httpPort: Int
    public let socksPort: Int
    public let activeExitChain: [String]
    public let activeNodeName: String

    public init(
        mode: String,
        findProcessMode: String = "",
        mixedPort: Int,
        httpPort: Int,
        socksPort: Int,
        activeExitChain: [String],
        activeNodeName: String
    ) {
        self.mode = mode
        self.findProcessMode = findProcessMode
        self.mixedPort = mixedPort
        self.httpPort = httpPort
        self.socksPort = socksPort
        self.activeExitChain = activeExitChain
        self.activeNodeName = activeNodeName
    }

    public var defaultHTTPProxyURL: String? {
        if mixedPort > 0 {
            return "http://127.0.0.1:\(mixedPort)"
        }
        if httpPort > 0 {
            return "http://127.0.0.1:\(httpPort)"
        }
        return nil
    }
}

public struct ClashControllerClient {
    public let baseURL: String
    public let secret: String
    private let timeout: TimeInterval

    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()

    private static let groupTypes: Set<String> = [
        "selector", "urltest", "fallback", "loadbalance", "relay"
    ]

    private static let ignoredTypes: Set<String> = [
        "compatible", "direct", "pass", "passrule", "reject", "rejectdrop"
    ]

    private static let ignoredNames: Set<String> = [
        "GLOBAL", "DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"
    ]

    public init(baseURL: String, secret: String = "", timeout: TimeInterval = 3.0) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timeout = timeout
    }

    private func makeRequest(path: String, method: String = "GET") throws -> URLRequest {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: baseURL + normalizedPath),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw ClashControllerError.invalidURL(baseURL + normalizedPath)
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.sharedSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClashControllerError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw ClashControllerError.httpError(http.statusCode, body)
        }
        return (data, http)
    }

    public func fetchVersion() async throws -> String {
        let req = try makeRequest(path: "/version")
        let (data, _) = try await perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClashControllerError.invalidResponse
        }
        return (obj["version"] as? String) ?? "unknown"
    }

    public func fetchRuntimeInfo() async throws -> ClashRuntimeInfo {
        let cfgReq = try makeRequest(path: "/configs")
        let prxReq = try makeRequest(path: "/proxies")

        async let cfgResult = perform(cfgReq)
        async let prxResult = perform(prxReq)

        let (cfgData, _) = try await cfgResult
        let (prxData, _) = try await prxResult

        guard let cfgObj = try? JSONSerialization.jsonObject(with: cfgData) as? [String: Any],
              let prxObj = try? JSONSerialization.jsonObject(with: prxData) as? [String: Any],
              let proxies = prxObj["proxies"] as? [String: [String: Any]] else {
            throw ClashControllerError.invalidResponse
        }

        let mode = (cfgObj["mode"] as? String) ?? "unknown"
        let findProcessMode = (cfgObj["find-process-mode"] as? String) ?? ""
        let mixedPort = (cfgObj["mixed-port"] as? NSNumber)?.intValue ?? 0
        let httpPort = (cfgObj["port"] as? NSNumber)?.intValue ?? 0
        let socksPort = (cfgObj["socks-port"] as? NSNumber)?.intValue ?? 0

        var startGroup: String?
        if mode.lowercased() == "global", proxies["GLOBAL"] != nil {
            startGroup = "GLOBAL"
        } else {
            let candidates = proxies.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            for name in candidates {
                if Self.ignoredNames.contains(name) || ProviderNaming.isInternalGroup(name) { continue }
                guard let info = proxies[name] else { continue }
                let type = (info["type"] as? String)?.lowercased() ?? ""
                if type == "selector", let now = info["now"] as? String, !now.isEmpty {
                    startGroup = name
                    break
                }
            }
            if startGroup == nil, proxies["GLOBAL"] != nil {
                startGroup = "GLOBAL"
            }
        }

        var chain: [String] = []
        var visited: Set<String> = []
        var current = startGroup
        while let name = current, !name.isEmpty, chain.count < 8, visited.insert(name).inserted {
            chain.append(name)
            guard let info = proxies[name],
                  let next = info["now"] as? String,
                  !next.isEmpty else {
                break
            }
            current = next
        }
        let activeNodeName = chain.last ?? ""

        return ClashRuntimeInfo(
            mode: mode,
            findProcessMode: findProcessMode,
            mixedPort: mixedPort,
            httpPort: httpPort,
            socksPort: socksPort,
            activeExitChain: chain,
            activeNodeName: activeNodeName
        )
    }

    public func setFindProcessMode(_ mode: String) async throws {
        var req = try makeRequest(path: "/configs", method: "PATCH")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["find-process-mode": mode], options: [])
        _ = try await perform(req)
    }

    public func fetchProxyTargets() async throws -> ProxyTargets {
        let req = try makeRequest(path: "/proxies")
        let (data, _) = try await perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let proxies = obj["proxies"] as? [String: [String: Any]] else {
            throw ClashControllerError.invalidResponse
        }

        var groups: [String] = []
        var nodes: [String] = []
        for (name, info) in proxies {
            if Self.ignoredNames.contains(name) || ProviderNaming.isInternalGroup(name) {
                continue
            }
            let type = (info["type"] as? String)?.lowercased() ?? ""
            if Self.ignoredTypes.contains(type) {
                continue
            }
            let all = info["all"] as? [String] ?? []
            if Self.groupTypes.contains(type) || !all.isEmpty {
                groups.append(name)
            } else {
                nodes.append(name)
            }
        }
        return ProxyTargets(
            groups: groups.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            nodes: nodes.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        )
    }

    public func fetchProxyGroups() async throws -> [String] {
        try await fetchProxyTargets().groups
    }

    public func fetchProxyGroupDetails() async throws -> (groups: [ProxyGroupDetail], probeSlotIndices: [Int]) {
        let req = try makeRequest(path: "/proxies")
        let (data, _) = try await perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let proxies = obj["proxies"] as? [String: [String: Any]] else {
            throw ClashControllerError.invalidResponse
        }

        var groups: [ProxyGroupDetail] = []
        var probeIndices: [Int] = []

        for (name, info) in proxies {
            if let pIdx = ProviderNaming.probeIndex(fromGroupName: name) {
                probeIndices.append(pIdx)
                continue
            }
            if Self.ignoredNames.contains(name) || ProviderNaming.isInternalGroup(name) {
                continue
            }
            let type = (info["type"] as? String)?.lowercased() ?? ""
            if Self.ignoredTypes.contains(type) {
                continue
            }
            let rawAll = info["all"] as? [String] ?? []
            if Self.groupTypes.contains(type) || !rawAll.isEmpty {
                let cleanedAll = rawAll.filter { !ProviderNaming.isInternalGroup($0) }
                let now = info["now"] as? String
                groups.append(ProxyGroupDetail(name: name, type: type, now: now, all: cleanedAll))
            }
        }

        groups.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        probeIndices.sort()
        return (groups, probeIndices)
    }

    public func fetchSlotSelections() async throws -> [String: String] {
        let req = try makeRequest(path: "/proxies")
        let (data, _) = try await perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let proxies = obj["proxies"] as? [String: [String: Any]] else {
            throw ClashControllerError.invalidResponse
        }
        var result: [String: String] = [:]
        for (name, info) in proxies where ProviderNaming.isInternalSlotGroup(name) {
            if let now = info["now"] as? String {
                result[name] = now
            }
        }
        return result
    }

    public func selectProxy(group: String, node: String) async throws {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?")
        let encoded = group.addingPercentEncoding(withAllowedCharacters: allowed) ?? group
        var req = try makeRequest(path: "/proxies/\(encoded)", method: "PUT")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["name": node], options: [])
        _ = try await perform(req)
    }

    public func fetchRuleProviders() async throws -> [RuleProviderInfo] {
        let req = try makeRequest(path: "/providers/rules")
        let (data, _) = try await perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let providers = obj["providers"] as? [String: [String: Any]] else {
            throw ClashControllerError.invalidResponse
        }

        var result: [RuleProviderInfo] = []
        for (name, info) in providers {
            let behavior = (info["behavior"] as? String) ?? ""
            let count = (info["ruleCount"] as? Int) ?? 0
            let updatedAt = info["updatedAt"] as? String
            result.append(RuleProviderInfo(
                name: name,
                behavior: behavior,
                ruleCount: count,
                updatedAt: updatedAt
            ))
        }
        return result.sorted { $0.name < $1.name }
    }

    public func reloadRuleProvider(id: String) async throws {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/providers/rules/\(encoded)", method: "PUT")
        _ = try await perform(req)
    }

    public func closeConnection(id: String) async throws {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/connections/\(encoded)", method: "DELETE")
        _ = try await perform(req)
    }

    public func closeAllConnections() async throws {
        let req = try makeRequest(path: "/connections", method: "DELETE")
        _ = try await perform(req)
    }

    public func fetchConnections() async throws -> [ClashConnection] {
        let req = try makeRequest(path: "/connections")
        let (data, _) = try await perform(req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClashControllerError.invalidResponse
        }
        let items = obj["connections"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            let id = (item["id"] as? String) ?? UUID().uuidString
            let metadata = item["metadata"] as? [String: Any] ?? [:]
            let process = (metadata["process"] as? String) ?? ""
            let processPath = (metadata["processPath"] as? String) ?? ""
            let network = (metadata["network"] as? String) ?? ""
            let host = (metadata["host"] as? String) ?? ""
            let destIP = (metadata["destinationIP"] as? String) ?? ""
            let destPort = String(describing: metadata["destinationPort"] ?? "")
            let rule = (item["rule"] as? String) ?? ""
            let rulePayload = (item["rulePayload"] as? String) ?? ""
            let chains = item["chains"] as? [String] ?? []
            let upload = (item["upload"] as? NSNumber)?.int64Value ?? 0
            let download = (item["download"] as? NSNumber)?.int64Value ?? 0

            return ClashConnection(
                id: id,
                process: process,
                processPath: processPath,
                network: network.uppercased(),
                host: host,
                destinationIP: destIP,
                destinationPort: destPort == "<null>" ? "" : destPort,
                rule: rule,
                rulePayload: rulePayload,
                chains: chains,
                uploadBytes: upload,
                downloadBytes: download
            )
        }
    }
}
