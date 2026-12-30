import Foundation
import Combine
import Darwin

private actor BatchIndexQueue {
    private let items: [String]
    private var cursor = 0

    init(items: [String]) {
        self.items = items
    }

    func next() -> String? {
        guard cursor < items.count else { return nil }
        let value = items[cursor]
        cursor += 1
        return value
    }
}

@MainActor
public final class NodeProbeStore: ObservableObject {
    @Published public var runtimeInfo: ClashRuntimeInfo?
    @Published public var driftConfig: DriftProbeConfig
    @Published public var driftReport: DriftDiagnosisSummary?
    @Published public var aiResults: [AIVendorProbeResult] = []
    @Published public var aiCheckedAt: Date?
    @Published public var aiEnvelopeError: String?
    @Published public var aiRawOutput: String = ""
    @Published public var engineStatus: ExternalEngineStatus

    // Bucket-level (proxy-group) silent batch detection state
    @Published public var selectedScope: ProbeTargetScope = .currentExit
    @Published public var proxyGroupDetails: [ProxyGroupDetail] = []
    @Published public var availableProbeSlotIndices: [Int] = []
    @Published public var silentProbeListenersReady = false
    @Published public var bucketEntries: [String: NodeBucketEntryState] = [:]
    @Published public var isRunningBucketBatch = false
    @Published public var bucketCompletedCount = 0
    @Published public var bucketTotalCount = 0

    @Published public var isRefreshingRuntime = false
    @Published public var isRunningDrift = false
    @Published public var isRunningAI = false
    @Published public var isDownloadingEngine = false
    @Published public var statusMessage: String = ""
    @Published public var statusIsError = false

    public let dataDirectory: URL
    private let adapter: any ProbeEngineAdapter
    private var driftTask: Task<Void, Never>?
    private var aiTask: Task<Void, Never>?
    private var bucketTask: Task<Void, Never>?
    private var cachedRecords: [String: CachedNodeProbeRecord] = [:]
    private var lastSyncedActiveNode: String?

    public var isBusy: Bool {
        isRunningDrift || isRunningAI || isRunningBucketBatch || isDownloadingEngine
    }

    public var driftConfigFileURL: URL {
        DriftProbeRunner.configFileURL(in: dataDirectory)
    }

    public var probeCacheFileURL: URL {
        dataDirectory.appendingPathComponent("probe-cache.json")
    }

    public var cachedNodeCount: Int {
        cachedRecords.count
    }

    public init(
        dataDirectory: URL? = nil,
        adapter: any ProbeEngineAdapter = UnlockTestsAdapter()
    ) {
        let baseDir: URL
        if let dataDirectory {
            baseDir = dataDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("FlClashRuleManager", isDirectory: true)
        }
        self.dataDirectory = baseDir
        self.adapter = adapter
        self.driftConfig = DriftProbeRunner.loadOrCreateConfig(in: baseDir)
        self.engineStatus = ExternalEngineStatus(
            isInstalled: false,
            resolvedPath: nil,
            source: .notInstalled,
            versionText: nil,
            hasBackup: false,
            architecture: ExternalEngineManager.currentArchitecture,
            defaultDownloadURL: ExternalEngineManager.defaultDownloadURL
        )
        loadCacheFromDisk()
    }

    public func effectiveProxyURL(override: String) -> String {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let auto = runtimeInfo?.defaultHTTPProxyURL, !auto.isEmpty {
            return auto
        }
        return "http://127.0.0.1:7890"
    }

    // MARK: - Loopback Port Probe (verifies silent listeners are actually alive)

    public nonisolated static func isLoopbackPortListening(_ port: Int, timeoutMs: Int32 = 250) -> Bool {
        guard port > 0 && port <= 65535 else { return false }
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        defer { Darwin.close(sock) }

        let flags = Darwin.fcntl(sock, F_GETFL, 0)
        _ = Darwin.fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if res == 0 {
            return true
        }
        guard errno == EINPROGRESS else {
            return false
        }

        var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
        let pr = Darwin.poll(&pfd, 1, timeoutMs)
        guard pr > 0 else { return false }

        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        Darwin.getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &len)
        return soError == 0
    }

    // MARK: - Runtime & Engine Inspection

    public func refreshContext(ruleStore: RuleStore) async {
        await refreshRuntimeInfo(
            controllerURL: ruleStore.config.controllerURL,
            controllerSecret: ruleStore.config.controllerSecret
        )
        await refreshEngineStatus(customPath: ruleStore.config.unlockTestsCustomPath)
    }

    public func refreshRuntimeInfo(controllerURL: String, controllerSecret: String) async {
        isRefreshingRuntime = true
        defer { isRefreshingRuntime = false }
        let client = ClashControllerClient(baseURL: controllerURL, secret: controllerSecret)
        if let info = try? await client.fetchRuntimeInfo() {
            runtimeInfo = info
        } else {
            runtimeInfo = nil
        }
        if !isRunningDrift && !isRunningAI {
            syncActiveNodeFromCache()
        }
        if let details = try? await client.fetchProxyGroupDetails() {
            proxyGroupDetails = details.groups
            availableProbeSlotIndices = details.probeSlotIndices
            let indices = details.probeSlotIndices
            var listening = await Task.detached(priority: .userInitiated) {
                indices.filter { Self.isLoopbackPortListening(ProviderNaming.probePort(index: $0)) }
            }.value
            // If probe groups are present right after a restart, wait briefly and retry once.
            if listening.isEmpty && !indices.isEmpty {
                try? await Task.sleep(nanoseconds: 500_000_000)
                listening = await Task.detached(priority: .userInitiated) {
                    indices.filter { Self.isLoopbackPortListening(ProviderNaming.probePort(index: $0)) }
                }.value
            }
            silentProbeListenersReady = !listening.isEmpty
            // If previously selected proxy group disappeared, fall back cleanly to currentExit.
            if case .proxyGroup(let groupName) = selectedScope,
               !details.groups.contains(where: { $0.name == groupName }) {
                selectedScope = .currentExit
            }
        } else {
            proxyGroupDetails = []
            availableProbeSlotIndices = []
            silentProbeListenersReady = false
        }
    }

    public func refreshEngineStatus(customPath: String) async {
        engineStatus = await ExternalEngineManager.inspectStatus(in: dataDirectory, customPath: customPath)
    }

    // MARK: - Bucket Scope Helpers

    public func nodesForScope(
        _ scope: ProbeTargetScope,
        ruleStore: RuleStore,
        includeInfoNodes: Bool = false
    ) -> [(name: String, isActive: Bool)] {
        switch scope {
        case .currentExit:
            if let node = runtimeInfo?.activeNodeName, !node.isEmpty {
                return [(node, true)]
            }
            return []
        case .usedSingleNodes:
            return ruleStore.activeSingleNodeTargets().map { ($0, true) }
        case .proxyGroup(let groupName):
            guard let group = proxyGroupDetails.first(where: { $0.name == groupName }) else {
                return []
            }
            let groupNameSet = Set(proxyGroupDetails.map(\.name))
            let builtIns: Set<String> = ["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"]
            var seen: Set<String> = []
            var list: [(name: String, isActive: Bool)] = []
            for item in group.all {
                if builtIns.contains(item.uppercased()) { continue }
                if ProviderNaming.isInternalGroup(item) { continue }
                if groupNameSet.contains(item) { continue }
                if !includeInfoNodes && NodeBucketEntryState.isLikelyInfoPlaceholderNode(item) { continue }
                guard seen.insert(item).inserted else { continue }
                list.append((item, item == group.now))
            }
            return list
        }
    }

    // MARK: - External Drift Config Management

    public func reloadDriftConfig() {
        driftConfig = DriftProbeRunner.loadOrCreateConfig(in: dataDirectory)
        setStatus("已重新加载检测规则（\(driftConfig.probes.filter(\.enabled).count) 项）", isError: false)
    }

    public func resetDriftConfig() {
        do {
            driftConfig = try DriftProbeRunner.resetConfig(in: dataDirectory)
            setStatus("已恢复默认检测规则", isError: false)
        } catch {
            setStatus("恢复默认规则失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Local Probe Cache

    public func loadCacheFromDisk() {
        guard let data = try? Data(contentsOf: probeCacheFileURL) else {
            cachedRecords = [:]
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(ProbeCacheFile.self, from: data) else {
            cachedRecords = [:]
            return
        }
        cachedRecords = file.nodes
        var hydrated: [String: NodeBucketEntryState] = [:]
        for (nodeName, record) in file.nodes {
            hydrated[nodeName] = NodeBucketEntryState(
                nodeName: nodeName,
                isCurrentActive: nodeName == runtimeInfo?.activeNodeName,
                isProbingDrift: false,
                isProbingAI: false,
                driftReport: record.driftReport,
                aiResults: record.aiResults,
                aiEnvelopeError: record.aiEnvelopeError,
                aiCheckedAt: record.aiCheckedAt,
                errorMessage: nil
            )
        }
        bucketEntries = hydrated
    }

    public func saveCacheToDisk() {
        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let payload = ProbeCacheFile(schemaVersion: 1, nodes: cachedRecords)
            let data = try encoder.encode(payload)
            try data.write(to: probeCacheFileURL, options: .atomic)
        } catch {
            // Best-effort local cache write; do not interrupt user-facing probe flow.
        }
    }

    public func syncActiveNodeFromCache() {
        let activeName = runtimeInfo?.activeNodeName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        for key in bucketEntries.keys {
            bucketEntries[key]?.isCurrentActive = (!activeName.isEmpty && key == activeName)
        }
        guard !isRunningDrift && !isRunningAI else { return }
        guard !activeName.isEmpty else { return }

        let switchedNode = (lastSyncedActiveNode != activeName)
        lastSyncedActiveNode = activeName

        if let record = cachedRecords[activeName] {
            driftReport = record.driftReport
            aiResults = record.aiResults
            aiCheckedAt = record.aiCheckedAt
            aiEnvelopeError = record.aiEnvelopeError
            if switchedNode {
                aiRawOutput = ""
            }
        } else {
            driftReport = nil
            aiResults = []
            aiCheckedAt = nil
            aiEnvelopeError = nil
            aiRawOutput = ""
        }
    }

    public func upsertDriftCache(for nodeName: String, report: DriftDiagnosisSummary) {
        let trimmed = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var record = cachedRecords[trimmed] ?? CachedNodeProbeRecord(nodeName: trimmed)
        record.driftReport = report
        record.updatedAt = report.checkedAt
        cachedRecords[trimmed] = record

        var entry = bucketEntries[trimmed] ?? NodeBucketEntryState(nodeName: trimmed)
        entry.isCurrentActive = (trimmed == runtimeInfo?.activeNodeName)
        entry.driftReport = report
        entry.errorMessage = nil
        bucketEntries[trimmed] = entry

        if trimmed == runtimeInfo?.activeNodeName {
            driftReport = report
            lastSyncedActiveNode = trimmed
        }
        saveCacheToDisk()
    }

    public func upsertAICache(
        for nodeName: String,
        results: [AIVendorProbeResult],
        envelopeError: String?,
        checkedAt: Date = Date()
    ) {
        let trimmed = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var record = cachedRecords[trimmed] ?? CachedNodeProbeRecord(nodeName: trimmed)
        record.aiResults = results
        record.aiEnvelopeError = envelopeError
        record.aiCheckedAt = checkedAt
        record.updatedAt = checkedAt
        cachedRecords[trimmed] = record

        var entry = bucketEntries[trimmed] ?? NodeBucketEntryState(nodeName: trimmed)
        entry.isCurrentActive = (trimmed == runtimeInfo?.activeNodeName)
        entry.aiResults = results
        entry.aiEnvelopeError = envelopeError
        entry.aiCheckedAt = checkedAt
        bucketEntries[trimmed] = entry

        if trimmed == runtimeInfo?.activeNodeName {
            aiResults = results
            aiEnvelopeError = envelopeError
            aiCheckedAt = checkedAt
            lastSyncedActiveNode = trimmed
        }
        saveCacheToDisk()
    }

    public func clearProbeCache() {
        cachedRecords = [:]
        bucketEntries = [:]
        driftReport = nil
        aiResults = []
        aiCheckedAt = nil
        aiEnvelopeError = nil
        aiRawOutput = ""
        lastSyncedActiveNode = nil
        if FileManager.default.fileExists(atPath: probeCacheFileURL.path) {
            try? FileManager.default.removeItem(at: probeCacheFileURL)
        }
        setStatus("已清除本地检测缓存", isError: false)
    }

    // MARK: - Active Checks (Single Exit: Quick & Detailed)

    public func runDetailedCheck(ruleStore: RuleStore) {
        runDriftCheck(ruleStore: ruleStore)
        runAIProbes(ruleStore: ruleStore)
    }

    public func downloadEngineAndRunDetailedCheck(ruleStore: RuleStore) {
        Task { [weak self] in
            guard let self else { return }
            await self.downloadOrUpdateEngine(ruleStore: ruleStore)
            if self.engineStatus.isInstalled {
                if case .currentExit = self.selectedScope {
                    self.runDetailedCheck(ruleStore: ruleStore)
                }
            }
        }
    }

    public func runDriftCheck(ruleStore: RuleStore) {
        driftTask?.cancel()
        driftTask = Task { [weak self] in
            guard let self else { return }
            self.isRunningDrift = true
            defer { self.isRunningDrift = false }

            await self.refreshRuntimeInfo(
                controllerURL: ruleStore.config.controllerURL,
                controllerSecret: ruleStore.config.controllerSecret
            )
            if Task.isCancelled { return }

            let proxyURL = self.effectiveProxyURL(override: ruleStore.config.probeProxyOverride)
            let nodeName = self.runtimeInfo?.activeNodeName ?? "当前出口（未读取到节点名）"
            let mode = self.runtimeInfo?.mode ?? "unknown"

            self.driftConfig = DriftProbeRunner.loadOrCreateConfig(in: self.dataDirectory)
            do {
                let report = try await DriftProbeRunner.run(
                    config: self.driftConfig,
                    proxyURL: proxyURL,
                    activeNodeName: nodeName,
                    activeMode: mode
                )
                if Task.isCancelled { return }
                self.driftReport = report
                if let realNodeName = self.runtimeInfo?.activeNodeName.trimmingCharacters(in: .whitespacesAndNewlines),
                   !realNodeName.isEmpty {
                    self.upsertDriftCache(for: realNodeName, report: report)
                }
                self.setStatus(report.headline, isError: !report.isHealthy)
            } catch {
                if !Task.isCancelled {
                    self.setStatus("漂移检测失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func runAIProbes(ruleStore: RuleStore) {
        aiTask?.cancel()
        aiTask = Task { [weak self] in
            guard let self else { return }
            self.isRunningAI = true
            defer { self.isRunningAI = false }

            await self.refreshRuntimeInfo(
                controllerURL: ruleStore.config.controllerURL,
                controllerSecret: ruleStore.config.controllerSecret
            )
            await self.refreshEngineStatus(customPath: ruleStore.config.unlockTestsCustomPath)
            if Task.isCancelled { return }

            guard let enginePath = self.engineStatus.resolvedPath else {
                self.setStatus("尚未下载详细检测组件，请点击「下载并检测」。", isError: true)
                return
            }

            let proxyURL = self.effectiveProxyURL(override: ruleStore.config.probeProxyOverride)
            self.setStatus("正在执行详细检测（约 10~30 秒）...", isError: false)
            do {
                let output = try await self.adapter.runAIProbes(
                    enginePath: enginePath,
                    proxyURL: proxyURL,
                    timeoutSeconds: 45
                )
                if Task.isCancelled { return }
                let checkedAt = Date()
                self.aiResults = output.results
                self.aiRawOutput = output.rawOutput
                self.aiEnvelopeError = output.envelopeError
                self.aiCheckedAt = checkedAt
                if let realNodeName = self.runtimeInfo?.activeNodeName.trimmingCharacters(in: .whitespacesAndNewlines),
                   !realNodeName.isEmpty {
                    self.upsertAICache(
                        for: realNodeName,
                        results: output.results,
                        envelopeError: output.envelopeError,
                        checkedAt: checkedAt
                    )
                }

                let healthyCount = output.results.filter(\.status.isHealthy).count
                let totalCount = output.results.count
                let partialNote = (output.envelopeError?.isEmpty == false) ? "（部分服务响应超时）" : ""
                self.setStatus("详细检测完成：\(healthyCount)/\(totalCount) 项可用\(partialNote)", isError: healthyCount < totalCount)
            } catch {
                if !Task.isCancelled {
                    self.setStatus("详细检测失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    // MARK: - Silent Bucket Batch & Single-Node Detection

    public func runBucketBatch(
        nodes: [String],
        detailed: Bool,
        ruleStore: RuleStore
    ) {
        guard !nodes.isEmpty else {
            setStatus("当前筛选条件下没有可检测的节点", isError: false)
            return
        }
        bucketTask?.cancel()
        bucketTask = Task { [weak self] in
            guard let self else { return }
            self.isRunningBucketBatch = true
            self.bucketCompletedCount = 0
            self.bucketTotalCount = nodes.count
            defer {
                self.isRunningBucketBatch = false
                for node in nodes {
                    if var entry = self.bucketEntries[node] {
                        entry.isProbingDrift = false
                        entry.isProbingAI = false
                        self.bucketEntries[node] = entry
                    }
                }
            }

            await self.refreshRuntimeInfo(
                controllerURL: ruleStore.config.controllerURL,
                controllerSecret: ruleStore.config.controllerSecret
            )
            if detailed {
                await self.refreshEngineStatus(customPath: ruleStore.config.unlockTestsCustomPath)
            }
            if Task.isCancelled { return }

            let listeningSlots = await Task.detached(priority: .userInitiated) { [indices = self.availableProbeSlotIndices] in
                indices.filter { Self.isLoopbackPortListening(ProviderNaming.probePort(index: $0)) }
            }.value
            guard !listeningSlots.isEmpty else {
                self.silentProbeListenersReady = false
                self.setStatus("尚未启用无感检测通道，请先点击「立即升级」。", isError: true)
                return
            }
            if detailed && self.engineStatus.resolvedPath == nil {
                self.setStatus("尚未下载详细检测组件，请先点击「下载并检测」。", isError: true)
                return
            }

            let concurrency = min(detailed ? 2 : 4, listeningSlots.count)
            let activeSlots = Array(listeningSlots.prefix(concurrency))
            let controllerURL = ruleStore.config.controllerURL
            let controllerSecret = ruleStore.config.controllerSecret
            let client = ClashControllerClient(baseURL: controllerURL, secret: controllerSecret)
            let driftCfg = DriftProbeRunner.loadOrCreateConfig(in: self.dataDirectory)
            self.driftConfig = driftCfg
            let enginePath = detailed ? self.engineStatus.resolvedPath : nil
            let probeAdapter = self.adapter

            let queue = BatchIndexQueue(items: nodes)
            self.setStatus("正在后台无感检测 \(nodes.count) 个节点（不影响当前上网）...", isError: false)

            await withTaskGroup(of: Void.self) { group in
                for slotIdx in activeSlots {
                    group.addTask { [weak self] in
                        let slotGroupName = ProviderNaming.probeGroupName(index: slotIdx)
                        let slotProxyURL = ProviderNaming.probeProxyURL(index: slotIdx)
                        while !Task.isCancelled {
                            guard let nodeName = await queue.next() else { break }
                            guard let self else { break }

                            await MainActor.run {
                                var entry = self.bucketEntries[nodeName] ?? NodeBucketEntryState(nodeName: nodeName)
                                entry.isProbingDrift = true
                                entry.isProbingAI = (enginePath != nil)
                                entry.errorMessage = nil
                                self.bucketEntries[nodeName] = entry
                            }

                            do {
                                try await client.selectProxy(group: slotGroupName, node: nodeName)
                            } catch {
                                await MainActor.run {
                                    var entry = self.bucketEntries[nodeName] ?? NodeBucketEntryState(nodeName: nodeName)
                                    entry.isProbingDrift = false
                                    entry.isProbingAI = false
                                    entry.errorMessage = error.localizedDescription
                                    self.bucketEntries[nodeName] = entry
                                    self.bucketCompletedCount += 1
                                }
                                continue
                            }

                            if Task.isCancelled { break }

                            do {
                                let report = try await DriftProbeRunner.run(
                                    config: driftCfg,
                                    proxyURL: slotProxyURL,
                                    activeNodeName: nodeName,
                                    activeMode: "probe"
                                )
                                await MainActor.run {
                                    var entry = self.bucketEntries[nodeName] ?? NodeBucketEntryState(nodeName: nodeName)
                                    entry.isProbingDrift = false
                                    entry.driftReport = report
                                    self.bucketEntries[nodeName] = entry
                                    self.upsertDriftCache(for: nodeName, report: report)
                                }
                            } catch {
                                await MainActor.run {
                                    var entry = self.bucketEntries[nodeName] ?? NodeBucketEntryState(nodeName: nodeName)
                                    entry.isProbingDrift = false
                                    entry.errorMessage = error.localizedDescription
                                    self.bucketEntries[nodeName] = entry
                                }
                            }

                            if Task.isCancelled { break }

                            if let enginePath {
                                do {
                                    let aiOut = try await probeAdapter.runAIProbes(
                                        enginePath: enginePath,
                                        proxyURL: slotProxyURL,
                                        timeoutSeconds: 45
                                    )
                                    if !Task.isCancelled {
                                        let checkedAt = Date()
                                        await MainActor.run {
                                            var entry = self.bucketEntries[nodeName] ?? NodeBucketEntryState(nodeName: nodeName)
                                            entry.isProbingAI = false
                                            entry.aiResults = aiOut.results
                                            entry.aiEnvelopeError = aiOut.envelopeError
                                            entry.aiCheckedAt = checkedAt
                                            self.bucketEntries[nodeName] = entry
                                            self.upsertAICache(
                                                for: nodeName,
                                                results: aiOut.results,
                                                envelopeError: aiOut.envelopeError,
                                                checkedAt: checkedAt
                                            )
                                        }
                                    }
                                } catch {
                                    await MainActor.run {
                                        var entry = self.bucketEntries[nodeName] ?? NodeBucketEntryState(nodeName: nodeName)
                                        entry.isProbingAI = false
                                        entry.aiEnvelopeError = error.localizedDescription
                                        self.bucketEntries[nodeName] = entry
                                    }
                                }
                            }

                            await MainActor.run {
                                self.bucketCompletedCount += 1
                            }
                        }

                        // Best-effort reset probe slot to DIRECT when worker finishes.
                        try? await client.selectProxy(group: slotGroupName, node: "DIRECT")
                    }
                }
            }

            if !Task.isCancelled {
                let tested = nodes.compactMap { self.bucketEntries[$0] }
                let healthy = tested.filter { $0.overallHealth == .healthy }.count
                let issues = tested.filter { $0.overallHealth == .issue || $0.overallHealth == .drifted }.count
                self.setStatus("批量检测完成：\(healthy) 个正常，\(issues) 个存在分流或地区漂移", isError: issues > 0)
            }
        }
    }

    public func probeSingleBucketNode(
        _ nodeName: String,
        detailed: Bool,
        ruleStore: RuleStore
    ) {
        runBucketBatch(nodes: [nodeName], detailed: detailed, ruleStore: ruleStore)
    }

    public func cancelRunningProbes() {
        driftTask?.cancel()
        aiTask?.cancel()
        bucketTask?.cancel()
        driftTask = nil
        aiTask = nil
        bucketTask = nil
        isRunningDrift = false
        isRunningAI = false
        isRunningBucketBatch = false
        for key in bucketEntries.keys {
            bucketEntries[key]?.isProbingDrift = false
            bucketEntries[key]?.isProbingAI = false
        }
        setStatus("已取消检测任务", isError: false)
    }

    // MARK: - External Engine Management

    public func downloadOrUpdateEngine(ruleStore: RuleStore) async {
        guard !isDownloadingEngine else { return }
        isDownloadingEngine = true
        defer { isDownloadingEngine = false }

        let proxyURL = effectiveProxyURL(override: ruleStore.config.probeProxyOverride)
        setStatus("正在下载详细检测组件（约 13 MB）...", isError: false)
        do {
            let status = try await ExternalEngineManager.downloadAndInstall(
                in: dataDirectory,
                proxyURL: proxyURL,
                customURL: ruleStore.config.unlockTestsCustomDownloadURL
            )
            engineStatus = status
            setStatus("检测组件已就绪 \(status.versionText ?? "")", isError: false)
        } catch {
            setStatus("下载检测组件失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func rollbackEngine(ruleStore: RuleStore) async {
        do {
            let status = try await ExternalEngineManager.rollbackToBackup(in: dataDirectory)
            engineStatus = status
            setStatus("已回滚到上一版本 \(status.versionText ?? "")", isError: false)
        } catch {
            setStatus("回滚失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func setCustomEnginePath(_ path: String, ruleStore: RuleStore) async {
        ruleStore.config.unlockTestsCustomPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        try? ruleStore.saveConfigToDisk()
        await refreshEngineStatus(customPath: ruleStore.config.unlockTestsCustomPath)
        if engineStatus.isInstalled {
            setStatus("已切换为自定义检测组件", isError: false)
        } else {
            setStatus("指定路径无法运行，已恢复自动查找", isError: true)
        }
    }

    public func setProxyOverride(_ proxyURL: String, ruleStore: RuleStore) {
        ruleStore.config.probeProxyOverride = proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        try? ruleStore.saveConfigToDisk()
    }

    public func setStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }
}
