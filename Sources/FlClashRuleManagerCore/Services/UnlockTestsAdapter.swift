import Foundation

public enum ProbeAdapterError: LocalizedError {
    case invalidOutput(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidOutput(let detail):
            return "无法解析检测引擎输出：\(detail)"
        case .executionFailed(let detail):
            return "检测引擎执行失败：\(detail)"
        }
    }
}

public protocol ProbeEngineAdapter: Sendable {
    var engineName: String { get }
    func runAIProbes(
        enginePath: String,
        proxyURL: String?,
        timeoutSeconds: Int
    ) async throws -> (results: [AIVendorProbeResult], rawOutput: String, envelopeError: String?)
}

public struct UnlockTestsAdapter: ProbeEngineAdapter {
    public let engineName = "oneclickvirt/UnlockTests"

    public init() {}

    // Tolerant wire models matching `goecs.unlocktests/v1`
    private struct WireEnvelope: Decodable {
        let schemaVersion: String?
        let results: [WireResult]?
        let error: String?

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
            case results
            case error
        }
    }

    private struct WireResult: Decodable {
        let name: String?
        let status: String?
        let region: String?
        let info: String?
        let unlockType: String?
        let error: String?
        let ipVersion: String?

        enum CodingKeys: String, CodingKey {
            case name
            case status
            case region
            case info
            case unlockType = "unlock_type"
            case error
            case ipVersion = "ip_version"
        }
    }

    public static func buildArguments(proxyURL: String?, timeoutSeconds: Int) -> [String] {
        var args = ["-region", "21", "-m", "4", "-json", "-timeout", "\(max(10, timeoutSeconds))s"]
        if let raw = proxyURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if raw.lowercased().hasPrefix("socks") {
                args.append(contentsOf: ["-socks-proxy", raw])
            } else {
                args.append(contentsOf: ["-http-proxy", raw])
            }
        }
        return args
    }

    public static func mapStatus(_ raw: String?) -> AIVendorProbeStatus {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return .unknown
        }
        switch normalized {
        case "yes", "ok", "available", "unlocked":
            return .yes
        case "no", "unavailable", "unsupported":
            return .no
        case "banned", "blocked", "forbidden":
            return .banned
        case "restricted", "limited":
            return .restricted
        case "ratelimited", "rate_limited", "rate limited", "429":
            return .rateLimited
        case "timeout", "networkerr", "network_err", "network error", "err", "error", "unexpected":
            return .networkError
        default:
            if normalized.contains("ban") || normalized.contains("block") {
                return .banned
            }
            if normalized.contains("rate") {
                return .rateLimited
            }
            if normalized.contains("timeout") || normalized.contains("network") {
                return .networkError
            }
            if normalized.contains("restrict") {
                return .restricted
            }
            return .unknown
        }
    }

    public static func parseStructuredJSON(_ rawOutput: String) throws -> (results: [AIVendorProbeResult], envelopeError: String?) {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ProbeAdapterError.invalidOutput("输出为空")
        }

        // Strip any preamble before the first JSON object/array token.
        let jsonSlice: String
        if let objIdx = trimmed.firstIndex(of: "{"),
           let arrIdx = trimmed.firstIndex(of: "[") {
            jsonSlice = String(trimmed[min(objIdx, arrIdx)...])
        } else if let objIdx = trimmed.firstIndex(of: "{") {
            jsonSlice = String(trimmed[objIdx...])
        } else if let arrIdx = trimmed.firstIndex(of: "[") {
            jsonSlice = String(trimmed[arrIdx...])
        } else {
            throw ProbeAdapterError.invalidOutput("未找到 JSON 内容")
        }

        guard let data = jsonSlice.data(using: .utf8) else {
            throw ProbeAdapterError.invalidOutput("UTF-8 解码失败")
        }

        let decoder = JSONDecoder()

        if let envelope = try? decoder.decode(WireEnvelope.self, from: data),
           let items = envelope.results {
            let mapped = mapWireResults(items)
            return (mapped, envelope.error)
        }

        if let array = try? decoder.decode([WireResult].self, from: data) {
            return (mapWireResults(array), nil)
        }

        throw ProbeAdapterError.invalidOutput("JSON 结构与预期不符")
    }

    private static func mapWireResults(_ items: [WireResult]) -> [AIVendorProbeResult] {
        items.enumerated().map { idx, item in
            let name = (item.name ?? "Unknown-\(idx)").trimmingCharacters(in: .whitespacesAndNewlines)
            let region = item.region?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let cleanRegion = (region?.isEmpty == false) ? region : nil
            let ipVer = item.ipVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = "\(name.lowercased())|\(ipVer ?? "v4")|\(idx)"

            return AIVendorProbeResult(
                id: id,
                name: name,
                status: mapStatus(item.status),
                region: cleanRegion,
                unlockType: item.unlockType?.trimmingCharacters(in: .whitespacesAndNewlines),
                info: item.info?.trimmingCharacters(in: .whitespacesAndNewlines),
                error: item.error?.trimmingCharacters(in: .whitespacesAndNewlines),
                ipVersion: ipVer
            )
        }
        .sorted { lhs, rhs in
            if lhs.status.isHealthy != rhs.status.isHealthy {
                return !lhs.status.isHealthy // Surface issues first
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public func runAIProbes(
        enginePath: String,
        proxyURL: String?,
        timeoutSeconds: Int = 45
    ) async throws -> (results: [AIVendorProbeResult], rawOutput: String, envelopeError: String?) {
        let args = Self.buildArguments(proxyURL: proxyURL, timeoutSeconds: timeoutSeconds)
        let processTimeout = TimeInterval(max(15, timeoutSeconds + 15))

        let output = try await ExternalEngineManager.runProcess(
            executablePath: enginePath,
            arguments: args,
            timeout: processTimeout
        )

        // Note: `ut` exits 1 when a single provider times out even though stdout still holds valid JSON results.
        if let parsed = try? Self.parseStructuredJSON(output.stdout), !parsed.results.isEmpty {
            return (parsed.results, output.stdout, parsed.envelopeError)
        }

        let errDetail = [output.stderr, output.stdout]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "exit \(output.exitCode)"
        throw ProbeAdapterError.executionFailed(String(errDetail.prefix(400)))
    }
}
