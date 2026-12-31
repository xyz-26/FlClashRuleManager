import SwiftUI
import FlClashRuleManagerCore

enum SidebarItem: String, CaseIterable, Identifiable {
    case overview
    case appRules
    case generalRules
    case connections
    case nodeProbe
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .appRules: return "应用规则"
        case .generalRules: return "通用规则"
        case .connections: return "实时连接"
        case .nodeProbe: return "节点检测"
        case .settings: return "接入与设置"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "house"
        case .appRules: return "square.grid.2x2"
        case .generalRules: return "list.bullet.rectangle"
        case .connections: return "antenna.radiowaves.left.and.right"
        case .nodeProbe: return "waveform.path.ecg"
        case .settings: return "gearshape"
        }
    }
}

struct MainView: View {
    @ObservedObject var store: RuleStore
    @ObservedObject var probeStore: NodeProbeStore
    @State private var selection: SidebarItem? = .overview
    @State private var showAutoBindConfirm = false

    private var needsSetup: Bool {
        !store.isControllerConnected || store.mountedProviders.isEmpty
    }

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                HStack {
                    Label(item.title, systemImage: item.systemImage)
                    Spacer()
                    if item == .appRules && !store.config.appRules.isEmpty {
                        Text("\(store.config.appRules.count)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else if item == .generalRules && !store.config.generalRules.isEmpty {
                        Text("\(store.config.generalRules.count)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else if item == .settings && needsSetup {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                    }
                }
                .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 195, max: 230)
        } detail: {
            VStack(spacing: 0) {
                if needsSetup && (selection ?? .appRules) != .settings {
                    setupPromptBar
                    Divider()
                } else if !store.unmountedRuleTargets.isEmpty {
                    unmountedNodesBanner
                    Divider()
                }

                if !store.statusMessage.isEmpty {
                    statusBanner
                    Divider()
                }

                Group {
                    switch selection ?? .overview {
                    case .overview:
                        OverviewView(
                            store: store,
                            probeStore: probeStore,
                            selection: $selection,
                            onRequestAutoBind: { showAutoBindConfirm = true }
                        )
                    case .appRules:
                        AppRulesView(store: store)
                    case .generalRules:
                        GeneralRulesView(store: store)
                    case .connections:
                        ConnectionsView(store: store, probeStore: probeStore)
                    case .nodeProbe:
                        NodeProbeView(ruleStore: store, probeStore: probeStore)
                    case .settings:
                        SettingsView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert("确认更新 FlClash 桥接脚本？", isPresented: $showAutoBindConfirm) {
            Button("继续") {
                Task {
                    if !store.overflowSingleNodeTargets.isEmpty {
                        await store.expandNodeSlotsAndRebind()
                    } else {
                        await store.autoBindToFlClash()
                    }
                    await probeStore.refreshContext(ruleStore: store)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将自动备份 FlClash 配置并升级桥接脚本，完成后需要重新打开 FlClash。升级后日常切换任意单节点均无需再重启。")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !store.isBinding && !store.isRefreshingController && !probeStore.isBusy else {
                return
            }
            Task {
                await store.refreshControllerState(showStatus: false)
                await probeStore.refreshContext(ruleStore: store)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                controllerStatusPill

                Button {
                    Task {
                        await store.refreshControllerState(showStatus: true)
                        await probeStore.refreshContext(ruleStore: store)
                    }
                } label: {
                    if store.isRefreshingController {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新状态", systemImage: "arrow.clockwise")
                    }
                }
                .help("刷新 FlClash 连接状态、策略组与已挂载规则集 (⌘R)")

                if store.hasUnsavedChanges || store.isApplying {
                    Button {
                        Task { await store.applyAndHotReload() }
                    } label: {
                        applyToolbarButtonLabel
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isApplying)
                    .help("存在未应用的改动，点击写入本地规则集并热更新 FlClash (⌘S)")
                } else {
                    Button {
                        Task { await store.applyAndHotReload() }
                    } label: {
                        applyToolbarButtonLabel
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isApplying)
                    .help("当前无未应用改动，点击可重新写入并热更新 FlClash (⌘S)")
                }
            }
        }
    }

    private var applyToolbarButtonLabel: some View {
        HStack(spacing: 5) {
            if store.isApplying {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: store.hasUnsavedChanges ? "bolt.fill" : "bolt")
            }
            Text(store.isApplying ? "应用中..." : "应用并热更新")
        }
    }

    private var setupPromptBar: some View {
        HStack(spacing: 12) {
            Image(systemName: store.isControllerConnected ? "puzzlepiece.extension" : "bolt.slash.circle.fill")
                .font(.title3)
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(store.isControllerConnected ? "已连接 FlClash，但尚未挂载规则集脚本" : "尚未连接到 FlClash 外部控制器（9090）")
                    .font(.callout.weight(.semibold))
                Text(store.isControllerConnected
                     ? "点击「一键自动接入」挂载桥接脚本，之后改规则零重启秒生效。"
                     : "点击「一键自动接入」自动启用 9090 与密钥、绑定脚本并连接（只需一次）。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                showAutoBindConfirm = true
            } label: {
                HStack(spacing: 5) {
                    if store.isBinding {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                    Text(store.isBinding ? "正在接入..." : "一键自动接入 FlClash")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(store.isBinding || store.isApplying)

            Button("重试连接") {
                Task { await store.refreshControllerState(showStatus: true) }
            }
            .controlSize(.small)
            .disabled(store.isRefreshingController)

            Button("详细设置") {
                selection = .settings
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.11))
    }

    private var unmountedNodesBanner: some View {
        let isOverflow = store.mountedSlotCount > 0 && !store.overflowSingleNodeTargets.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.title3)
                .foregroundColor(.teal)

            VStack(alignment: .leading, spacing: 2) {
                Text(isOverflow
                     ? "独立单节点规则数量已达上限（\(store.mountedSlotCount) 个）"
                     : "升级一次配置脚本，之后切换单节点无需重启 FlClash")
                    .font(.callout.weight(.semibold))
                Text(isOverflow
                     ? "超出上限的节点：\(store.overflowSingleNodeTargets.prefix(3).joined(separator: "、"))"
                     : "待生效节点：\(store.unmountedRuleTargets.prefix(3).joined(separator: "、"))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Button {
                showAutoBindConfirm = true
            } label: {
                HStack(spacing: 5) {
                    if store.isBinding {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                    Text(store.isBinding ? "正在更新..." : (isOverflow ? "扩容并更新" : "立即升级"))
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(store.isBinding || store.isApplying)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.teal.opacity(0.11))
    }

    private var controllerStatusPill: some View {
        Button {
            selection = .settings
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.isControllerConnected ? (store.mountedProviders.isEmpty ? Color.orange : Color.green) : Color.orange)
                    .frame(width: 8, height: 8)
                Text(statusPillText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color(NSColor.controlBackgroundColor))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("点击打开「接入与设置」")
    }

    private var statusPillText: String {
        if store.isControllerConnected {
            if store.mountedProviders.isEmpty {
                return "已连接（未挂载脚本）"
            }
            return "已连接 · \(store.mountedProviders.count) 个规则集"
        }
        return "未连接控制器"
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: store.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(store.statusIsError ? .red : .green)
            Text(store.statusMessage)
                .font(.callout)
                .lineLimit(2)
            Spacer()
            if store.canUndoDelete {
                Button("撤销") {
                    store.undoLastDelete()
                }
                .controlSize(.small)
            }
            Button {
                store.statusMessage = ""
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(store.statusIsError ? Color.red.opacity(0.10) : Color.green.opacity(0.10))
    }
}
