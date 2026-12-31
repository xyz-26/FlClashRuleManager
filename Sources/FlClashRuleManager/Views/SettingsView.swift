import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FlClashRuleManagerCore

struct SettingsView: View {
    @ObservedObject var store: RuleStore
    @State private var urlDraft = ""
    @State private var secretDraft = ""
    @State private var showYAMLPreview = false
    @State private var showBridgeSource = false
    @State private var showAutoBindConfirm = false
    @State private var showUnbindConfirm = false
    @State private var copiedBridge = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                quickSetupHeroCard

                HStack(alignment: .top, spacing: 14) {
                    controllerCard
                        .frame(maxWidth: .infinity, alignment: .top)
                    bucketOrderCard
                        .frame(maxWidth: .infinity, alignment: .top)
                }

                advancedScriptSection
            }
            .padding(16)
        }
        .navigationTitle("接入与设置")
        .onAppear {
            urlDraft = store.config.controllerURL
            secretDraft = store.config.controllerSecret
        }
        .onChange(of: store.config.controllerURL) { newValue in
            if urlDraft != newValue { urlDraft = newValue }
        }
        .onChange(of: store.config.controllerSecret) { newValue in
            if secretDraft != newValue { secretDraft = newValue }
        }
        .sheet(isPresented: $showYAMLPreview) {
            YAMLPreviewSheet(store: store)
        }
        .alert("确认自动接入 FlClash？", isPresented: $showAutoBindConfirm) {
            Button("继续接入") {
                Task { await store.autoBindToFlClash() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将自动备份 FlClash 的 database.sqlite 与偏好设置，必要时开启 127.0.0.1:9090 并生成随机密钥（已有配置原样保留），绑定桥接脚本后重新打开 FlClash 到前台（不再修改 autoRun 设置）。")
        }
        .alert("确认解除 FlClash 绑定？", isPresented: $showUnbindConfirm) {
            Button("解除绑定", role: .destructive) {
                Task { await store.unbindFromFlClash() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将备份 FlClash 数据库，移除桥接脚本并还原绑定的订阅（本工具里的 rules.json 不会删除），随后重新打开 FlClash 到前台。")
        }
    }

    // MARK: - Top Hero Card (Primary Action Immediately Visible)

    private var quickSetupHeroCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(store.isControllerConnected && !store.mountedProviders.isEmpty ? Color.green : Color.orange)
                                .frame(width: 9, height: 9)
                            Text(heroStatusTitle)
                                .font(.headline)
                        }
                        Text(heroStatusSubtitle)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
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
                            Text(store.isBinding ? "正在接入 FlClash..." : "一键自动接入 FlClash")
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(store.isBinding || store.isApplying)
                    .help("自动备份、启用 9090 与密钥（已有则保留）、绑定桥接脚本并短暂重启一次 FlClash")
                }

                Divider()

                HStack(spacing: 10) {
                    Button {
                        if store.syncControllerFromFlClash() {
                            urlDraft = store.config.controllerURL
                            secretDraft = store.config.controllerSecret
                            Task { await store.refreshControllerState(showStatus: true) }
                        }
                    } label: {
                        Label("从 FlClash 自动读取", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .controlSize(.small)

                    Button {
                        showYAMLPreview = true
                    } label: {
                        Label("预览 YAML", systemImage: "doc.text.magnifyingglass")
                    }
                    .controlSize(.small)

                    Button {
                        try? FileManager.default.createDirectory(at: store.dataDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(store.dataDirectory)
                    } label: {
                        Label("打开数据目录", systemImage: "folder")
                    }
                    .controlSize(.small)

                    Button(role: .destructive) {
                        showUnbindConfirm = true
                    } label: {
                        Label("解除 FlClash 绑定", systemImage: "xmark.circle")
                    }
                    .controlSize(.small)
                    .disabled(store.isBinding || store.isApplying)

                    Spacer()

                    Text("首次点击会备份数据库并短暂重启一次 FlClash，此后按 ⌘S 零重启热更新")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            .padding(8)
        }
    }

    private var heroStatusTitle: String {
        if store.isControllerConnected && !store.mountedProviders.isEmpty {
            return "已就绪 · \(store.controllerVersion)（已挂载 \(store.mountedProviders.count) 个规则集）"
        }
        if store.isControllerConnected {
            return "已连接 FlClash（\(store.controllerVersion)），等待挂载脚本"
        }
        return "尚未连接到 FlClash 外部控制器"
    }

    private var heroStatusSubtitle: String {
        if store.availableProxyGroups.isEmpty && store.availableNodes.isEmpty {
            return "接入后将自动同步策略组、具体节点与规则集，无需手动编辑配置。"
        }
        let groupsText = store.availableProxyGroups.joined(separator: " · ")
        let nodePart = store.availableNodes.isEmpty ? "" : "   |   可选节点：\(store.availableNodes.count) 个"
        if store.mountedProviders.isEmpty {
            return "已发现策略组：\(groupsText)\(nodePart)"
        }
        return "策略组：\(groupsText)\(nodePart)   |   已挂载：\(store.mountedProviders.count) 个规则集"
    }

    // MARK: - Middle Two-Column Grid

    private var controllerCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("控制器地址")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                    TextField("http://127.0.0.1:9090", text: $urlDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Secret（可选，已自动读取）")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                    SecureField("如未设置密钥请留空", text: $secretDraft)
                        .textFieldStyle(.roundedBorder)
                }

                Toggle("热更新时自动断开受影响的旧长连接", isOn: Binding(
                    get: { store.config.closeAffectedConnectionsOnApply },
                    set: { store.setCloseAffectedConnectionsOnApply($0) }
                ))
                .font(.caption)

                HStack(spacing: 8) {
                    Button("保存并测试连接") {
                        store.updateControllerSettings(url: urlDraft, secret: secretDraft)
                        Task { await store.refreshControllerState(showStatus: true) }
                    }
                    .controlSize(.small)

                    Spacer()
                }

                Divider()

                HStack(spacing: 8) {
                    Text("配置备份：")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Button("导入 rules.json") { importBackup() }
                        .controlSize(.small)
                    Button("导出（不含密钥）") { exportBackup(includeSecret: false) }
                        .controlSize(.small)
                    Spacer()
                }
            }
            .padding(8)
        } label: {
            Label("外部控制器连接", systemImage: "link")
                .font(.headline)
        }
    }

    private var bucketOrderCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text("排在越上方命中优先级越高（改动后需重跑一次「一键自动接入」）：")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(store.config.bucketOrder.enumerated()), id: \.element) { idx, target in
                            HStack(spacing: 8) {
                                Text("\(idx + 1).")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 22, alignment: .trailing)
                                TargetBadge(target: target, isNode: store.isNodeTarget(target))
                                Text(ProviderNaming.providerId(for: target))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    store.moveBucketUp(target)
                                } label: {
                                    Image(systemName: "arrow.up")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .disabled(idx == 0)
                                Button {
                                    store.moveBucketDown(target)
                                } label: {
                                    Image(systemName: "arrow.down")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .disabled(idx == store.config.bucketOrder.count - 1)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .frame(maxHeight: 168)

                Divider()

                HStack(spacing: 6) {
                    Image(systemName: "tray.full")
                        .font(.caption2)
                        .foregroundColor(.teal)
                    Text("独立单节点规则：已启用免重启支持（当前使用 \(store.config.nodeSlotAssignments.count)/\(max(store.mountedSlotCount, store.config.nodeSlotCount)) 个不同节点）")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(8)
        } label: {
            Label("规则集优先级顺序", systemImage: "arrow.up.arrow.down")
                .font(.headline)
        }
    }

    // MARK: - Collapsible Advanced Bridge Script

    private var advancedScriptSection: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $showBridgeSource) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("通常无需手动操作；如需在其他订阅中手动粘贴，可使用下方脚本。")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    ScrollView {
                        Text(store.generatedBridgeScript)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                    }
                    .frame(height: 180)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
                }
                .padding(.top, 8)
            } label: {
                HStack {
                    Label("高级：flclash-bridge.js 桥接脚本源码", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.callout.weight(.medium))
                    Spacer()
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(store.generatedBridgeScript, forType: .string)
                        copiedBridge = true
                        store.setStatus("已复制 flclash-bridge.js 到剪贴板", isError: false)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            copiedBridge = false
                        }
                    } label: {
                        Label(copiedBridge ? "已复制" : "复制脚本", systemImage: copiedBridge ? "checkmark" : "doc.on.doc")
                    }
                    .controlSize(.small)
                }
            }
            .padding(6)
        }
    }

    // MARK: - Backup Helpers

    private func exportBackup(includeSecret: Bool) {
        let data: Data
        do {
            data = try store.exportConfigData(includeSecret: includeSecret)
        } catch {
            store.setStatus("导出失败：\(error.localizedDescription)", isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "rules.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                store.setStatus("已导出不含密钥的配置到 \(url.lastPathComponent)", isError: false)
            } catch {
                store.setStatus("导出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                try store.importConfig(from: data)
            } catch {
                store.setStatus("导入失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

private struct YAMLPreviewSheet: View {
    @ObservedObject var store: RuleStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let buckets = store.generatedRulesetBuckets()
        VStack(spacing: 0) {
            HStack {
                Text("规则集 YAML 预览")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(store.allTargets, id: \.self) { target in
                        let id = ProviderNaming.providerId(for: target)
                        let yaml = ProviderNaming.generateRulesetYAML(lines: buckets[target] ?? [])
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                TargetBadge(target: target, isNode: store.isNodeTarget(target))
                                Text("\(id).yaml")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            Text(yaml)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(Color(NSColor.textBackgroundColor))
                                .cornerRadius(6)
                        }
                    }
                }
                .padding()
            }
        }
        .frame(width: 680, height: 520)
    }
}
