import Foundation
import Combine

@MainActor
public final class RuleStore: ObservableObject {
    @Published public var config: PersistedConfig
    @Published public var installedApps: [InstalledApp] = []
    @Published public var availableProxyGroups: [String] = []
    @Published public var availableNodes: [String] = []
    @Published public var mountedProviders: [RuleProviderInfo] = []
    @Published public var mountedSlotCount: Int = 0
    @Published public var overflowSingleNodeTargets: [String] = []
    @Published public var unmountedRuleTargets: [String] = []
    @Published public var isControllerConnected = false
    @Published public private(set) var controllerRefreshGeneration: Int = 0
    @Published public var controllerVersion: String = ""
    @Published public var connections: [ClashConnection] = []
    @Published public var hasUnsavedChanges = false
    @Published public var isApplying = false
    @Published public var isBinding = false
    @Published public var isRefreshingController = false
    @Published public var isRefreshingApps = false
    @Published public var statusMessage: String = ""
    @Published public var statusIsError = false
    @Published public private(set) var canUndoDelete = false

    public let dataDirectory: URL
    public let rulesFileURL: URL
    public let rulesetsDirectory: URL
    public let bridgeScriptURL: URL

    private let enableFlClashIntegration: Bool
    private var lastAppliedAppRules: [AppRule] = []
    private var lastAppliedGeneralRules: [GeneralRule] = []
    private var lastDeletedAppRule: (rule: AppRule, index: Int)?
    private var lastDeletedGeneralRule: (rule: GeneralRule, index: Int)?
    private static let binderQueue = DispatchQueue(label: "io.github.flclash-rule-manager.binder", qos: .userInitiated)

    public init(dataDirectory: URL? = nil, enableFlClashIntegration: Bool = true) {
        let baseDir: URL
        if let dataDirectory {
            baseDir = dataDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("FlClashRuleManager", isDirectory: true)
        }
        self.dataDirectory = baseDir
        self.rulesFileURL = baseDir.appendingPathComponent("rules.json")
        self.rulesetsDirectory = baseDir.appendingPathComponent("rulesets", isDirectory: true)
        self.bridgeScriptURL = baseDir.appendingPathComponent("flclash-bridge.js")
        self.enableFlClashIntegration = enableFlClashIntegration
        self.config = PersistedConfig()

        ensureDirectories()
        let loadFailed = loadConfigFromDisk()
        if enableFlClashIntegration && !loadFailed {
            autoFillControllerFromFlClashIfNeeded()
        }
        syncBucketOrderWithKnownTargets()
        if enableFlClashIntegration && !loadFailed {
            _ = try? writeLocalArtifacts()
            refreshInstalledApps()
        } else if enableFlClashIntegration {
            refreshInstalledApps()
        }
    }

    // MARK: - Directories & Persistence

    private func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: rulesetsDirectory, withIntermediateDirectories: true)
    }

    @discardableResult
    public func loadConfigFromDisk() -> Bool {
        guard FileManager.default.fileExists(atPath: rulesFileURL.path),
              let data = try? Data(contentsOf: rulesFileURL) else {
            return false
        }
        do {
            let decoded = try JSONDecoder().decode(PersistedConfig.self, from: data)
            config = decoded
            lastAppliedAppRules = decoded.appRules
            lastAppliedGeneralRules = decoded.generalRules
            hasUnsavedChanges = false
            return false
        } catch {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyyMMdd-HHmmss"
            let backupURL = dataDirectory.appendingPathComponent("rules.json.corrupt.\(fmt.string(from: Date()))")
            try? data.write(to: backupURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: Int16(0o600))],
                ofItemAtPath: backupURL.path
            )
            setStatus("读取规则配置失败，已备份损坏文件至 \(backupURL.lastPathComponent)：\(error.localizedDescription)", isError: true)
            return true
        }
    }

    public func saveConfigToDisk() throws {
        ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: rulesFileURL, options: .atomic)
        // Restrict local config permissions since rules.json may hold the controller secret.
        try? FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o600))],
            ofItemAtPath: rulesFileURL.path
        )
    }

    public func exportConfigData(includeSecret: Bool = false) throws -> Data {
        var exportCopy = config
        if !includeSecret {
            exportCopy.controllerSecret = ""
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(exportCopy)
    }

    public func importConfig(from data: Data) throws {
        var decoded = try JSONDecoder().decode(PersistedConfig.self, from: data)
        if decoded.controllerSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            decoded.controllerSecret = config.controllerSecret
        }
        if decoded.controllerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            decoded.controllerURL = config.controllerURL
        }
        config = decoded
        syncBucketOrderWithKnownTargets()
        markDirty()
        setStatus("已导入备份配置（已保留本机控制器连接设置），点击「应用并热更新」使其生效", isError: false)
    }

    // MARK: - Targets, Buckets & Hidden Node Slots

    private func isSingleNodeTargetName(_ target: String) -> Bool {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if PersistedConfig.defaultBuiltInTargets.contains(trimmed.uppercased()) {
            return false
        }
        if ProviderNaming.isInternalSlotGroup(trimmed) {
            return false
        }
        if availableProxyGroups.contains(trimmed) {
            return false
        }
        return availableNodes.contains(trimmed)
    }

    public var allTargets: [String] {
        var result: [String] = []
        var seen: Set<String> = []
        func appendUnique(_ target: String) {
            let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !ProviderNaming.isInternalSlotGroup(trimmed),
                  !isSingleNodeTargetName(trimmed),
                  seen.insert(trimmed).inserted else { return }
            result.append(trimmed)
        }
        for target in config.bucketOrder { appendUnique(target) }
        for target in PersistedConfig.defaultBuiltInTargets { appendUnique(target) }
        for target in availableProxyGroups { appendUnique(target) }
        for rule in config.appRules where !isSingleNodeTargetName(rule.target) { appendUnique(rule.target) }
        for rule in config.generalRules where !isSingleNodeTargetName(rule.target) { appendUnique(rule.target) }
        return result
    }

    public func syncBucketOrderWithKnownTargets() {
        let merged = allTargets
        if merged != config.bucketOrder {
            config.bucketOrder = merged
        }
    }

    /// Collects distinct active single-node targets across enabled rules in deterministic order.
    public func activeSingleNodeTargets() -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        func record(_ target: String) {
            let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isSingleNodeTargetName(trimmed), seen.insert(trimmed).inserted else { return }
            result.append(trimmed)
        }
        for rule in config.appRules where rule.enabled { record(rule.target) }
        for rule in config.generalRules where rule.enabled { record(rule.target) }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Deterministically reconciles `config.nodeSlotAssignments` so rules sharing the same node share 1 slot,
    /// unused slots are reclaimed, and newly picked nodes grab the lowest free slot.
    @discardableResult
    public func reconcileNodeSlotAssignments() -> [String: Int] {
        let activeNodes = activeSingleNodeTargets()
        let activeSet = Set(activeNodes)
        let capacity = max(1, max(config.nodeSlotCount, mountedSlotCount))

        var updated: [String: Int] = [:]
        var usedSlots: Set<Int> = []
        for (node, slot) in config.nodeSlotAssignments {
            guard activeSet.contains(node),
                  slot >= 1, slot <= capacity,
                  usedSlots.insert(slot).inserted else { continue }
            updated[node] = slot
        }

        for node in activeNodes where updated[node] == nil {
            if let freeSlot = (1...capacity).first(where: { !usedSlots.contains($0) }) {
                updated[node] = freeSlot
                usedSlots.insert(freeSlot)
            }
        }

        if config.nodeSlotAssignments != updated {
            config.nodeSlotAssignments = updated
        }
        return updated
    }

    public func slotIndex(forNode target: String) -> Int? {
        config.nodeSlotAssignments[target.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    private func computeMountedSlotCount(from providers: [RuleProviderInfo]) -> Int {
        providers.compactMap { ProviderNaming.slotIndex(fromProviderId: $0.name) }.max() ?? 0
    }

    public func moveBucket(from offsets: IndexSet, to destination: Int) {
        let items = offsets.sorted().map { config.bucketOrder[$0] }
        let removedBeforeDestination = offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) {
            config.bucketOrder.remove(at: index)
        }
        let targetIndex = max(0, min(config.bucketOrder.count, destination - removedBeforeDestination))
        config.bucketOrder.insert(contentsOf: items, at: targetIndex)
        markDirty()
    }

    public func moveBucketUp(_ target: String) {
        guard let idx = config.bucketOrder.firstIndex(of: target), idx > 0 else { return }
        config.bucketOrder.swapAt(idx, idx - 1)
        markDirty()
    }

    public func moveBucketDown(_ target: String) {
        guard let idx = config.bucketOrder.firstIndex(of: target),
              idx < config.bucketOrder.count - 1 else { return }
        config.bucketOrder.swapAt(idx, idx + 1)
        markDirty()
    }

    // MARK: - Bridge Script & Ruleset YAML Generation

    public var generatedBridgeScript: String {
        ProviderNaming.generateBridgeScript(
            rulesetsDir: rulesetsDirectory.path,
            bucketOrder: allTargets,
            nodeSlotCount: config.nodeSlotCount
        )
    }

    public func generatedRulesetBuckets() -> [String: [String]] {
        var buckets: [String: [String]] = [:]
        for target in allTargets {
            buckets[target] = []
        }

        for rule in config.appRules where rule.enabled && !isSingleNodeTargetName(rule.target) {
            let line = ProviderNaming.classicalRuleLine(for: rule)
            guard !line.isEmpty else { continue }
            buckets[rule.target, default: []].append(line)
        }

        for rule in config.generalRules where rule.enabled && !isSingleNodeTargetName(rule.target) {
            let line = ProviderNaming.classicalRuleLine(for: rule)
            guard !line.isEmpty else { continue }
            buckets[rule.target, default: []].append(line)
        }

        return buckets
    }

    public func generatedSlotRulesets() -> [Int: [String]] {
        let assignments = reconcileNodeSlotAssignments()
        let slotCap = max(1, max(config.nodeSlotCount, mountedSlotCount))
        var slots: [Int: [String]] = [:]
        for idx in 1...slotCap {
            slots[idx] = []
        }

        for rule in config.appRules where rule.enabled && isSingleNodeTargetName(rule.target) {
            let trimmed = rule.target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let slot = assignments[trimmed], slot >= 1, slot <= slotCap else { continue }
            let line = ProviderNaming.classicalRuleLine(for: rule)
            guard !line.isEmpty else { continue }
            slots[slot, default: []].append(line)
        }

        for rule in config.generalRules where rule.enabled && isSingleNodeTargetName(rule.target) {
            let trimmed = rule.target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let slot = assignments[trimmed], slot >= 1, slot <= slotCap else { continue }
            let line = ProviderNaming.classicalRuleLine(for: rule)
            guard !line.isEmpty else { continue }
            slots[slot, default: []].append(line)
        }

        return slots
    }

    @discardableResult
    public func writeLocalArtifacts() throws -> [String: String] {
        ensureDirectories()
        _ = reconcileNodeSlotAssignments()
        try saveConfigToDisk()

        let buckets = generatedRulesetBuckets()
        let slotBuckets = generatedSlotRulesets()
        let resolvedFlClashPaths = enableFlClashIntegration ? FlClashAutoBinder.resolvedFrmProviderPaths() : [:]
        let fm = FileManager.default
        var writtenIds: [String: String] = [:]

        func writeRuleset(id: String, lines: [String]) throws {
            let yaml = ProviderNaming.generateRulesetYAML(lines: lines)
            let fileURL = rulesetsDirectory.appendingPathComponent("\(id).yaml")
            try yaml.write(to: fileURL, atomically: true, encoding: .utf8)

            // FlClash v0.9.x rewrites type:file provider paths into its hashed profile directory.
            // Mirror directly to that exact resolved path so PUT /providers/rules/<id> hot-reloads cleanly.
            if let resolvedPath = resolvedFlClashPaths[id] {
                let targetURL = URL(fileURLWithPath: resolvedPath)
                try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try yaml.write(to: targetURL, atomically: true, encoding: .utf8)
            }
        }

        for (target, lines) in buckets {
            let id = ProviderNaming.providerId(for: target)
            try writeRuleset(id: id, lines: lines)
            writtenIds[target] = id
        }

        for (slotIdx, lines) in slotBuckets.sorted(by: { $0.key < $1.key }) {
            let id = ProviderNaming.slotProviderId(index: slotIdx)
            try writeRuleset(id: id, lines: lines)
            writtenIds[ProviderNaming.slotGroupName(index: slotIdx)] = id
        }

        let script = generatedBridgeScript
        try script.write(to: bridgeScriptURL, atomically: true, encoding: .utf8)

        return writtenIds
    }

    // MARK: - Rule Mutations

    public func isNodeTarget(_ target: String) -> Bool {
        isSingleNodeTargetName(target)
    }

    public func recomputeUnmountedTargets() {
        let assignments = reconcileNodeSlotAssignments()
        let activeNodes = activeSingleNodeTargets()

        guard !activeNodes.isEmpty else {
            unmountedRuleTargets = []
            overflowSingleNodeTargets = []
            return
        }

        if mountedSlotCount == 0 {
            // Still on a legacy bridge script with no hidden `frm-slot-*` pool mounted.
            let mountedIds = Set(mountedProviders.map { $0.name })
            let legacyMissing = activeNodes.filter { !mountedIds.contains(ProviderNaming.providerId(for: $0)) }
            unmountedRuleTargets = legacyMissing
            overflowSingleNodeTargets = []
            return
        }

        let overflow = activeNodes.filter { node in
            guard let slot = assignments[node] else { return true }
            return slot > mountedSlotCount
        }
        overflowSingleNodeTargets = overflow
        unmountedRuleTargets = overflow
    }

    private func markDirty() {
        hasUnsavedChanges = true
        recomputeUnmountedTargets()
    }

    public func addAppRule(_ rule: AppRule) {
        config.appRules.append(rule)
        syncBucketOrderWithKnownTargets()
        markDirty()
    }

    public func addAppRules(_ rules: [AppRule]) {
        config.appRules.append(contentsOf: rules)
        syncBucketOrderWithKnownTargets()
        markDirty()
    }

    public func updateAppRule(_ rule: AppRule) {
        if let idx = config.appRules.firstIndex(where: { $0.id == rule.id }) {
            config.appRules[idx] = rule
        } else {
            config.appRules.append(rule)
        }
        syncBucketOrderWithKnownTargets()
        markDirty()
    }

    /// Returns IDs of enabled AppRules that produce the exact same normalized matching condition.
    public var conflictingAppRuleIds: Set<UUID> {
        var grouped: [String: [UUID]] = [:]
        for rule in config.appRules where rule.enabled {
            let key = ProviderNaming.classicalRuleLine(for: rule)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !key.isEmpty else { continue }
            grouped[key, default: []].append(rule.id)
        }
        var conflicts: Set<UUID> = []
        for ids in grouped.values where ids.count > 1 {
            conflicts.formUnion(ids)
        }
        return conflicts
    }

    public func deleteAppRule(id: UUID) {
        guard let idx = config.appRules.firstIndex(where: { $0.id == id }) else { return }
        let removed = config.appRules.remove(at: idx)
        lastDeletedAppRule = (removed, idx)
        lastDeletedGeneralRule = nil
        canUndoDelete = true
        markDirty()
        setStatus("已删除应用规则「\(removed.displayName)」", isError: false)
    }

    public func toggleAppRule(id: UUID) {
        guard let idx = config.appRules.firstIndex(where: { $0.id == id }) else { return }
        config.appRules[idx].enabled.toggle()
        markDirty()
    }

    public func addGeneralRule(_ rule: GeneralRule) {
        config.generalRules.append(rule)
        syncBucketOrderWithKnownTargets()
        markDirty()
    }

    public func updateGeneralRule(_ rule: GeneralRule) {
        if let idx = config.generalRules.firstIndex(where: { $0.id == rule.id }) {
            config.generalRules[idx] = rule
        } else {
            config.generalRules.append(rule)
        }
        syncBucketOrderWithKnownTargets()
        markDirty()
    }

    public func deleteGeneralRule(id: UUID) {
        guard let idx = config.generalRules.firstIndex(where: { $0.id == id }) else { return }
        let removed = config.generalRules.remove(at: idx)
        lastDeletedGeneralRule = (removed, idx)
        lastDeletedAppRule = nil
        canUndoDelete = true
        markDirty()
        setStatus("已删除通用规则「\(removed.action.rawValue)」", isError: false)
    }

    public func undoLastDelete() {
        if let (rule, idx) = lastDeletedAppRule {
            let safeIndex = max(0, min(config.appRules.count, idx))
            config.appRules.insert(rule, at: safeIndex)
            lastDeletedAppRule = nil
            canUndoDelete = false
            syncBucketOrderWithKnownTargets()
            markDirty()
            setStatus("已撤销删除「\(rule.displayName)」", isError: false)
        } else if let (rule, idx) = lastDeletedGeneralRule {
            let safeIndex = max(0, min(config.generalRules.count, idx))
            config.generalRules.insert(rule, at: safeIndex)
            lastDeletedGeneralRule = nil
            canUndoDelete = false
            syncBucketOrderWithKnownTargets()
            markDirty()
            setStatus("已撤销删除「\(rule.action.rawValue)」", isError: false)
        }
    }

    public func toggleGeneralRule(id: UUID) {
        guard let idx = config.generalRules.firstIndex(where: { $0.id == id }) else { return }
        config.generalRules[idx].enabled.toggle()
        markDirty()
    }

    // MARK: - One-Click Presets (Idempotent)

    @discardableResult
    public func addPresetTailscaleDirect() -> Int {
        let items: [(GeneralRuleAction, String, String, Bool, String)] = [
            (.ipCidr, "100.64.0.0/10", "DIRECT", true, "Tailscale IPv4 网段 & MagicDNS 直连"),
            (.ipCidr6, "fd7a:115c:a1e0::/48", "DIRECT", true, "Tailscale IPv6 网段直连")
        ]
        return addPresetItems(items)
    }

    @discardableResult
    public func addPresetEasyTierDirect() -> Int {
        let items: [(GeneralRuleAction, String, String, Bool, String)] = [
            (.ipCidr, "10.126.126.0/24", "DIRECT", true, "EasyTier 默认虚拟网段直连")
        ]
        return addPresetItems(items)
    }

    @discardableResult
    public func addPresetLANDirect() -> Int {
        let items: [(GeneralRuleAction, String, String, Bool, String)] = [
            (.geosite, "private", "DIRECT", false, "局域网私有域名直连"),
            (.geoip, "LAN", "DIRECT", true, "局域网 IP 段直连")
        ]
        return addPresetItems(items)
    }

    @discardableResult
    public func addPresetBlockQUIC() -> Int {
        let items: [(GeneralRuleAction, String, String, Bool, String)] = [
            (.and, "((NETWORK,UDP),(DST-PORT,443))", "REJECT-DROP", false, "全局禁用 QUIC（UDP 443）")
        ]
        return addPresetItems(items)
    }

    private func addPresetItems(_ items: [(GeneralRuleAction, String, String, Bool, String)]) -> Int {
        var added = 0
        for (action, content, target, noResolve, note) in items {
            let exists = config.generalRules.contains {
                $0.action == action &&
                $0.content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == content.lowercased() &&
                $0.target == target
            }
            if !exists {
                config.generalRules.append(GeneralRule(
                    action: action,
                    content: content,
                    target: target,
                    noResolve: noResolve,
                    src: false,
                    enabled: true,
                    note: note
                ))
                added += 1
            }
        }
        if added > 0 {
            syncBucketOrderWithKnownTargets()
            markDirty()
            setStatus("已添加 \(added) 条预设规则，点击「应用并热更新」生效", isError: false)
        } else {
            setStatus("该预设规则已存在，无需重复添加", isError: false)
        }
        return added
    }

    // MARK: - Installed App Discovery

    public func refreshInstalledApps() {
        guard !isRefreshingApps else { return }
        isRefreshingApps = true
        Task.detached(priority: .userInitiated) {
            let apps = AppScanner.scanInstalledApps()
            await MainActor.run {
                self.installedApps = apps
                self.isRefreshingApps = false
            }
        }
    }

    // MARK: - FlClash Controller Operations

    public func updateControllerSettings(url: String, secret: String) {
        config.controllerURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        config.controllerSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        try? saveConfigToDisk()
    }

    private func autoFillControllerFromFlClashIfNeeded() {
        let needsFill = config.controllerSecret.isEmpty
            || config.controllerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || config.controllerURL == "http://127.0.0.1:9090"
        guard needsFill, let detected = FlClashAutoBinder.readFlClashControllerSettings() else {
            return
        }
        if config.controllerURL != detected.controllerURL || config.controllerSecret != detected.secret {
            config.controllerURL = detected.controllerURL
            config.controllerSecret = detected.secret
            try? saveConfigToDisk()
        }
    }

    @discardableResult
    public func syncControllerFromFlClash() -> Bool {
        guard let detected = FlClashAutoBinder.readFlClashControllerSettings() else {
            setStatus("未在 FlClash 配置中检测到已开启的外部控制器，请点击下方「一键自动接入 FlClash」。", isError: true)
            return false
        }
        config.controllerURL = detected.controllerURL
        config.controllerSecret = detected.secret
        try? saveConfigToDisk()
        return true
    }

    private func makeClient() -> ClashControllerClient {
        ClashControllerClient(baseURL: config.controllerURL, secret: config.controllerSecret)
    }

    public func refreshControllerState(showStatus: Bool = false) async {
        isRefreshingController = true
        defer {
            isRefreshingController = false
            controllerRefreshGeneration &+= 1
        }

        let client = makeClient()
        do {
            let version = try await client.fetchVersion()
            let targets = (try? await client.fetchProxyTargets()) ?? ProxyTargets(groups: [], nodes: [])
            let providers = (try? await client.fetchRuleProviders()) ?? []

            isControllerConnected = true
            controllerVersion = version
            availableProxyGroups = targets.groups
            availableNodes = targets.nodes
            mountedProviders = providers.filter { $0.name.hasPrefix("frm-") }
            mountedSlotCount = computeMountedSlotCount(from: mountedProviders)
            syncBucketOrderWithKnownTargets()
            recomputeUnmountedTargets()

            if showStatus {
                setStatus(
                    "已连接 FlClash (\(version))：\(targets.groups.count) 个策略组、\(targets.nodes.count) 个节点",
                    isError: false
                )
            }
        } catch {
            isControllerConnected = false
            controllerVersion = ""
            mountedProviders = []
            mountedSlotCount = 0
            overflowSingleNodeTargets = []
            unmountedRuleTargets = []
            if showStatus {
                setStatus("连接失败：\(error.localizedDescription)（请确认已在 FlClash 中开启外部控制器）", isError: true)
            }
        }
    }

    public func expandNodeSlotsAndRebind() async {
        let needed = activeSingleNodeTargets().count
        if needed > config.nodeSlotCount {
            config.nodeSlotCount = max(config.nodeSlotCount + 8, needed)
        } else if !overflowSingleNodeTargets.isEmpty {
            config.nodeSlotCount = max(config.nodeSlotCount + 8, mountedSlotCount + overflowSingleNodeTargets.count)
        }
        try? saveConfigToDisk()
        await autoBindToFlClash()
    }

    public func applyAndHotReload() async {
        isApplying = true
        defer {
            isApplying = false
            controllerRefreshGeneration &+= 1
        }

        let client = makeClient()
        let writtenIds: [String: String]
        do {
            if let targets = try? await client.fetchProxyTargets() {
                availableProxyGroups = targets.groups
                availableNodes = targets.nodes
                syncBucketOrderWithKnownTargets()
            }
            writtenIds = try writeLocalArtifacts()
            hasUnsavedChanges = false
        } catch {
            setStatus("写入本地规则文件失败：\(error.localizedDescription)", isError: true)
            return
        }

        do {
            let providers = try await client.fetchRuleProviders()
            let mounted = providers.filter { $0.name.hasPrefix("frm-") }
            mountedProviders = mounted
            mountedSlotCount = computeMountedSlotCount(from: mounted)
            isControllerConnected = true
            recomputeUnmountedTargets()

            if mounted.isEmpty {
                setStatus(
                    "本地规则文件已保存（\(writtenIds.count) 个规则集），但 FlClash 尚未挂载 frm-* 脚本。请点击「一键自动接入 FlClash」。",
                    isError: false
                )
                return
            }

            // Rewrite local artifacts once more if mountedSlotCount changed so mirrored paths stay exact.
            _ = try? writeLocalArtifacts()

            // Dynamically bind active single nodes to their hidden FRM-Slot-* selector groups (zero restart!).
            let assignments = reconcileNodeSlotAssignments()
            var boundNodes: [String] = []
            var usedSlotIndices: Set<Int> = []
            var failures: [String] = []

            if mountedSlotCount > 0 {
                for (nodeName, slotIdx) in assignments.sorted(by: { $0.value < $1.value }) where slotIdx <= mountedSlotCount {
                    usedSlotIndices.insert(slotIdx)
                    do {
                        try await client.selectProxy(
                            group: ProviderNaming.slotGroupName(index: slotIdx),
                            node: nodeName
                        )
                        boundNodes.append(nodeName)
                    } catch {
                        failures.append("槽位\(slotIdx)(\(nodeName)): \(error.localizedDescription)")
                    }
                }
                // Best-effort reset of unused mounted slots to DIRECT.
                for slotIdx in 1...mountedSlotCount where !usedSlotIndices.contains(slotIdx) {
                    try? await client.selectProxy(
                        group: ProviderNaming.slotGroupName(index: slotIdx),
                        node: "DIRECT"
                    )
                }
            }

            var reloadedCount = 0
            for provider in mounted {
                do {
                    try await client.reloadRuleProvider(id: provider.name)
                    reloadedCount += 1
                } catch {
                    failures.append("\(provider.name): \(error.localizedDescription)")
                }
            }

            if let refreshed = try? await client.fetchRuleProviders() {
                mountedProviders = refreshed.filter { $0.name.hasPrefix("frm-") }
                mountedSlotCount = computeMountedSlotCount(from: mountedProviders)
            }
            recomputeUnmountedTargets()

            var closedCount = 0
            if config.closeAffectedConnectionsOnApply && failures.isEmpty {
                closedCount = await closeAffectedConnections(using: client)
            }
            if failures.isEmpty {
                lastAppliedAppRules = config.appRules
                lastAppliedGeneralRules = config.generalRules
            }
            let closedNote = closedCount > 0 ? "（已自动断开 \(closedCount) 条受影响旧连接）" : ""
            let slotNote: String
            if !boundNodes.isEmpty {
                let preview = boundNodes.prefix(2).joined(separator: "、")
                let suffix = boundNodes.count > 2 ? " 等 \(boundNodes.count) 个" : ""
                slotNote = "，已生效单节点：\(preview)\(suffix)"
            } else {
                slotNote = ""
            }

            if !failures.isEmpty {
                setStatus("已热更新 \(reloadedCount) 个，失败 \(failures.count) 个（\(failures.first ?? "")）", isError: true)
            } else if !overflowSingleNodeTargets.isEmpty {
                setStatus(
                    "已热更新 \(reloadedCount) 个规则集\(slotNote)\(closedNote)；另有 \(overflowSingleNodeTargets.count) 个单节点超出上限，请点击顶部「扩容并更新」。",
                    isError: false
                )
            } else if !unmountedRuleTargets.isEmpty && mountedSlotCount == 0 {
                let preview = unmountedRuleTargets.prefix(2).joined(separator: "、")
                setStatus(
                    "已保存并热更新 \(reloadedCount) 个规则集\(closedNote)；升级一次配置脚本后即可免重启使用单节点（待生效：\(preview)）。",
                    isError: false
                )
            } else {
                setStatus("已保存并热更新\(slotNote)\(closedNote)", isError: false)
            }
        } catch {
            isControllerConnected = false
            setStatus(
                "本地规则文件已保存（\(writtenIds.count) 个规则集），但未连接到 FlClash 外部控制器（\(error.localizedDescription)）。",
                isError: true
            )
        }
    }

    public func autoBindToFlClash() async {
        isBinding = true
        defer { isBinding = false }

        let script: String
        do {
            _ = try writeLocalArtifacts()
            script = generatedBridgeScript
        } catch {
            setStatus("生成桥接脚本失败：\(error.localizedDescription)", isError: true)
            return
        }

        do {
            let result: AutoBindResult = try await withCheckedThrowingContinuation { continuation in
                Self.binderQueue.async {
                    do {
                        continuation.resume(returning: try FlClashAutoBinder.bindBridgeScript(
                            bridgeScriptContent: script,
                            relaunchAfterModify: false
                        ))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }

            // Sync auto-detected/auto-generated controller URL & secret into this app before polling.
            config.controllerURL = result.controllerURL
            config.controllerSecret = result.secret
            try? saveConfigToDisk()

            let launched = await FlClashAutoBinder.launchFlClashInForeground(
                appURL: result.flClashAppURL,
                excludingPIDs: result.previousPIDs
            )

            // Wait up to 15s for FlClash controller to come back after relaunch.
            let client = makeClient()
            var connected = false
            for _ in 0..<30 {
                if (try? await client.fetchVersion()) != nil {
                    connected = true
                    break
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }

            let controllerNote = result.controllerWasAutoConfigured ? "，并已开启控制器" : ""
            if connected {
                // Give Mihomo a brief moment to finish initializing listeners & rule-providers.
                try? await Task.sleep(nanoseconds: 600_000_000)
                await refreshControllerState(showStatus: false)
                await applyAndHotReload()
                setStatus(
                    "已升级并接入 FlClash（\(result.boundProfileCount) 个订阅\(controllerNote)），配置已自动生效",
                    isError: false
                )
            } else {
                await refreshControllerState(showStatus: false)
                if launched {
                    setStatus(
                        "已升级配置并重新拉起 FlClash\(controllerNote)。若 FlClash 未开启自动启动代理，请在窗口点击启动，返回本应用后会自动刷新。",
                        isError: false
                    )
                } else {
                    setStatus(
                        "已升级配置\(controllerNote)，但自动拉起 FlClash 未成功，请手动打开 FlClash 并启动代理，返回后会自动刷新。",
                        isError: true
                    )
                }
            }
            controllerRefreshGeneration &+= 1
        } catch {
            setStatus("自动接入失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func unbindFromFlClash() async {
        isBinding = true
        defer { isBinding = false }

        do {
            let result: UnbindResult = try await withCheckedThrowingContinuation { continuation in
                Self.binderQueue.async {
                    do {
                        continuation.resume(returning: try FlClashAutoBinder.unbindFromFlClash(relaunchAfterModify: false))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }

            _ = await FlClashAutoBinder.launchFlClashInForeground(
                appURL: result.flClashAppURL,
                excludingPIDs: result.previousPIDs
            )

            let client = makeClient()
            for _ in 0..<24 {
                if (try? await client.fetchVersion()) != nil {
                    break
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }

            await refreshControllerState(showStatus: false)
            controllerRefreshGeneration &+= 1
            setStatus("已解除 FlClash 绑定（还原 \(result.unboundProfileCount) 个订阅并备份数据库），已重新打开 FlClash", isError: false)
        } catch {
            setStatus("解除绑定失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func refreshConnections() async {
        let client = makeClient()
        do {
            let list = try await client.fetchConnections()
            connections = list
            isControllerConnected = true
        } catch {
            isControllerConnected = false
        }
    }

    public func setCloseAffectedConnectionsOnApply(_ enabled: Bool) {
        config.closeAffectedConnectionsOnApply = enabled
        try? saveConfigToDisk()
    }

    public func setFindProcessMode(_ mode: String) async {
        let normalized = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized == "always" || normalized == "strict" || normalized == "off" else {
            setStatus("不支持的进程查找模式：\(mode)", isError: true)
            return
        }
        let client = makeClient()
        do {
            try await client.setFindProcessMode(normalized)
        } catch {
            setStatus("切换进程查找模式失败：\(error.localizedDescription)", isError: true)
        }
    }

    /// Only closes connections belonging to app rules or general rule buckets that actually changed
    /// since the previous successful apply, avoiding disruption to unrelated apps/SSH sessions.
    private func closeAffectedConnections(using client: ClashControllerClient) async -> Int {
        let oldAppsById = Dictionary(uniqueKeysWithValues: lastAppliedAppRules.map { ($0.id, $0) })
        let newAppsById = Dictionary(uniqueKeysWithValues: config.appRules.map { ($0.id, $0) })
        var affectedAppRules: [AppRule] = []
        for (id, newRule) in newAppsById {
            if let oldRule = oldAppsById[id] {
                if oldRule != newRule {
                    affectedAppRules.append(oldRule)
                    affectedAppRules.append(newRule)
                }
            } else {
                affectedAppRules.append(newRule)
            }
        }
        for (id, oldRule) in oldAppsById where newAppsById[id] == nil {
            affectedAppRules.append(oldRule)
        }

        let oldGeneralById = Dictionary(uniqueKeysWithValues: lastAppliedGeneralRules.map { ($0.id, $0) })
        let newGeneralById = Dictionary(uniqueKeysWithValues: config.generalRules.map { ($0.id, $0) })
        var affectedProviderIds: Set<String> = []
        func recordAffectedProviderIds(for target: String) {
            affectedProviderIds.insert(ProviderNaming.providerId(for: target))
            if let slotIdx = config.nodeSlotAssignments[target.trimmingCharacters(in: .whitespacesAndNewlines)] {
                affectedProviderIds.insert(ProviderNaming.slotProviderId(index: slotIdx))
            }
        }
        for (id, newRule) in newGeneralById {
            if let oldRule = oldGeneralById[id] {
                if oldRule != newRule {
                    recordAffectedProviderIds(for: oldRule.target)
                    recordAffectedProviderIds(for: newRule.target)
                }
            } else {
                recordAffectedProviderIds(for: newRule.target)
            }
        }
        for (id, oldRule) in oldGeneralById where newGeneralById[id] == nil {
            recordAffectedProviderIds(for: oldRule.target)
        }

        guard !affectedAppRules.isEmpty || !affectedProviderIds.isEmpty else {
            return 0
        }
        guard let list = try? await client.fetchConnections() else { return 0 }
        var closed = 0
        for conn in list {
            let matchesChangedApp = affectedAppRules.contains { ProviderNaming.matchesConnection(conn, rule: $0) }
            let matchesChangedBucket = affectedProviderIds.contains(conn.rulePayload)
            if matchesChangedApp || matchesChangedBucket {
                if (try? await client.closeConnection(id: conn.id)) != nil {
                    closed += 1
                }
            }
        }
        return closed
    }

    public func closeConnection(id: String) async {
        let client = makeClient()
        do {
            try await client.closeConnection(id: id)
            connections.removeAll { $0.id == id }
        } catch {
            setStatus("断开连接失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func closeAllConnections() async {
        let client = makeClient()
        do {
            try await client.closeAllConnections()
            connections.removeAll()
            setStatus("已断开全部活跃连接", isError: false)
        } catch {
            setStatus("断开全部连接失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func setStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }
}
