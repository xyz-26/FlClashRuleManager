import SwiftUI
import AppKit
import FlClashRuleManagerCore

private enum ProbeDisplayMode: String, CaseIterable, Identifiable {
    case quick = "快速"
    case detailed = "详细"

    var id: String { rawValue }
}

private enum AIVendorFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case issuesOnly = "仅异常"
    case healthyOnly = "仅可用"

    var id: String { rawValue }
}

private enum BucketStatusFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case healthy = "正常"
    case issues = "异常"

    var id: String { rawValue }
}

struct NodeProbeView: View {
    @ObservedObject var ruleStore: RuleStore
    @ObservedObject var probeStore: NodeProbeStore

    @State private var mode: ProbeDisplayMode = .quick
    @State private var proxyDraft = ""
    @State private var showAdvancedPopover = false
    @State private var showUpgradeConfirm = false
    @State private var aiFilter: AIVendorFilter = .all
    @State private var bucketFilter: BucketStatusFilter = .all
    @State private var bucketSearch = ""
    @State private var expandedNodes: Set<String> = []
    @State private var showRawJSON = false
    @State private var copiedDownloadURL = false

    private var isBucketScope: Bool {
        switch probeStore.selectedScope {
        case .currentExit: return false
        case .proxyGroup, .usedSingleNodes: return true
        }
    }

    private var filteredAIResults: [AIVendorProbeResult] {
        switch aiFilter {
        case .all: return probeStore.aiResults
        case .issuesOnly: return probeStore.aiResults.filter { !$0.status.isHealthy }
        case .healthyOnly: return probeStore.aiResults.filter { $0.status.isHealthy }
        }
    }

    private var scopeNodes: [(name: String, isActive: Bool)] {
        probeStore.nodesForScope(probeStore.selectedScope, ruleStore: ruleStore)
    }

    private var filteredBucketNodes: [(name: String, isActive: Bool)] {
        let q = bucketSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return scopeNodes.filter { item in
            if !q.isEmpty && !item.name.localizedCaseInsensitiveContains(q) {
                return false
            }
            guard bucketFilter != .all else { return true }
            let health = probeStore.bucketEntries[item.name]?.overallHealth ?? .idle
            switch bucketFilter {
            case .all: return true
            case .healthy: return health == .healthy
            case .issues: return health == .issue || health == .drifted || health == .failed
            }
        }
    }

    private var isActiveRunning: Bool {
        if isBucketScope {
            return probeStore.isRunningBucketBatch
        }
        switch mode {
        case .quick: return probeStore.isRunningDrift
        case .detailed: return probeStore.isRunningDrift || probeStore.isRunningAI
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar

                if !probeStore.statusMessage.isEmpty {
                    statusBanner
                }

                if isBucketScope {
                    bucketModeContent
                } else {
                    if let report = probeStore.driftReport {
                        diagnosisSummaryCard(report)
                    }
                    quickModeSection
                    if mode == .detailed {
                        detailedModeSection
                    }
                }

                footerAttribution
            }
            .padding(16)
        }
        .navigationTitle("节点检测")
        .task {
            proxyDraft = ruleStore.config.probeProxyOverride
            await probeStore.refreshContext(ruleStore: ruleStore)
        }
        .onChange(of: ruleStore.controllerRefreshGeneration) { _ in
            Task { await probeStore.refreshContext(ruleStore: ruleStore) }
        }
        .sheet(isPresented: $showRawJSON) {
            rawJSONSheet
        }
        .alert("确认升级配置脚本？", isPresented: $showUpgradeConfirm) {
            Button("继续升级") {
                Task {
                    await ruleStore.autoBindToFlClash()
                    await probeStore.refreshContext(ruleStore: ruleStore)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将自动备份 FlClash 配置并升级桥接脚本，完成后需要重新打开 FlClash。升级后即可无感批量检测组内节点，且切换单节点无需再重启。")
        }
    }

    // MARK: - Unified Top Bar

    private var headerBar: some View {
        GroupBox {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .foregroundColor(.accentColor)

                        scopePickerMenu

                        if !isBucketScope, let currentMode = probeStore.runtimeInfo?.mode {
                            SmallBadge(
                                text: displayModeLabel(currentMode),
                                color: currentMode.lowercased() == "global" ? .purple : .blue
                            )
                        }
                    }

                    if !ruleStore.isControllerConnected {
                        Text("未连接 FlClash，当前使用默认本地代理")
                            .font(.caption)
                            .foregroundColor(.orange)
                    } else if !isBucketScope, let node = probeStore.runtimeInfo?.activeNodeName, !node.isEmpty {
                        Text(node)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if isBucketScope {
                        Text("共 \(scopeNodes.count) 个节点\(probeStore.silentProbeListenersReady ? " · 后台无感检测" : "")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                Picker("", selection: $mode) {
                    ForEach(ProbeDisplayMode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 132)
                .help("快速模式检查分流与地区漂移；详细模式额外检测 14+ 家 AI 服务")

                primaryActionButton

                Button {
                    proxyDraft = ruleStore.config.probeProxyOverride
                    showAdvancedPopover.toggle()
                } label: {
                    Image(systemName: "gearshape")
                }
                .controlSize(.regular)
                .help("高级设置")
                .popover(isPresented: $showAdvancedPopover, arrowEdge: .bottom) {
                    advancedSettingsPopover
                }
            }
            .padding(4)
        }
    }

    private var scopePickerMenu: some View {
        Menu {
            Button {
                probeStore.selectedScope = .currentExit
            } label: {
                if probeStore.selectedScope == .currentExit {
                    Label("当前出口", systemImage: "checkmark")
                } else {
                    Text("当前出口")
                }
            }

            if !probeStore.proxyGroupDetails.isEmpty {
                Divider()
                ForEach(probeStore.proxyGroupDetails) { group in
                    Button {
                        probeStore.selectedScope = .proxyGroup(group.name)
                    } label: {
                        let title = "策略组：\(group.name)"
                        if probeStore.selectedScope == .proxyGroup(group.name) {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }

            if !ruleStore.activeSingleNodeTargets().isEmpty {
                Divider()
                Button {
                    probeStore.selectedScope = .usedSingleNodes
                } label: {
                    if probeStore.selectedScope == .usedSingleNodes {
                        Label("已绑定单节点", systemImage: "checkmark")
                    } else {
                        Text("已绑定单节点")
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(scopeDisplayTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var scopeDisplayTitle: String {
        switch probeStore.selectedScope {
        case .currentExit: return "当前出口"
        case .proxyGroup(let name): return name
        case .usedSingleNodes: return "已绑定单节点"
        }
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        if isActiveRunning {
            Button(role: .cancel) {
                probeStore.cancelRunningProbes()
            } label: {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    Text(isBucketScope ? "取消 (\(probeStore.bucketCompletedCount)/\(probeStore.bucketTotalCount))" : "取消")
                }
            }
            .controlSize(.regular)
        } else if mode == .detailed && !probeStore.engineStatus.isInstalled {
            Button {
                probeStore.downloadEngineAndRunDetailedCheck(ruleStore: ruleStore)
            } label: {
                HStack(spacing: 5) {
                    if probeStore.isDownloadingEngine {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down.circle")
                    }
                    Text(probeStore.isDownloadingEngine ? "下载中..." : "下载并检测")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(probeStore.isDownloadingEngine)
        } else if isBucketScope {
            Button {
                let targets = filteredBucketNodes.map(\.name)
                probeStore.runBucketBatch(nodes: targets, detailed: mode == .detailed, ruleStore: ruleStore)
            } label: {
                Label("开始检测", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!probeStore.silentProbeListenersReady || filteredBucketNodes.isEmpty || probeStore.isDownloadingEngine)
        } else {
            Button {
                if mode == .quick {
                    probeStore.runDriftCheck(ruleStore: ruleStore)
                } else {
                    probeStore.runDetailedCheck(ruleStore: ruleStore)
                }
            } label: {
                Label("开始检测", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(probeStore.isDownloadingEngine)
        }
    }

    private func displayModeLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "global": return "全局"
        case "rule": return "规则"
        case "direct": return "直连"
        default: return raw.uppercased()
        }
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: probeStore.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(probeStore.statusIsError ? .orange : .green)
            Text(probeStore.statusMessage)
                .font(.callout)
                .lineLimit(2)
            Spacer()
            Button {
                probeStore.statusMessage = ""
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background((probeStore.statusIsError ? Color.orange : Color.green).opacity(0.11))
        .cornerRadius(8)
    }

    // MARK: - Bucket Mode (Color-Dot Legend + Click-to-Expand Rows)

    @ViewBuilder
    private var bucketModeContent: some View {
        if !probeStore.silentProbeListenersReady {
            GroupBox {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.play")
                        .font(.system(size: 32))
                        .foregroundColor(.teal)
                    Text("升级一次配置脚本，即可无感批量检测组内节点")
                        .font(.callout.weight(.semibold))
                    Text("升级后可在后台并发检测每个节点的分流与地区情况，完全不影响当前上网。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        showUpgradeConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            if ruleStore.isBinding {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "wand.and.stars")
                            }
                            Text(ruleStore.isBinding ? "正在升级..." : "立即升级")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(ruleStore.isBinding)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            }
        } else {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    bucketLegendAndFilterBar

                    Divider()

                    if filteredBucketNodes.isEmpty {
                        HStack {
                            Spacer()
                            Text("没有匹配的节点")
                                .font(.callout)
                                .foregroundColor(.secondary)
                                .padding(.vertical, 20)
                            Spacer()
                        }
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(filteredBucketNodes, id: \.name) { item in
                                let entry = probeStore.bucketEntries[item.name]
                                let isExpanded = expandedNodes.contains(item.name)
                                bucketNodeRow(name: item.name, isActive: item.isActive, entry: entry, isExpanded: isExpanded)
                                if isExpanded {
                                    bucketNodeDetailDrawer(name: item.name, entry: entry)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                                if item.name != filteredBucketNodes.last?.name {
                                    Divider().opacity(0.45)
                                }
                            }
                        }
                    }
                }
                .padding(4)
            }
        }
    }

    private var bucketLegendAndFilterBar: some View {
        let tested = scopeNodes.compactMap { probeStore.bucketEntries[$0.name] }.filter(\.hasResult)
        let healthy = tested.filter { $0.overallHealth == .healthy }.count

        return VStack(alignment: .leading, spacing: 8) {
            // Top color-dot & icon legend
            HStack(spacing: 14) {
                HStack(spacing: 10) {
                    legendDot(color: .green, label: "正常")
                    legendDot(color: .orange, label: "同区分流/漂移")
                    legendDot(color: .red, label: "受限/跨区分流")
                    legendDot(color: .gray, label: "未测/失败")
                }

                Divider().frame(height: 12)

                HStack(spacing: 10) {
                    legendIcon(symbol: "arrow.triangle.branch", label: "分流")
                    legendIcon(symbol: "globe", label: "Google")
                    legendIcon(symbol: "sparkles", label: "Gemini")
                    if mode == .detailed {
                        legendIcon(symbol: "cpu", label: "AI 可用")
                    }
                }

                Spacer()

                Text("已测 \(tested.count)/\(scopeNodes.count) · 正常 \(healthy)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("筛选节点（如：美国 / 日本）", text: $bucketSearch)
                        .textFieldStyle(.plain)
                        .font(.callout)
                    if !bucketSearch.isEmpty {
                        Button { bucketSearch = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(6)
                .frame(maxWidth: 260)

                Picker("", selection: $bucketFilter) {
                    ForEach(BucketStatusFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)

                Spacer()

                if !expandedNodes.isEmpty {
                    Button("全部收起") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            expandedNodes.removeAll()
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private func legendIcon(symbol: String, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private func bucketNodeRow(
        name: String,
        isActive: Bool,
        entry: NodeBucketEntryState?,
        isExpanded: Bool
    ) -> some View {
        let health = entry?.overallHealth ?? .idle
        return HStack(spacing: 10) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .frame(width: 12)

            if health == .probing {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 10, height: 10)
            } else {
                Circle()
                    .fill(healthColor(health))
                    .frame(width: 9, height: 9)
            }

            Text(name)
                .font(.callout.weight(isActive ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)

            if isActive {
                SmallBadge(text: "当前", color: .accentColor)
            }

            Spacer()

            // Compact icon + color-dot indicators
            HStack(spacing: 12) {
                indicatorDot(
                    symbol: "arrow.triangle.branch",
                    state: entry?.splitState ?? .unknown,
                    tooltip: splitTooltip(entry)
                )
                indicatorDot(
                    symbol: "globe",
                    state: entry?.googleState ?? .unknown,
                    tooltip: googleTooltip(entry)
                )
                indicatorDot(
                    symbol: "sparkles",
                    state: entry?.geminiState ?? .unknown,
                    tooltip: geminiTooltip(entry)
                )
                if let aiSummary = entry?.aiHealthySummary {
                    HStack(spacing: 3) {
                        Image(systemName: "cpu")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        Text(aiSummary)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.primary)
                    }
                    .frame(width: 52, alignment: .leading)
                    .help("AI 服务可用数")
                } else if mode == .detailed {
                    Spacer().frame(width: 52)
                }
            }

            if let region = entry?.regionSummary {
                SmallBadge(
                    text: region,
                    color: health == .healthy ? .green : (health == .drifted ? .orange : .red)
                )
                .frame(minWidth: 44, alignment: .center)
            } else {
                Text("—")
                    .font(.caption2)
                    .foregroundColor(.secondary.opacity(0.6))
                    .frame(minWidth: 44, alignment: .center)
            }

            Text(entry?.bestLatencyMs.map { "\($0) ms" } ?? "—")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 58, alignment: .trailing)

            Button {
                probeStore.probeSingleBucketNode(name, detailed: mode == .detailed, ruleStore: ruleStore)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(probeStore.isRunningBucketBatch || !probeStore.silentProbeListenersReady)
            .help("单独检测此节点")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.16)) {
                if expandedNodes.contains(name) {
                    expandedNodes.remove(name)
                } else {
                    expandedNodes.insert(name)
                }
            }
        }
    }

    private func indicatorDot(symbol: String, state: ProbeDotState, tooltip: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            Circle()
                .fill(dotStateColor(state))
                .frame(width: 7, height: 7)
        }
        .help(tooltip)
    }

    private func bucketNodeDetailDrawer(name: String, entry: NodeBucketEntryState?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let entry, let report = entry.driftReport {
                HStack(spacing: 8) {
                    Text("最后检测：\(ProbeTimeFormatter.fullLabel(report.checkedAt))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if ProbeTimeFormatter.isStale(report.checkedAt) {
                        SmallBadge(text: "缓存较旧", color: .orange)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    SmallBadge(text: "主出口 \(report.baselineIP ?? "-") (\(report.baselineCountry ?? "-"))", color: .blue)
                    if report.hasCrossRegionSplitRouting {
                        SmallBadge(text: "跨区分流 \(report.splitEgressIPs.joined(separator: ", "))", color: .red)
                    } else if report.hasSplitRouting {
                        SmallBadge(text: "同区分流 \(report.splitEgressIPs.joined(separator: ", "))", color: .orange)
                    } else {
                        SmallBadge(text: "出口一致", color: .green)
                    }
                    if report.isGoogleRestrictedToCN {
                        SmallBadge(text: "Google 识别为 CN", color: .red)
                    }
                    if report.hasRegionDrift {
                        SmallBadge(text: "地区不一致 \(report.distinctCountries.joined(separator: " / "))", color: .orange)
                    }
                    Spacer()
                    if probeStore.engineStatus.isInstalled {
                        Button("对此节点运行详细检测") {
                            probeStore.probeSingleBucketNode(name, detailed: true, ruleStore: ruleStore)
                        }
                        .controlSize(.small)
                        .disabled(probeStore.isRunningBucketBatch || !probeStore.silentProbeListenersReady)
                    }
                }

                VStack(spacing: 4) {
                    ForEach(report.items) { item in
                        driftItemRow(item)
                    }
                }

                if !entry.aiResults.isEmpty {
                    Divider().opacity(0.6)
                    HStack(spacing: 8) {
                        Text("AI 服务可用性与地区（\(entry.aiResults.filter(\.status.isHealthy).count)/\(entry.aiResults.count) 可用）")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if let aiAt = entry.aiCheckedAt {
                            Text("最后检测：\(ProbeTimeFormatter.fullLabel(aiAt))")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            if ProbeTimeFormatter.isStale(aiAt) {
                                SmallBadge(text: "缓存较旧", color: .orange)
                            }
                        }
                    }
                    VStack(spacing: 3) {
                        ForEach(entry.aiResults) { ai in
                            aiResultRow(ai)
                        }
                    }
                }
            } else if let err = entry?.errorMessage {
                HStack {
                    SmallBadge(text: err, color: .red)
                    Spacer()
                    Button("重试") {
                        probeStore.probeSingleBucketNode(name, detailed: mode == .detailed, ruleStore: ruleStore)
                    }
                    .controlSize(.small)
                    .disabled(probeStore.isRunningBucketBatch)
                }
            } else {
                HStack {
                    Text("尚未检测此节点")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("立即检测") {
                        probeStore.probeSingleBucketNode(name, detailed: mode == .detailed, ruleStore: ruleStore)
                    }
                    .controlSize(.small)
                    .disabled(probeStore.isRunningBucketBatch || !probeStore.silentProbeListenersReady)
                }
            }
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.75))
        .cornerRadius(8)
        .padding(.leading, 22)
        .padding(.bottom, 8)
    }

    private func healthColor(_ health: BucketNodeHealth) -> Color {
        switch health {
        case .healthy: return .green
        case .drifted: return .orange
        case .issue: return .red
        case .failed, .idle: return .gray.opacity(0.6)
        case .probing: return .accentColor
        }
    }

    private func dotStateColor(_ state: ProbeDotState) -> Color {
        switch state {
        case .ok: return .green
        case .warn: return .orange
        case .bad: return .red
        case .unknown: return .gray.opacity(0.45)
        }
    }

    private func splitTooltip(_ entry: NodeBucketEntryState?) -> String {
        guard let report = entry?.driftReport else { return "分流检测：未测" }
        if report.hasCrossRegionSplitRouting {
            return "分流检测：跨区域分流（\(report.splitEgressIPs.joined(separator: ", "))）"
        }
        if report.hasSplitRouting {
            return "分流检测：同区域分流（\(report.splitEgressIPs.joined(separator: ", "))）"
        }
        return "分流检测：出口一致（\(report.baselineIP ?? "-")）"
    }

    private func googleTooltip(_ entry: NodeBucketEntryState?) -> String {
        guard let item = entry?.driftReport?.items.first(where: { $0.kind == .googleTermsCountry }) else {
            return "Google 归属国：未测"
        }
        guard item.succeeded else { return "Google 归属国：检测失败" }
        return "Google 归属国：\(item.countryCode ?? item.rawCountryLabel ?? "-")"
    }

    private func geminiTooltip(_ entry: NodeBucketEntryState?) -> String {
        if let ai = entry?.aiResults.first(where: { $0.name.localizedCaseInsensitiveContains("gemini") }) {
            return "Gemini：\(ai.status.displayName) \(ai.region ?? "")"
        }
        guard let item = entry?.driftReport?.items.first(where: { $0.kind == .geminiRegion }) else {
            return "Gemini 识别地区：未测"
        }
        guard item.succeeded else { return "Gemini 识别地区：检测失败" }
        return "Gemini 识别地区：\(item.countryCode ?? "-")"
    }

    // MARK: - Single Exit Summary Card

    private func diagnosisSummaryCard(_ report: DriftDiagnosisSummary) -> some View {
        let tint: Color = report.isHealthy
            ? .green
            : ((report.isGoogleRestrictedToCN || report.hasCrossRegionSplitRouting) ? .red : .orange)
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: report.isHealthy ? "checkmark.seal.fill" : "exclamationmark.octagon.fill")
                        .font(.title3)
                        .foregroundColor(tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.headline)
                            .font(.callout.weight(.semibold))
                        HStack(spacing: 6) {
                            Text("最后检测：\(ProbeTimeFormatter.fullLabel(report.checkedAt)) · \(report.activeNodeName)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            if ProbeTimeFormatter.isStale(report.checkedAt) {
                                SmallBadge(text: "缓存较旧，建议重测", color: .orange)
                            }
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    SmallBadge(
                        text: "主出口 \(report.baselineIP ?? "-") (\(report.baselineCountry ?? "-"))",
                        color: .blue
                    )
                    if report.hasCrossRegionSplitRouting {
                        SmallBadge(
                            text: "跨区分流 \(report.splitEgressIPs.joined(separator: ", "))",
                            color: .red
                        )
                    } else if report.hasSplitRouting {
                        SmallBadge(
                            text: "同区分流 \(report.splitEgressIPs.joined(separator: ", "))",
                            color: .orange
                        )
                    } else {
                        SmallBadge(text: "出口一致", color: .green)
                    }
                    if report.isGoogleRestrictedToCN {
                        SmallBadge(text: "Google 识别为 CN", color: .red)
                    }
                    if report.hasRegionDrift {
                        SmallBadge(
                            text: "地区不一致 \(report.distinctCountries.joined(separator: " / "))",
                            color: .orange
                        )
                    } else if !report.distinctCountries.isEmpty {
                        SmallBadge(text: "地区一致 \(report.distinctCountries.joined(separator: "/"))", color: .green)
                    }
                }
            }
            .padding(4)
        }
    }

    // MARK: - Single Exit Quick Mode

    private var quickModeSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("出口与地区一致性")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let report = probeStore.driftReport {
                        Text("最后检测：\(ProbeTimeFormatter.fullLabel(report.checkedAt)) · \(report.items.count) 项")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        if ProbeTimeFormatter.isStale(report.checkedAt) {
                            SmallBadge(text: "缓存较旧", color: .orange)
                        }
                    }
                }

                Divider()

                if let report = probeStore.driftReport {
                    ForEach(report.items) { item in
                        driftItemRow(item)
                        if item.id != report.items.last?.id {
                            Divider().opacity(0.45)
                        }
                    }
                } else {
                    HStack {
                        Spacer()
                        Text("点击右上角「开始检测」，约 2 秒检查当前节点的出口一致性、Google 归属地区与跨区域分流情况。")
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 20)
                        Spacer()
                    }
                }
            }
            .padding(4)
        }
    }

    private func driftItemRow(_ item: DriftProbeItemResult) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(rowTint(for: item))
                .frame(width: 8, height: 8)

            Text(item.name)
                .font(.callout.weight(.medium))

            if item.isBaseline {
                SmallBadge(text: "基准", color: .blue)
            }
            if item.isSplitRouted {
                SmallBadge(
                    text: item.isDrifted ? "跨区分流" : "同区分流",
                    color: item.isDrifted ? .red : .orange
                )
            }
            if item.kind == .googleTermsCountry && (item.countryCode == "CN" || item.rawCountryLabel?.lowercased().contains("china") == true) {
                SmallBadge(text: "识别为 CN", color: .red)
            } else if item.isDrifted && !item.isSplitRouted {
                SmallBadge(text: "地区不一致", color: .orange)
            }

            Spacer()

            if item.succeeded {
                if let ip = item.egressIP {
                    Text(ip)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(item.isSplitRouted ? (item.isDrifted ? .red : .orange) : .primary)
                }
                if let cc = item.countryCode {
                    let label = (item.rawCountryLabel != nil && item.rawCountryLabel != cc)
                        ? "\(cc) · \(item.rawCountryLabel!)"
                        : cc
                    SmallBadge(text: label, color: item.isDrifted ? .orange : .green)
                } else if let raw = item.rawCountryLabel {
                    SmallBadge(text: raw, color: .gray)
                }
            } else {
                SmallBadge(text: item.errorMessage ?? "检测失败", color: .red)
            }

            Text("\(item.latencyMs) ms")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 60, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .help(item.url)
    }

    private func rowTint(for item: DriftProbeItemResult) -> Color {
        if !item.succeeded { return .gray }
        if item.kind == .googleTermsCountry && (item.countryCode == "CN" || item.rawCountryLabel?.lowercased().contains("china") == true) {
            return .red
        }
        if item.isSplitRouted && item.isDrifted {
            return .red
        }
        if item.isSplitRouted || item.isDrifted {
            return .orange
        }
        return .green
    }

    // MARK: - Single Exit Detailed Mode

    private var detailedModeSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("AI 服务可用性与地区")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if probeStore.engineStatus.isInstalled, let ts = probeStore.aiCheckedAt {
                        Text("最后检测：\(ProbeTimeFormatter.fullLabel(ts)) · 共 \(probeStore.aiResults.count) 家")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        if ProbeTimeFormatter.isStale(ts) {
                            SmallBadge(text: "缓存较旧", color: .orange)
                        }
                    }
                }

                Divider()

                if !probeStore.engineStatus.isInstalled {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.app")
                            .font(.system(size: 32))
                            .foregroundColor(.secondary)
                        Text("首次使用详细模式需下载检测组件（约 13 MB）")
                            .font(.callout.weight(.medium))
                        Text("可检测 ChatGPT、Claude、Gemini、Grok、Copilot、Meta AI、Mistral 等 14+ 家主流 AI 服务的可用性与识别地区。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 440)
                        HStack(spacing: 10) {
                            Button {
                                probeStore.downloadEngineAndRunDetailedCheck(ruleStore: ruleStore)
                            } label: {
                                HStack(spacing: 5) {
                                    if probeStore.isDownloadingEngine {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "arrow.down.circle.fill")
                                    }
                                    Text(probeStore.isDownloadingEngine ? "正在下载..." : "下载并开始检测")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(probeStore.isDownloadingEngine)

                            Button("选择已下载文件") {
                                pickCustomEngineBinary()
                            }
                            .disabled(probeStore.isDownloadingEngine)
                        }

                        VStack(spacing: 6) {
                            Text("也可手动下载（macOS \(probeStore.engineStatus.architecture)）：")
                                .font(.caption2)
                                .foregroundColor(.secondary)

                            HStack(spacing: 8) {
                                Text(probeStore.engineStatus.defaultDownloadURL)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                    .help(probeStore.engineStatus.defaultDownloadURL)

                                Button {
                                    copyDownloadURL()
                                } label: {
                                    Label(copiedDownloadURL ? "已复制" : "复制链接", systemImage: copiedDownloadURL ? "checkmark" : "doc.on.doc")
                                        .font(.caption2)
                                }
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(NSColor.controlBackgroundColor))
                            .cornerRadius(6)
                            .frame(maxWidth: 540)

                            HStack(spacing: 14) {
                                if let directURL = URL(string: probeStore.engineStatus.defaultDownloadURL) {
                                    Link("浏览器直接下载", destination: directURL)
                                        .font(.caption2)
                                }
                                if let releaseURL = URL(string: ExternalEngineManager.releasePageURLString) {
                                    Link("官方 Release 页面", destination: releaseURL)
                                        .font(.caption2)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                } else if !probeStore.aiResults.isEmpty {
                    HStack(spacing: 10) {
                        Picker("", selection: $aiFilter) {
                            ForEach(AIVendorFilter.allCases) { f in
                                Text(f.rawValue).tag(f)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 210)

                        if let envErr = probeStore.aiEnvelopeError, !envErr.isEmpty {
                            SmallBadge(text: "部分服务超时", color: .orange)
                                .help(envErr)
                        }
                        Spacer()
                    }

                    ForEach(filteredAIResults) { item in
                        aiResultRow(item)
                        if item.id != filteredAIResults.last?.id {
                            Divider().opacity(0.45)
                        }
                    }
                } else {
                    HStack {
                        Spacer()
                        Text("点击右上角「开始检测」，获取 14+ 家主流 AI 服务的可用性与识别地区。")
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 20)
                        Spacer()
                    }
                }
            }
            .padding(4)
        }
    }

    private func aiResultRow(_ item: AIVendorProbeResult) -> some View {
        let color = aiStatusColor(item.status)
        return HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(item.name)
                .font(.callout.weight(.medium))
                .frame(width: 150, alignment: .leading)
            SmallBadge(text: item.status.displayName, color: color)
            if let region = item.region, !region.isEmpty {
                SmallBadge(text: region, color: .blue)
            }
            if let unlockLabel = friendlyUnlockType(item.unlockType) {
                SmallBadge(text: unlockLabel, color: .secondary)
                    .help(item.unlockType ?? "")
            }
            Spacer()
            if let detail = item.info ?? item.error, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, 2)
    }

    private func friendlyUnlockType(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.caseInsensitiveCompare("Via DNS") == .orderedSame {
            return "DNS 分流"
        }
        return trimmed
    }

    private func aiStatusColor(_ status: AIVendorProbeStatus) -> Color {
        switch status {
        case .yes: return .green
        case .no, .banned: return .red
        case .restricted, .rateLimited: return .orange
        case .networkError, .unknown: return .gray
        }
    }

    // MARK: - Subtle Attribution Footer

    private var footerAttribution: some View {
        HStack(spacing: 4) {
            Spacer()
            Text("详细模式检测能力基于")
                .font(.caption2)
                .foregroundColor(.secondary)
            if let repoURL = URL(string: ExternalEngineManager.repoURLString) {
                Link("oneclickvirt/UnlockTests", destination: repoURL)
                    .font(.caption2)
            }
            Text("（Apache-2.0 协议）")
                .font(.caption2)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.top, 4)
    }

    // MARK: - Compact Advanced Settings Popover

    private var advancedSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("自定义检测代理（留空则自动跟随 FlClash）")
                    .font(.caption.weight(.semibold))
                TextField("http://127.0.0.1:7890", text: $proxyDraft)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("恢复自动") {
                        proxyDraft = ""
                        probeStore.setProxyOverride("", ruleStore: ruleStore)
                    }
                    .controlSize(.small)
                    Spacer()
                    Button("保存") {
                        probeStore.setProxyOverride(proxyDraft, ruleStore: ruleStore)
                        showAdvancedPopover = false
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("详细检测组件")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if let ver = probeStore.engineStatus.versionText {
                        Text(ver)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                    } else {
                        Text("未安装")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }
                }
                HStack(spacing: 6) {
                    Button(probeStore.engineStatus.isInstalled ? "更新组件" : "下载组件") {
                        showAdvancedPopover = false
                        Task { await probeStore.downloadOrUpdateEngine(ruleStore: ruleStore) }
                    }
                    .controlSize(.small)
                    .disabled(probeStore.isDownloadingEngine || probeStore.isRunningAI)

                    Button("选择本地文件") {
                        showAdvancedPopover = false
                        pickCustomEngineBinary()
                    }
                    .controlSize(.small)
                    .disabled(probeStore.isDownloadingEngine || probeStore.isRunningAI)

                    if probeStore.engineStatus.hasBackup {
                        Button("回滚") {
                            showAdvancedPopover = false
                            Task { await probeStore.rollbackEngine(ruleStore: ruleStore) }
                        }
                        .controlSize(.small)
                        .disabled(probeStore.isDownloadingEngine || probeStore.isRunningAI)
                    }
                }
                HStack(spacing: 8) {
                    Text(probeStore.engineStatus.defaultDownloadURL)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(probeStore.engineStatus.defaultDownloadURL)
                    Button(copiedDownloadURL ? "已复制" : "复制") {
                        copyDownloadURL()
                    }
                    .controlSize(.mini)
                    if let releaseURL = URL(string: ExternalEngineManager.releasePageURLString) {
                        Link("Release", destination: releaseURL)
                            .font(.caption2)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("快速检测规则")
                    .font(.caption.weight(.semibold))
                HStack(spacing: 6) {
                    Button("打开规则文件") {
                        NSWorkspace.shared.open(probeStore.driftConfigFileURL)
                    }
                    .controlSize(.small)
                    Button("重载") {
                        probeStore.reloadDriftConfig()
                    }
                    .controlSize(.small)
                    Button("恢复默认") {
                        probeStore.resetDriftConfig()
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("本地检测缓存")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if probeStore.cachedNodeCount > 0 {
                        Text("已缓存 \(probeStore.cachedNodeCount) 个节点")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                Button("清除检测缓存") {
                    probeStore.clearProbeCache()
                }
                .controlSize(.small)
                .disabled(probeStore.cachedNodeCount == 0 && probeStore.driftReport == nil && probeStore.aiResults.isEmpty)
            }

            if !probeStore.aiRawOutput.isEmpty {
                Divider()
                Button("查看详细检测原始输出") {
                    showAdvancedPopover = false
                    showRawJSON = true
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 310)
    }

    private var rawJSONSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("原始检测输出")
                    .font(.headline)
                Spacer()
                Button("关闭") { showRawJSON = false }
            }
            ScrollView {
                Text(probeStore.aiRawOutput)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(6)
        }
        .padding(16)
        .frame(width: 720, height: 480)
    }

    private func copyDownloadURL() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(probeStore.engineStatus.defaultDownloadURL, forType: .string)
        copiedDownloadURL = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            copiedDownloadURL = false
        }
    }

    private func pickCustomEngineBinary() {
        let panel = NSOpenPanel()
        panel.title = "选择本地检测组件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task { await probeStore.setCustomEnginePath(url.path, ruleStore: ruleStore) }
        }
    }
}
