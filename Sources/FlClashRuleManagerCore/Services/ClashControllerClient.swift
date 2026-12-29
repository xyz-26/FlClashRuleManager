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
            if Self.ignoredNames.contains(name) {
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
