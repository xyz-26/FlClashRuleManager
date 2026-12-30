import Foundation

// MARK: - L1 Drift Probe Configuration

public enum DriftProbeKind: String, Codable, CaseIterable, Sendable, Equatable {
    case cloudflareTrace
    case googleTermsCountry
    case geminiRegion

    public var displayName: String {
        switch self {
        case .cloudflareTrace: return "Cloudflare Trace"
        case .googleTermsCountry: return "Google 条款归属国"
        case .geminiRegion: return "Gemini 识别地区"
        }
    }
}

public struct DriftProbeDefinition: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var kind: DriftProbeKind
    public var url: String
    public var isBaseline: Bool
    public var enabled: Bool

    public init(
        id: String,
        name: String,
        kind: DriftProbeKind,
        url: String,
        isBaseline: Bool = false,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.url = url
        self.isBaseline = isBaseline
        self.enabled = enabled
    }
}

public struct DriftProbeConfig: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var probes: [DriftProbeDefinition]

    public init(schemaVersion: Int = 1, probes: [DriftProbeDefinition]) {
        self.schemaVersion = schemaVersion
        self.probes = probes
    }

    public static let defaultConfig = DriftProbeConfig(
        schemaVersion: 1,
        probes: [
            DriftProbeDefinition(
                id: "cf-main",
                name: "主出口 (Cloudflare)",
                kind: .cloudflareTrace,
                url: "https://www.cloudflare.com/cdn-cgi/trace",
                isBaseline: true,
                enabled: true
            ),
            DriftProbeDefinition(
                id: "chatgpt-trace",
                name: "ChatGPT",
                kind: .cloudflareTrace,
                url: "https://chatgpt.com/cdn-cgi/trace",
                enabled: true
            ),
            DriftProbeDefinition(
                id: "openai-trace",
                name: "OpenAI",
                kind: .cloudflareTrace,
                url: "https://openai.com/cdn-cgi/trace",
                enabled: true
            ),
            DriftProbeDefinition(
                id: "claude-trace",
                name: "Claude",
                kind: .cloudflareTrace,
                url: "https://claude.ai/cdn-cgi/trace",
                enabled: true
            ),
            DriftProbeDefinition(
                id: "perplexity-trace",
                name: "Perplexity",
                kind: .cloudflareTrace,
                url: "https://perplexity.ai/cdn-cgi/trace",
                enabled: true
            ),
            DriftProbeDefinition(
                id: "google-terms",
                name: "Google 归属地区",
                kind: .googleTermsCountry,
                url: "https://policies.google.com/terms",
                enabled: true
            ),
            DriftProbeDefinition(
                id: "gemini-app",
                name: "Gemini 识别地区",
                kind: .geminiRegion,
                url: "https://gemini.google.com/app",
                enabled: true
            )
        ]
    )
}

// MARK: - L1 Drift Probe Results & Diagnosis

public struct DriftProbeItemResult: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var url: String
    public var kind: DriftProbeKind
    public var succeeded: Bool
    public var httpStatus: Int?
    public var latencyMs: Int
    public var egressIP: String?
    public var countryCode: String?
    public var rawCountryLabel: String?
    public var colo: String?
    public var warp: String?
    public var isBaseline: Bool
    public var isSplitRouted: Bool
    public var isDrifted: Bool
    public var errorMessage: String?

    public init(
        id: String,
        name: String,
        url: String,
        kind: DriftProbeKind = .cloudflareTrace,
        succeeded: Bool,
        httpStatus: Int? = nil,
        latencyMs: Int,
        egressIP: String? = nil,
        countryCode: String? = nil,
        rawCountryLabel: String? = nil,
        colo: String? = nil,
        warp: String? = nil,
        isBaseline: Bool = false,
        isSplitRouted: Bool = false,
        isDrifted: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.kind = kind
        self.succeeded = succeeded
        self.httpStatus = httpStatus
        self.latencyMs = latencyMs
        self.egressIP = egressIP
        self.countryCode = countryCode
        self.rawCountryLabel = rawCountryLabel
        self.colo = colo
        self.warp = warp
        self.isBaseline = isBaseline
        self.isSplitRouted = isSplitRouted
        self.isDrifted = isDrifted
        self.errorMessage = errorMessage
    }
}

public struct DriftDiagnosisSummary: Codable, Sendable, Equatable {
    public var checkedAt: Date
    public var proxyURL: String
    public var activeNodeName: String
    public var activeMode: String
    public var baselineIP: String?
    public var baselineCountry: String?
    public var hasSplitRouting: Bool
    public var hasCrossRegionSplitRouting: Bool
    public var splitEgressIPs: [String]
    public var isGoogleRestrictedToCN: Bool
    public var hasRegionDrift: Bool
    public var distinctCountries: [String]
    public var headline: String
    public var items: [DriftProbeItemResult]

    public init(
        checkedAt: Date = Date(),
        proxyURL: String,
        activeNodeName: String,
        activeMode: String,
        baselineIP: String?,
        baselineCountry: String?,
        hasSplitRouting: Bool,
        hasCrossRegionSplitRouting: Bool = false,
        splitEgressIPs: [String],
        isGoogleRestrictedToCN: Bool,
        hasRegionDrift: Bool,
        distinctCountries: [String],
        headline: String,
        items: [DriftProbeItemResult]
    ) {
        self.checkedAt = checkedAt
        self.proxyURL = proxyURL
        self.activeNodeName = activeNodeName
        self.activeMode = activeMode
        self.baselineIP = baselineIP
        self.baselineCountry = baselineCountry
        self.hasSplitRouting = hasSplitRouting
        self.hasCrossRegionSplitRouting = hasCrossRegionSplitRouting
        self.splitEgressIPs = splitEgressIPs
        self.isGoogleRestrictedToCN = isGoogleRestrictedToCN
        self.hasRegionDrift = hasRegionDrift
        self.distinctCountries = distinctCountries
        self.headline = headline
        self.items = items
    }

    public var isHealthy: Bool {
        !hasSplitRouting && !isGoogleRestrictedToCN && !hasRegionDrift && items.contains(where: \.succeeded)
    }
}

// MARK: - L2 External AI Vendor Probe Models

public enum AIVendorProbeStatus: String, Codable, CaseIterable, Sendable, Equatable {
    case yes
    case no
    case banned
    case restricted
    case rateLimited
    case networkError
    case unknown

    public var displayName: String {
        switch self {
        case .yes: return "可用"
        case .no: return "不可用"
        case .banned: return "已封禁"
        case .restricted: return "受限"
        case .rateLimited: return "限流 (429)"
        case .networkError: return "网络错误"
        case .unknown: return "未知"
        }
    }

    public var isHealthy: Bool {
        self == .yes
    }
}

public struct AIVendorProbeResult: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var status: AIVendorProbeStatus
    public var region: String?
    public var unlockType: String?
    public var info: String?
    public var error: String?
    public var ipVersion: String?

    public init(
        id: String,
        name: String,
        status: AIVendorProbeStatus,
        region: String? = nil,
        unlockType: String? = nil,
        info: String? = nil,
        error: String? = nil,
        ipVersion: String? = nil
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.region = region
        self.unlockType = unlockType
        self.info = info
        self.error = error
        self.ipVersion = ipVersion
    }
}

// MARK: - External Engine Status

public enum ExternalEngineSource: String, Codable, Sendable, Equatable {
    case managedTools
    case systemPath
    case customPath
    case notInstalled

    public var displayName: String {
        switch self {
        case .managedTools: return "应用管理目录"
        case .systemPath: return "系统已安装"
        case .customPath: return "自定义路径"
        case .notInstalled: return "未安装"
        }
    }
}

public struct ExternalEngineStatus: Sendable, Equatable {
    public var isInstalled: Bool
    public var resolvedPath: String?
    public var source: ExternalEngineSource
    public var versionText: String?
    public var hasBackup: Bool
    public var architecture: String
    public var defaultDownloadURL: String

    public init(
        isInstalled: Bool,
        resolvedPath: String?,
        source: ExternalEngineSource,
        versionText: String?,
        hasBackup: Bool,
        architecture: String,
        defaultDownloadURL: String
    ) {
        self.isInstalled = isInstalled
        self.resolvedPath = resolvedPath
        self.source = source
        self.versionText = versionText
        self.hasBackup = hasBackup
        self.architecture = architecture
        self.defaultDownloadURL = defaultDownloadURL
    }
}

// MARK: - Bucket-Level (Proxy Group) Batch Detection Models

public enum ProbeTargetScope: Hashable, Sendable {
    case currentExit
    case proxyGroup(String)
    case usedSingleNodes
}

public enum ProbeDotState: String, Sendable, Equatable {
    case unknown
    case ok
    case warn
    case bad
}

public enum BucketNodeHealth: String, Sendable, Equatable {
    case idle
    case probing
    case healthy
    case drifted
    case issue
    case failed
}

public struct NodeBucketEntryState: Identifiable, Sendable, Equatable {
    public var id: String { nodeName }
    public let nodeName: String
    public var isCurrentActive: Bool
    public var isProbingDrift: Bool
    public var isProbingAI: Bool
    public var driftReport: DriftDiagnosisSummary?
    public var aiResults: [AIVendorProbeResult]
    public var aiEnvelopeError: String?
    public var aiCheckedAt: Date?
    public var errorMessage: String?

    public init(
        nodeName: String,
        isCurrentActive: Bool = false,
        isProbingDrift: Bool = false,
        isProbingAI: Bool = false,
        driftReport: DriftDiagnosisSummary? = nil,
        aiResults: [AIVendorProbeResult] = [],
        aiEnvelopeError: String? = nil,
        aiCheckedAt: Date? = nil,
        errorMessage: String? = nil
    ) {
        self.nodeName = nodeName
        self.isCurrentActive = isCurrentActive
        self.isProbingDrift = isProbingDrift
        self.isProbingAI = isProbingAI
        self.driftReport = driftReport
        self.aiResults = aiResults
        self.aiEnvelopeError = aiEnvelopeError
        self.aiCheckedAt = aiCheckedAt
        self.errorMessage = errorMessage
    }

    public var isProbing: Bool {
        isProbingDrift || isProbingAI
    }

    public var hasResult: Bool {
        driftReport != nil || !aiResults.isEmpty || errorMessage != nil
    }

    public var overallHealth: BucketNodeHealth {
        if isProbing {
            return .probing
        }
        if let report = driftReport {
            if !report.items.contains(where: \.succeeded) {
                return .failed
            }
            if report.isGoogleRestrictedToCN || report.hasCrossRegionSplitRouting {
                return .issue
            }
            if report.hasSplitRouting || report.hasRegionDrift {
                return .drifted
            }
            return .healthy
        }
        if errorMessage != nil {
            return .failed
        }
        return .idle
    }

    public var splitState: ProbeDotState {
        guard let report = driftReport, report.items.contains(where: \.succeeded) else {
            return .unknown
        }
        if !report.hasSplitRouting {
            return .ok
        }
        return report.hasCrossRegionSplitRouting ? .bad : .warn
    }

    public var googleState: ProbeDotState {
        guard let report = driftReport,
              let item = report.items.first(where: { $0.kind == .googleTermsCountry }) else {
            return .unknown
        }
        guard item.succeeded else { return .unknown }
        let label = item.rawCountryLabel?.lowercased() ?? ""
        if item.countryCode?.uppercased() == "CN" || label.contains("china") || label.contains("中国") {
            return .bad
        }
        return item.isDrifted ? .warn : .ok
    }

    public var geminiState: ProbeDotState {
        if let aiGemini = aiResults.first(where: { $0.name.localizedCaseInsensitiveContains("gemini") }) {
            switch aiGemini.status {
            case .banned, .no:
                return .bad
            case .yes:
                if let report = driftReport,
                   let baseCC = report.baselineCountry?.uppercased(),
                   let gemCC = aiGemini.region?.uppercased(),
                   baseCC != gemCC {
                    return .warn
                }
                return .ok
            case .restricted, .rateLimited:
                return .warn
            default:
                break
            }
        }
        guard let report = driftReport,
              let item = report.items.first(where: { $0.kind == .geminiRegion }) else {
            return .unknown
        }
        guard item.succeeded else { return .bad }
        return item.isDrifted ? .warn : .ok
    }

    public var bestLatencyMs: Int? {
        guard let report = driftReport else { return nil }
        if let base = report.items.first(where: { $0.isBaseline && $0.succeeded }) {
            return base.latencyMs
        }
        return report.items.filter(\.succeeded).map(\.latencyMs).min()
    }

    public var regionSummary: String? {
        guard let report = driftReport, !report.distinctCountries.isEmpty else {
            return nil
        }
        return report.distinctCountries.joined(separator: "/")
    }

    public var aiHealthySummary: String? {
        guard !aiResults.isEmpty else { return nil }
        let ok = aiResults.filter(\.status.isHealthy).count
        return "\(ok)/\(aiResults.count)"
    }

    private static let infoPlaceholderKeywords: [String] = [
        "剩余流量", "套餐到期", "到期：", "到期:", "官网", "网址", "直连地址",
        "tg群", "telegram群", "电报", "邀请好友", "返佣", "无法使用", "请升级",
        "只有新加坡", "流量重置", "距离下次重置", "更新订阅"
    ]

    public static func isLikelyInfoPlaceholderNode(_ name: String) -> Bool {
        let lower = name.lowercased()
        return infoPlaceholderKeywords.contains { lower.contains($0) }
    }
}

// MARK: - Local Probe Cache & Timestamp Formatting

public struct CachedNodeProbeRecord: Codable, Sendable, Equatable {
    public var nodeName: String
    public var driftReport: DriftDiagnosisSummary?
    public var aiResults: [AIVendorProbeResult]
    public var aiEnvelopeError: String?
    public var aiCheckedAt: Date?
    public var updatedAt: Date

    public init(
        nodeName: String,
        driftReport: DriftDiagnosisSummary? = nil,
        aiResults: [AIVendorProbeResult] = [],
        aiEnvelopeError: String? = nil,
        aiCheckedAt: Date? = nil,
        updatedAt: Date = Date()
    ) {
        self.nodeName = nodeName
        self.driftReport = driftReport
        self.aiResults = aiResults
        self.aiEnvelopeError = aiEnvelopeError
        self.aiCheckedAt = aiCheckedAt
        self.updatedAt = updatedAt
    }
}

public struct ProbeCacheFile: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var nodes: [String: CachedNodeProbeRecord]

    public init(schemaVersion: Int = 1, nodes: [String: CachedNodeProbeRecord] = [:]) {
        self.schemaVersion = schemaVersion
        self.nodes = nodes
    }
}

public enum ProbeTimeFormatter {
    public static let staleThresholdSeconds: TimeInterval = 30 * 60

    public static func isStale(_ date: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(date) > staleThresholdSeconds
    }

    public static func relativeLabel(_ date: Date, now: Date = Date()) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 60 {
            return "刚刚"
        }
        let minutes = Int(elapsed / 60)
        if minutes < 60 {
            return "\(minutes) 分钟前"
        }
        let hours = Int(elapsed / 3600)
        if hours < 24 {
            return "\(hours) 小时前"
        }
        let days = Int(elapsed / 86400)
        return "\(days) 天前"
    }

    public static func fullLabel(_ date: Date, now: Date = Date()) -> String {
        let relative = relativeLabel(date, now: now)
        let formatter = DateFormatter()
        if Calendar.current.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm:ss"
        } else {
            formatter.dateFormat = "MM-dd HH:mm"
        }
        return "\(relative) (\(formatter.string(from: date)))"
    }
}
