import SwiftUI
import FlClashRuleManagerCore

struct ConnectionsView: View {
    @ObservedObject var store: RuleStore
    @ObservedObject var probeStore: NodeProbeStore
    @State private var searchText = ""
    @State private var autoRefresh = true
    @State private var isTogglingProcessMode = false
    @State private var pendingRule: AppRule?
    @State private var showCloseAllConfirm = false

    private var findProcessMode: String {
        (probeStore.runtimeInfo?.findProcessMode ?? "").lowercased()
    }

    private var filteredConnections: [ClashConnection] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.connections }
        return store.connections.filter {
            $0.process.localizedCaseInsensitiveContains(q)
                || $0.processPath.localizedCaseInsensitiveContains(q)
                || $0.displayDestination.localizedCaseInsensitiveContains(q)
                || $0.displayChain.localizedCaseInsensitiveContains(q)
                || $0.rule.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                    TextField("搜索进程名、路径、域名或出口...", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(6)
                .frame(maxWidth: 320)

                Text("共 \(filteredConnections.count) 条活跃连接")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Spacer()

                HStack(spacing: 6) {
                    Text("进程查找")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("", selection: Binding<String>(
                        get: { findProcessMode.isEmpty ? "strict" : findProcessMode },
                        set: { newVal in
                            guard newVal != findProcessMode, !isTogglingProcessMode else { return }
                            isTogglingProcessMode = true
                            Task {
                                await store.setFindProcessMode(newVal)
                                await probeStore.refreshRuntimeInfo(
                                    controllerURL: store.config.controllerURL,
                                    controllerSecret: store.config.controllerSecret
                                )
                                await store.refreshConnections()
                                isTogglingProcessMode = false
                            }
                        }
                    )) {
                        Text("关闭").tag("off")
                        Text("按需").tag("strict")
                        Text("始终").tag("always")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 136)
                    .disabled(!store.isControllerConnected || isTogglingProcessMode)
                }
                .help("进程查找模式（Mihomo find-process-mode）：关闭(off)不解析进程；按需(strict)仅在存在进程规则时解析；始终(always)解析全部新连接。仅对新连接生效，重启 FlClash 后恢复 FlClash 原设置。")

                Toggle("2 秒自动刷新", isOn: $autoRefresh)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Button {
                    showCloseAllConfirm = true
                } label: {
                    Label("断开全部", systemImage: "xmark.circle")
                }
                .disabled(!store.isControllerConnected || store.connections.isEmpty)

                Button {
                    Task { await store.refreshConnections() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if !store.isControllerConnected {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary)
                    Text("未连接到 FlClash 外部控制器")
                        .font(.title3.weight(.medium))
                    Text("请先在 FlClash 设置中开启 External Controller（\(store.config.controllerURL)），再点击刷新。")
                        .font(.callout)
                        .foregroundColor(.secondary)
                    Spacer()
                }
            } else if filteredConnections.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text("当前没有匹配的活跃连接")
                        .foregroundColor(.secondary)
                    Spacer()
                }
            } else {
                List(filteredConnections) { conn in
                    connectionRow(conn)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("实时连接")
        .task(id: autoRefresh) {
            await store.refreshConnections()
            guard autoRefresh else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }
                await store.refreshConnections()
            }
        }
        .sheet(item: $pendingRule) { rule in
            AppRuleEditorSheet(store: store, initialRule: rule, isNew: true) { saved in
                store.addAppRule(saved)
                store.setStatus("已从实时连接创建规则「\(saved.displayName)」，点击「应用并热更新」生效", isError: false)
            }
        }
        .alert("确认断开全部活跃连接？", isPresented: $showCloseAllConfirm) {
            Button("断开全部", role: .destructive) {
                Task { await store.closeAllConnections() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将立即断开 FlClash 当前的 \(store.connections.count) 条活跃连接（可能影响正在进行的 SSH、下载或音视频通话）。")
        }
    }

    private func connectionRow(_ conn: ClashConnection) -> some View {
        let appRoot = AppScanner.extractAppBundleRoot(from: conn.processPath)
        return HStack(spacing: 10) {
            AppIconView(bundlePath: appRoot, size: 26)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(conn.process.isEmpty ? "未知进程" : conn.process)
                        .font(.body.weight(.medium))
                    if !conn.network.isEmpty {
                        SmallBadge(text: conn.network, color: .blue)
                    }
                    Text(conn.displayDestination)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack(spacing: 8) {
                    if !conn.processPath.isEmpty {
                        Text(conn.processPath)
                            .font(.caption2)
                            .foregroundColor(.secondary.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if !conn.rule.isEmpty {
                        SmallBadge(text: conn.rulePayload.isEmpty ? conn.rule : "\(conn.rule): \(conn.rulePayload)", color: .gray)
                    }
                }
            }

            Spacer()

            if !conn.displayChain.isEmpty {
                Text(conn.displayChain)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Button("加为规则") {
                pendingRule = makeDraftRule(from: conn, appRoot: appRoot)
            }
            .controlSize(.small)
            .disabled(conn.process.isEmpty && conn.processPath.isEmpty)

            Button {
                Task { await store.closeConnection(id: conn.id) }
            } label: {
                Image(systemName: "xmark.circle")
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.borderless)
            .help("断开此连接")
        }
        .padding(.vertical, 3)
    }

    private func makeDraftRule(from conn: ClashConnection, appRoot: String?) -> AppRule {
        let defaultTarget = store.allTargets.first(where: { $0 == "DIRECT" }) ?? "DIRECT"
        if let appRoot {
            let name = URL(fileURLWithPath: appRoot).deletingPathExtension().lastPathComponent
            return AppRule(
                displayName: name,
                appBundlePath: appRoot,
                matchMode: .processPathWildcard,
                content: "\(appRoot)/*",
                target: defaultTarget,
                note: "来自实时连接"
            )
        }
        if !conn.process.isEmpty {
            return AppRule(
                displayName: conn.process,
                matchMode: .processName,
                content: conn.process,
                target: defaultTarget,
                note: "来自实时连接"
            )
        }
        return AppRule(
            displayName: URL(fileURLWithPath: conn.processPath).lastPathComponent,
            matchMode: .processPath,
            content: conn.processPath,
            target: defaultTarget,
            note: "来自实时连接"
        )
    }
}
