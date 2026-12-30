import Foundation

// MARK: - App Rules

public enum AppMatchMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case processPathWildcard = "PROCESS-PATH-WILDCARD"
    case processName = "PROCESS-NAME"
    case processPath = "PROCESS-PATH"
    case processNameWildcard = "PROCESS-NAME-WILDCARD"
    case processNameRegex = "PROCESS-NAME-REGEX"
    case processPathRegex = "PROCESS-PATH-REGEX"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .processPathWildcard: return "整包路径通配（推荐）"
        case .processName: return "进程名精确匹配"
        case .processPath: return "完整路径精确匹配"
        case .processNameWildcard: return "进程名通配"
        case .processNameRegex: return "进程名正则"
        case .processPathRegex: return "路径正则"
        }
    }

    public var shortLabel: String {
        switch self {
        case .processPathWildcard: return "整包"
        case .processName: return "进程名"
        case .processPath: return "路径"
        case .processNameWildcard: return "名称通配"
        case .processNameRegex: return "名称正则"
        case .processPathRegex: return "路径正则"
        }
    }
}

public enum SubConditionKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case domain = "DOMAIN"
    case domainSuffix = "DOMAIN-SUFFIX"
    case domainKeyword = "DOMAIN-KEYWORD"
    case ipCidr = "IP-CIDR"
    case ipCidr6 = "IP-CIDR6"
    case dstPort = "DST-PORT"
    case network = "NETWORK"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .domain: return "域名精确"
        case .domainSuffix: return "域名后缀"
        case .domainKeyword: return "域名关键字"
        case .ipCidr: return "IPv4 网段"
        case .ipCidr6: return "IPv6 网段"
        case .dstPort: return "目标端口"
        case .network: return "传输协议"
        }
    }

    public var supportsNoResolve: Bool {
        self == .ipCidr || self == .ipCidr6
    }

    public var placeholder: String {
        switch self {
        case .domain: return "example.com"
        case .domainSuffix: return "openai.com"
        case .domainKeyword: return "google"
        case .ipCidr: return "100.64.0.0/10"
        case .ipCidr6: return "::/0"
        case .dstPort: return "443"
        case .network: return "UDP"
        }
    }
}

public struct AppSubCondition: Codable, Identifiable, Hashable {
    public var id: UUID
    public var kind: SubConditionKind
    public var value: String
    public var negated: Bool
    public var noResolve: Bool

    public init(
        id: UUID = UUID(),
        kind: SubConditionKind,
        value: String,
        negated: Bool = false,
        noResolve: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.value = value
        self.negated = negated
        self.noResolve = noResolve
    }
}

public struct AppRule: Codable, Identifiable, Hashable {
    public var id: UUID
    public var displayName: String
    public var appBundlePath: String?
    public var matchMode: AppMatchMode
    public var content: String
    public var target: String
    public var enabled: Bool
    public var note: String
    public var subConditions: [AppSubCondition]

    public init(
        id: UUID = UUID(),
        displayName: String,
        appBundlePath: String? = nil,
        matchMode: AppMatchMode = .processPathWildcard,
        content: String,
        target: String,
        enabled: Bool = true,
        note: String = "",
        subConditions: [AppSubCondition] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.appBundlePath = appBundlePath
        self.matchMode = matchMode
        self.content = content
        self.target = target
        self.enabled = enabled
        self.note = note
        self.subConditions = subConditions
    }
}

// MARK: - General Rules

public enum GeneralRuleCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    case domain = "domain"
    case ip = "ip"
    case portAndLogic = "portAndLogic"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .domain: return "域名规则"
        case .ip: return "IP / 网段规则"
        case .portAndLogic: return "端口 / 协议 / 复合"
        }
    }
}

public enum GeneralRuleAction: String, Codable, CaseIterable, Identifiable, Hashable {
    case domain = "DOMAIN"
    case domainSuffix = "DOMAIN-SUFFIX"
    case domainKeyword = "DOMAIN-KEYWORD"
    case domainWildcard = "DOMAIN-WILDCARD"
    case domainRegex = "DOMAIN-REGEX"
    case geosite = "GEOSITE"

    case ipCidr = "IP-CIDR"
    case ipCidr6 = "IP-CIDR6"
    case ipAsn = "IP-ASN"
    case geoip = "GEOIP"
    case srcIpCidr = "SRC-IP-CIDR"

    case dstPort = "DST-PORT"
    case srcPort = "SRC-PORT"
    case network = "NETWORK"
    case and = "AND"
    case or = "OR"
    case not = "NOT"

    public var id: String { rawValue }

    public var category: GeneralRuleCategory {
        switch self {
        case .domain, .domainSuffix, .domainKeyword, .domainWildcard, .domainRegex, .geosite:
            return .domain
        case .ipCidr, .ipCidr6, .ipAsn, .geoip, .srcIpCidr:
            return .ip
        case .dstPort, .srcPort, .network, .and, .or, .not:
            return .portAndLogic
        }
    }

    public var supportsNoResolve: Bool {
        switch self {
        case .ipCidr, .ipCidr6, .ipAsn, .geoip, .srcIpCidr:
            return true
        default:
            return false
        }
    }

    public var supportsSrc: Bool {
        switch self {
        case .ipCidr, .ipCidr6, .geoip, .ipAsn:
            return true
        default:
            return false
        }
    }

    public var placeholder: String {
        switch self {
        case .domain: return "example.com"
        case .domainSuffix: return "github.com"
        case .domainKeyword: return "openai"
        case .domainWildcard: return "*.example.com"
        case .domainRegex: return "^.+\\.example\\.com$"
        case .geosite: return "private"
        case .ipCidr: return "100.64.0.0/10"
        case .ipCidr6: return "fd7a:115c:a1e0::/48"
        case .ipAsn: return "13335"
        case .geoip: return "LAN"
        case .srcIpCidr: return "192.168.1.0/24"
        case .dstPort: return "443"
        case .srcPort: return "53"
        case .network: return "UDP"
        case .and: return "((NETWORK,UDP),(DST-PORT,443))"
        case .or: return "((DST-PORT,80),(DST-PORT,443))"
        case .not: return "((DST-PORT,53))"
        }
    }
}

public struct GeneralRule: Codable, Identifiable, Hashable {
    public var id: UUID
    public var action: GeneralRuleAction
    public var content: String
    public var target: String
    public var noResolve: Bool
    public var src: Bool
    public var enabled: Bool
    public var note: String

    public init(
        id: UUID = UUID(),
        action: GeneralRuleAction,
        content: String,
        target: String,
        noResolve: Bool = true,
        src: Bool = false,
        enabled: Bool = true,
        note: String = ""
    ) {
        self.id = id
        self.action = action
        self.content = content
        self.target = target
        self.noResolve = noResolve
        self.src = src
        self.enabled = enabled
        self.note = note
    }
}

// MARK: - Persisted App Config

public struct PersistedConfig: Codable, Equatable {
    public static let defaultBuiltInTargets: [String] = ["REJECT-DROP", "REJECT", "DIRECT"]

    public var controllerURL: String
    public var controllerSecret: String
    public var bucketOrder: [String]
    public var appRules: [AppRule]
    public var generalRules: [GeneralRule]
    public var closeAffectedConnectionsOnApply: Bool
    public var probeProxyOverride: String
    public var unlockTestsCustomPath: String
    public var unlockTestsCustomDownloadURL: String
    public var nodeSlotCount: Int
    public var nodeSlotAssignments: [String: Int]

    enum CodingKeys: String, CodingKey {
        case controllerURL
        case controllerSecret
        case bucketOrder
        case appRules
        case generalRules
        case closeAffectedConnectionsOnApply
        case probeProxyOverride
        case unlockTestsCustomPath
        case unlockTestsCustomDownloadURL
        case nodeSlotCount
        case nodeSlotAssignments
    }

    public init(
        controllerURL: String = "http://127.0.0.1:9090",
        controllerSecret: String = "",
        bucketOrder: [String] = PersistedConfig.defaultBuiltInTargets,
        appRules: [AppRule] = [],
        generalRules: [GeneralRule] = [],
        closeAffectedConnectionsOnApply: Bool = true,
        probeProxyOverride: String = "",
        unlockTestsCustomPath: String = "",
        unlockTestsCustomDownloadURL: String = "",
        nodeSlotCount: Int = ProviderNaming.defaultNodeSlotCount,
        nodeSlotAssignments: [String: Int] = [:]
    ) {
        self.controllerURL = controllerURL
        self.controllerSecret = controllerSecret
        self.bucketOrder = bucketOrder
        self.appRules = appRules
        self.generalRules = generalRules
        self.closeAffectedConnectionsOnApply = closeAffectedConnectionsOnApply
        self.probeProxyOverride = probeProxyOverride
        self.unlockTestsCustomPath = unlockTestsCustomPath
        self.unlockTestsCustomDownloadURL = unlockTestsCustomDownloadURL
        self.nodeSlotCount = max(1, nodeSlotCount)
        self.nodeSlotAssignments = nodeSlotAssignments
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.controllerURL = try c.decodeIfPresent(String.self, forKey: .controllerURL) ?? "http://127.0.0.1:9090"
        self.controllerSecret = try c.decodeIfPresent(String.self, forKey: .controllerSecret) ?? ""
        self.bucketOrder = try c.decodeIfPresent([String].self, forKey: .bucketOrder) ?? Self.defaultBuiltInTargets
        self.appRules = try c.decodeIfPresent([AppRule].self, forKey: .appRules) ?? []
        self.generalRules = try c.decodeIfPresent([GeneralRule].self, forKey: .generalRules) ?? []
        self.closeAffectedConnectionsOnApply = try c.decodeIfPresent(Bool.self, forKey: .closeAffectedConnectionsOnApply) ?? true
        self.probeProxyOverride = try c.decodeIfPresent(String.self, forKey: .probeProxyOverride) ?? ""
        self.unlockTestsCustomPath = try c.decodeIfPresent(String.self, forKey: .unlockTestsCustomPath) ?? ""
        self.unlockTestsCustomDownloadURL = try c.decodeIfPresent(String.self, forKey: .unlockTestsCustomDownloadURL) ?? ""
        let decodedSlotCount = try c.decodeIfPresent(Int.self, forKey: .nodeSlotCount) ?? ProviderNaming.defaultNodeSlotCount
        self.nodeSlotCount = max(1, decodedSlotCount)
        self.nodeSlotAssignments = try c.decodeIfPresent([String: Int].self, forKey: .nodeSlotAssignments) ?? [:]
    }
}

// MARK: - Runtime / UI Discovery Models

public struct InstalledApp: Identifiable, Hashable {
    public var id: String { bundlePath }
    public let name: String
    public let bundlePath: String
    public let bundleIdentifier: String?
    public let executableName: String?
    public let executablePath: String?

    public init(
        name: String,
        bundlePath: String,
        bundleIdentifier: String?,
        executableName: String?,
        executablePath: String?
    ) {
        self.name = name
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.executableName = executableName
        self.executablePath = executablePath
    }

    public var wildcardPath: String {
        "\(bundlePath)/*"
    }
}

public struct ClashConnection: Identifiable, Hashable {
    public let id: String
    public let process: String
    public let processPath: String
    public let network: String
    public let host: String
    public let destinationIP: String
    public let destinationPort: String
    public let rule: String
    public let rulePayload: String
    public let chains: [String]
    public let uploadBytes: Int64
    public let downloadBytes: Int64

    public init(
        id: String,
        process: String,
        processPath: String,
        network: String,
        host: String,
        destinationIP: String,
        destinationPort: String,
        rule: String,
        rulePayload: String,
        chains: [String],
        uploadBytes: Int64,
        downloadBytes: Int64
    ) {
        self.id = id
        self.process = process
        self.processPath = processPath
        self.network = network
        self.host = host
        self.destinationIP = destinationIP
        self.destinationPort = destinationPort
        self.rule = rule
        self.rulePayload = rulePayload
        self.chains = chains
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
    }

    public var displayDestination: String {
        let dest = host.isEmpty ? destinationIP : host
        if destinationPort.isEmpty { return dest }
        return "\(dest):\(destinationPort)"
    }

    public var displayChain: String {
        chains.reversed().joined(separator: " → ")
    }
}

public struct RuleProviderInfo: Identifiable, Hashable {
    public var id: String { name }
    public let name: String
    public let behavior: String
    public let ruleCount: Int
    public let updatedAt: String?

    public init(name: String, behavior: String, ruleCount: Int, updatedAt: String?) {
        self.name = name
        self.behavior = behavior
        self.ruleCount = ruleCount
        self.updatedAt = updatedAt
    }
}
