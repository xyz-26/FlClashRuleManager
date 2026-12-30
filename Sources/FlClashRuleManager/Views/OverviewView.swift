import SwiftUI
import FlClashRuleManagerCore

struct OverviewView: View {
    @ObservedObject var store: RuleStore
    @ObservedObject var probeStore: NodeProbeStore
    @Binding var selection: SidebarItem?
    var onRequestAutoBind: () -> Void

    private var enabledAppRulesCount: Int {
        store.config.appRules.filter(\.enabled).count
    }

    private var enabledGeneralRulesCount: Int {
        store.config.generalRules.filter(\.enabled).count
    }

    private var needsSetup: Bool {
        !store.isControllerConnected || store.mountedProviders.isEmpty
    }

    private var activeNodeText: String {
        if let node = probeStore.runtimeInfo?.activeNodeName, !node.isEmpty {
            return node
        }
        return store.isControllerConnected ? "未检测到当前节点" : "等待连接 FlClash"
    }

    private var exitStatusSummary: (title: String, detail: String, color: Color) {
        if probeStore.isRunningDrift || probeStore.isRunningAI {
            return ("检测中...", "正在获取当前出口状态", .accentColor)
        }
        guard let report = probeStore.driftReport else {
            return ("尚未检测", "点击可快速查看分流与地区", .secondary)
        }
        let rel = ProbeTimeFormatter.relativeLabel(report.checkedAt)
        let staleSuffix = ProbeTimeFormatter.isStale(report.checkedAt) ? " · 较旧" : ""
        if !report.items.contains(where: \.succeeded) {
            return ("检测失败", "\(rel) · 请检查代理连接\(staleSuffix)", .gray)
        }
        if report.isGoogleRestrictedToCN || report.hasCrossRegionSplitRouting {
            return ("受限/跨区分流", "\(rel) · \(report.distinctCountries.joined(separator: " / "))\(staleSuffix)", .red)
        }
        if report.hasSplitRouting || report.hasRegionDrift {
            return ("同区分流/漂移", "\(rel) · \(report.baselineIP ?? "-")\(staleSuffix)", .orange)
        }
        return ("正常一致", "\(rel) · \(report.baselineIP ?? "-")\(staleSuffix)", .green)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heroStatusCard
                metricCardsGrid
                nodeHealthSummaryCard
                quickActionsCard
            }
            .padding(16)
        }
        .navigationTitle("概览")
        .task {
            if store.isControllerConnected {
                await store.refreshConnections()
            }
        }
    }

    // MARK: - Hero Status Card

    private var heroStatusCard: some View {
        GroupBox {
            HStack(spacing: 14) {
                Circle()
                    .fill(needsSetup ? Color.orange : Color.green)
                    .frame(width: 11, height: 11)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(store.isControllerConnected
                             ? "已连接 FlClash \(store.controllerVersion.isEmpty ? "" : "(\(store.controllerVersion))")"
                             : "未连接到 FlClash")
                            .font(.headline)

                        if let mode = probeStore.runtimeInfo?.mode {
                            SmallBadge(
                                text: mode.lowercased() == "global" ? "全局" : (mode.lowercased() == "rule" ? "规则" : mode.uppercased()),
                                color: mode.lowercased() == "global" ? .purple : .blue
                            )
                        }
                    }

                    Text("当前出口：\(activeNodeText)")
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if needsSetup {
                    Button {
                        onRequestAutoBind()
                    } label: {
                        HStack(spacing: 5) {
                            if store.isBinding {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "wand.and.stars")
                            }
                            Text(store.isBinding ? "正在接入..." : "一键接入 FlClash")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(store.isBinding)
                } else {
                    if store.hasUnsavedChanges {
                        Button {
                            Task { await store.applyAndHotReload() }
                        } label: {
                            Label("应用并热更新", systemImage: "bolt.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isApplying)
                    }

                    Button {
                        probeStore.runDriftCheck(ruleStore: store)
                    } label: {
                        HStack(spacing: 5) {
                            if probeStore.isRunningDrift {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "waveform.path.ecg")
                            }
                            Text("快速检测当前出口")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(probeStore.isRunningDrift)
                }
            }
            .padding(8)
        }
    }

    // MARK: - 4 Clickable Metric Cards

    private var metricCardsGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 185, maximum: .infinity), spacing: 12)]
        let exit = exitStatusSummary

        return LazyVGrid(columns: columns, spacing: 12) {
            metricCard(
                title: "应用规则",
                value: "\(enabledAppRulesCount)",
                subtitle: "共 \(store.config.appRules.count) 条 · 已启用 \(enabledAppRulesCount) 条",
                icon: "square.grid.2x2",
                tint: .accentColor
            ) {
                selection = .appRules
            }

            metricCard(
                title: "通用规则",
                value: "\(enabledGeneralRulesCount)",
                subtitle: "共 \(store.config.generalRules.count) 条 · 已启用 \(enabledGeneralRulesCount) 条",
                icon: "list.bullet.rectangle",
                tint: .indigo
            ) {
                selection = .generalRules
            }

            metricCard(
                title: "实时连接",
                value: store.isControllerConnected ? "\(store.connections.count)" : "—",
                subtitle: "\(store.availableProxyGroups.count) 个策略组 · \(store.availableNodes.count) 个节点",
                icon: "antenna.radiowaves.left.and.right",
                tint: .blue
            ) {
                selection = .connections
            }

            metricCard(
                title: "节点检测",
                value: exit.title,
                subtitle: exit.detail,
                icon: "waveform.path.ecg",
                tint: exit.color
            ) {
                selection = .nodeProbe
            }
        }
    }

    private func metricCard(
        title: String,
        value: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: icon)
                            .foregroundColor(tint)
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundColor(.secondary.opacity(0.6))
                    }
                    Text(value)
                        .font(.title2.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Latest Node Health Card

    private var nodeHealthSummaryCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("最近一次节点检测")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("打开节点检测") {
                        selection = .nodeProbe
                    }
                    .controlSize(.small)
                }

                Divider()

                if let report = probeStore.driftReport {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(report.isHealthy ? Color.green : ((report.isGoogleRestrictedToCN || report.hasCrossRegionSplitRouting) ? Color.red : Color.orange))
                            .frame(width: 9, height: 9)
                        Text(report.headline)
                            .font(.callout.weight(.medium))
                        Spacer()
                        Text("最后检测：\(ProbeTimeFormatter.fullLabel(report.checkedAt))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        if ProbeTimeFormatter.isStale(report.checkedAt) {
                            SmallBadge(text: "缓存较旧", color: .orange)
                        }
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
                        if let aiAt = probeStore.aiCheckedAt, !probeStore.aiResults.isEmpty {
                            SmallBadge(
                                text: "AI \(ProbeTimeFormatter.relativeLabel(aiAt))",
                                color: ProbeTimeFormatter.isStale(aiAt) ? .orange : .secondary
                            )
                        }
                        Spacer()
                        Text("检测节点：\(report.activeNodeName)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } else {
                    HStack(spacing: 10) {
                        Text("还未检测当前出口。可先快速检测单个出口，或直接进入策略组批量筛选。")
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("立即快速检测") {
                            probeStore.runDriftCheck(ruleStore: store)
                        }
                        .controlSize(.small)
                        .disabled(probeStore.isRunningDrift)

                        if let firstGroup = probeStore.proxyGroupDetails.first {
                            Button("去检测「\(firstGroup.name)」") {
                                probeStore.selectedScope = .proxyGroup(firstGroup.name)
                                selection = .nodeProbe
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(6)
        }
    }

    // MARK: - Quick Actions

    private var quickActionsCard: some View {
        GroupBox {
            HStack(spacing: 10) {
                Text("常用入口")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)

                Spacer()

                Button {
                    selection = .appRules
                } label: {
                    Label("应用规则", systemImage: "square.grid.2x2")
                }
                .controlSize(.small)

                Button {
                    selection = .generalRules
                } label: {
                    Label("通用规则", systemImage: "list.bullet.rectangle")
                }
                .controlSize(.small)

                Button {
                    selection = .connections
                } label: {
                    Label("实时连接", systemImage: "antenna.radiowaves.left.and.right")
                }
                .controlSize(.small)

                Button {
                    selection = .nodeProbe
                } label: {
                    Label("节点检测", systemImage: "waveform.path.ecg")
                }
                .controlSize(.small)

                Button {
                    selection = .settings
                } label: {
                    Label("接入与设置", systemImage: "gearshape")
                }
                .controlSize(.small)
            }
            .padding(6)
        }
    }
}
