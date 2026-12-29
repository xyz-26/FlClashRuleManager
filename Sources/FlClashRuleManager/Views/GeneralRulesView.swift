import SwiftUI
import FlClashRuleManagerCore

struct GeneralRulesView: View {
    @ObservedObject var store: RuleStore
    @State private var editingRule: GeneralRule?
    @State private var editingIsNew = false
    @State private var searchText = ""

    private var hasAnyFilteredRules: Bool {
        GeneralRuleCategory.allCases.contains { !rules(in: $0).isEmpty }
    }

    private func rules(in category: GeneralRuleCategory) -> [GeneralRule] {
        store.config.generalRules.filter { rule in
            guard rule.action.category == category else { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { return true }
            return rule.content.localizedCaseInsensitiveContains(q)
                || rule.action.rawValue.localizedCaseInsensitiveContains(q)
                || rule.target.localizedCaseInsensitiveContains(q)
                || rule.note.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            presetBar
            Divider()

            if !hasAnyFilteredRules {
                emptyState
            } else {
                List {
                    ForEach(GeneralRuleCategory.allCases) { category in
                        let items = rules(in: category)
                        if !items.isEmpty {
                            Section(category.displayName) {
                                ForEach(items) { rule in
                                    GeneralRuleRow(
                                        rule: rule,
                                        isNode: store.isNodeTarget(rule.target),
                                        onToggle: { store.toggleGeneralRule(id: rule.id) },
                                        onEdit: {
                                            editingIsNew = false
                                            editingRule = rule
                                        },
                                        onDelete: { store.deleteGeneralRule(id: rule.id) }
                                    )
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("通用规则")
        .sheet(item: $editingRule) { rule in
            GeneralRuleEditorSheet(store: store, initialRule: rule, isNew: editingIsNew) { updated in
                store.updateGeneralRule(updated)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("搜索域名、IP、动作或备注...", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(6)
            .frame(maxWidth: 300)

            Spacer()

            Button {
                editingIsNew = true
                editingRule = GeneralRule(
                    action: .domainSuffix,
                    content: "",
                    target: "DIRECT",
                    noResolve: true
                )
            } label: {
                Label("新增通用规则", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var presetBar: some View {
        HStack(spacing: 8) {
            Text("一键预设：")
                .font(.caption.weight(.medium))
                .foregroundColor(.secondary)

            Button {
                store.addPresetTailscaleDirect()
            } label: {
                Label("Tailscale 直连", systemImage: "network")
            }
            .controlSize(.small)

            Button {
                store.addPresetEasyTierDirect()
            } label: {
                Label("EasyTier 直连", systemImage: "point.3.connected.trianglepath.dotted")
            }
            .controlSize(.small)

            Button {
                store.addPresetLANDirect()
            } label: {
                Label("局域网直连", systemImage: "wifi")
            }
            .controlSize(.small)

            Button {
                store.addPresetBlockQUIC()
            } label: {
                Label("全局禁 QUIC (UDP 443)", systemImage: "hand.raised")
            }
            .controlSize(.small)

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 44))
                .foregroundColor(.secondary.opacity(0.6))
            Text(store.config.generalRules.isEmpty ? "还没有通用规则" : "没有匹配的规则")
                .font(.title3.weight(.medium))
            Text(store.config.generalRules.isEmpty
                 ? "可点击上方「一键预设」快速添加 Tailscale、EasyTier 或局域网直连。"
                 : "尝试调整搜索词。")
                .font(.callout)
                .foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GeneralRuleRow: View {
    let rule: GeneralRule
    let isNode: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { rule.enabled }, set: { _ in onToggle() }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    SmallBadge(text: rule.action.rawValue, color: .indigo)
                    if !rule.note.isEmpty {
                        Text(rule.note)
                            .font(.callout.weight(.medium))
                            .foregroundColor(rule.enabled ? .primary : .secondary)
                    }
                }
                Text(ProviderNaming.classicalRuleLine(for: rule))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            TargetBadge(target: rule.target, isNode: isNode)

            Button(action: onEdit) {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash").foregroundColor(.red.opacity(0.85))
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 3)
        .opacity(rule.enabled ? 1.0 : 0.65)
    }
}

struct GeneralRuleEditorSheet: View {
    @ObservedObject var store: RuleStore
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    let onSave: (GeneralRule) -> Void
    @State private var rule: GeneralRule

    init(store: RuleStore, initialRule: GeneralRule, isNew: Bool = false, onSave: @escaping (GeneralRule) -> Void) {
        self.store = store
        self.isNew = isNew
        self.onSave = onSave
        _rule = State(initialValue: initialRule)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isNew ? "新建通用规则" : "编辑通用规则")
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding()

            Divider()

            Form {
                Picker("规则类型", selection: $rule.action) {
                    ForEach(GeneralRuleCategory.allCases) { cat in
                        Section(cat.displayName) {
                            ForEach(GeneralRuleAction.allCases.filter { $0.category == cat }) { action in
                                Text(action.rawValue).tag(action)
                            }
                        }
                    }
                }

                TextField("匹配内容", text: $rule.content, prompt: Text(rule.action.placeholder))
                    .font(.system(.body, design: .monospaced))

                LabeledContent("目标策略") {
                    TargetPickerButton(
                        selection: $rule.target,
                        groups: store.availableProxyGroups,
                        nodes: store.availableNodes
                    )
                }

                if rule.action.supportsNoResolve {
                    Toggle("no-resolve（避免触发多余 DNS 解析）", isOn: $rule.noResolve)
                }

                if rule.action.supportsSrc {
                    Toggle("src（匹配源 IP）", isOn: $rule.src)
                }

                TextField("备注（可选）", text: $rule.note)
                Toggle("启用此规则", isOn: $rule.enabled)

                Section("生成规则预览（classical 格式）") {
                    Text(ProviderNaming.classicalRuleLine(for: rule))
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .foregroundColor(.accentColor)

                    let validationErrors = RuleValidator.validate(generalRule: rule)
                    if !validationErrors.isEmpty {
                        ForEach(validationErrors, id: \.self) { err in
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    onSave(rule)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!RuleValidator.validate(generalRule: rule).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 560, height: 470)
    }
}
