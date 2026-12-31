import SwiftUI
import AppKit
import FlClashRuleManagerCore

struct AppRulesView: View {
    @ObservedObject var store: RuleStore
    @State private var searchText = ""
    @State private var targetFilter = "全部"
    @State private var showAppPicker = false
    @State private var editingRule: AppRule?
    @State private var editingIsNew = false

    private var filterOptions: [String] {
        ["全部"] + store.allTargets
    }

    private var filteredRules: [AppRule] {
        store.config.appRules.filter { rule in
            let matchesTarget = (targetFilter == "全部") || (rule.target == targetFilter)
            guard matchesTarget else { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { return true }
            return rule.displayName.localizedCaseInsensitiveContains(q)
                || rule.content.localizedCaseInsensitiveContains(q)
                || rule.target.localizedCaseInsensitiveContains(q)
                || rule.note.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if filteredRules.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(filteredRules) { rule in
                        AppRuleRow(
                            rule: rule,
                            isNode: store.isNodeTarget(rule.target),
                            hasConflict: store.conflictingAppRuleIds.contains(rule.id),
                            onToggle: { store.toggleAppRule(id: rule.id) },
                            onEdit: {
                                editingIsNew = false
                                editingRule = rule
                            },
                            onDelete: { store.deleteAppRule(id: rule.id) }
                        )
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("应用规则")
        .sheet(isPresented: $showAppPicker) {
            AppPickerSheet(store: store)
        }
        .sheet(item: $editingRule) { rule in
            AppRuleEditorSheet(store: store, initialRule: rule, isNew: editingIsNew) { updated in
                store.updateAppRule(updated)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("搜索应用名、路径或备注...", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(6)
            .frame(maxWidth: 280)

            Picker("目标", selection: $targetFilter) {
                ForEach(filterOptions, id: \.self) { opt in
                    Text(opt).tag(opt)
                }
            }
            .frame(width: 170)

            Spacer()

            Button {
                editingIsNew = true
                editingRule = AppRule(
                    displayName: "",
                    matchMode: .processName,
                    content: "",
                    target: store.allTargets.first(where: { $0 == "DIRECT" }) ?? "DIRECT"
                )
            } label: {
                Label("添加命令行", systemImage: "terminal")
            }

            Button {
                store.refreshInstalledApps()
                showAppPicker = true
            } label: {
                Label("选择应用程序", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 44))
                .foregroundColor(.secondary.opacity(0.6))
            Text(store.config.appRules.isEmpty ? "还没有应用规则" : "没有匹配的规则")
                .font(.title3.weight(.medium))
            Text(store.config.appRules.isEmpty ? "点击右上角「选择应用程序」批量勾选，或从「实时连接」一键添加。" : "尝试调整搜索词或目标筛选条件。")
                .font(.callout)
                .foregroundColor(.secondary)
            if store.config.appRules.isEmpty {
                Button("选择应用程序") {
                    store.refreshInstalledApps()
                    showAppPicker = true
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AppRuleRow: View {
    let rule: AppRule
    let isNode: Bool
    let hasConflict: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { rule.enabled }, set: { _ in onToggle() }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)

            AppIconView(bundlePath: rule.appBundlePath, size: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rule.displayName.isEmpty ? rule.content : rule.displayName)
                        .font(.body.weight(.medium))
                        .foregroundColor(rule.enabled ? .primary : .secondary)
                    SmallBadge(text: rule.matchMode.shortLabel, color: .blue)
                    if !rule.subConditions.isEmpty {
                        SmallBadge(text: "复合 ×\(rule.subConditions.count)", color: .purple)
                    }
                    if hasConflict {
                        SmallBadge(text: "重复冲突", color: .orange)
                    }
                    if !rule.note.isEmpty {
                        Text(rule.note)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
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
            .help("编辑规则")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .foregroundColor(.red.opacity(0.85))
            }
            .buttonStyle(.borderless)
            .help("删除规则")
        }
        .padding(.vertical, 4)
        .opacity(rule.enabled ? 1.0 : 0.65)
    }
}

// MARK: - Multi-select App Picker Sheet

struct AppPickerSheet: View {
    @ObservedObject var store: RuleStore
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var pastedPath = ""
    @State private var selectedPaths: Set<String> = []
    @State private var matchMode: AppMatchMode = .processPathWildcard
    @State private var target: String = "DIRECT"

    private var filteredApps: [InstalledApp] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.installedApps }
        return store.installedApps.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || ($0.executableName?.localizedCaseInsensitiveContains(q) ?? false)
                || ($0.bundleIdentifier?.localizedCaseInsensitiveContains(q) ?? false)
                || $0.bundlePath.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择应用程序")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("选择文件...") {
                    pickCustomFile()
                }
                Button("选择目录...") {
                    pickCustomFolder()
                }
                Button {
                    store.refreshInstalledApps()
                } label: {
                    if store.isRefreshingApps {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.small)
                            Text("扫描中...")
                        }
                    } else {
                        Text("重新扫描")
                    }
                }
                .disabled(store.isRefreshingApps)
            }
            .padding()

            Divider()

            HStack(spacing: 8) {
                TextField("直接粘贴路径（支持 .app、目录、二进制文件或带引号路径）...", text: $pastedPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                    .onSubmit {
                        addFromPastedPath()
                    }
                Button("按路径添加") {
                    addFromPastedPath()
                }
                .disabled(AppScanner.cleanPastedPath(pastedPath).isEmpty)
            }
            .padding(.horizontal)
            .padding(.top, 10)

            HStack(spacing: 12) {
                TextField("搜索应用名、可执行文件名或 Bundle ID...", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                Picker("匹配方式", selection: $matchMode) {
                    Text("整包路径通配").tag(AppMatchMode.processPathWildcard)
                    Text("仅主进程名").tag(AppMatchMode.processName)
                    Text("主程序完整路径").tag(AppMatchMode.processPath)
                }
                .frame(width: 200)

                TargetPickerButton(
                    selection: $target,
                    groups: store.availableProxyGroups,
                    nodes: store.availableNodes
                )
            }
            .padding(.horizontal)
            .padding(.vertical, 10)

            Divider()

            List(filteredApps) { app in
                let isSelected = selectedPaths.contains(app.bundlePath)
                Button {
                    if isSelected {
                        selectedPaths.remove(app.bundlePath)
                    } else {
                        selectedPaths.insert(app.bundlePath)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                            .font(.title3)
                        AppIconView(bundlePath: app.bundlePath, size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name)
                                .font(.body.weight(.medium))
                                .foregroundColor(.primary)
                            Text("可执行文件：\(app.executableName ?? "-")  ·  \(app.bundlePath)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)

            Divider()

            HStack {
                Text("已选择 \(selectedPaths.count) 个应用")
                    .font(.callout)
                    .foregroundColor(.secondary)
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("添加到规则") {
                    commitSelection()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedPaths.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 780, height: 560)
        .onAppear {
            if !store.allTargets.contains(target) {
                target = store.allTargets.first ?? "DIRECT"
            }
        }
    }

    private func commitSelection() {
        let chosen = store.installedApps.filter { selectedPaths.contains($0.bundlePath) }
        let newRules = chosen.map { app -> AppRule in
            let content: String
            let effectiveMode: AppMatchMode
            switch matchMode {
            case .processPathWildcard:
                content = app.wildcardPath
                effectiveMode = .processPathWildcard
            case .processName:
                content = app.executableName ?? app.name
                effectiveMode = .processName
            case .processPath:
                content = app.executablePath ?? app.wildcardPath
                effectiveMode = app.executablePath != nil ? .processPath : .processPathWildcard
            default:
                content = app.wildcardPath
                effectiveMode = .processPathWildcard
            }
            return AppRule(
                displayName: app.name,
                appBundlePath: app.bundlePath,
                matchMode: effectiveMode,
                content: content,
                target: target,
                enabled: true
            )
        }
        store.addAppRules(newRules)
        store.setStatus("已添加 \(newRules.count) 条应用规则，点击「应用并热更新」生效", isError: false)
        dismiss()
    }

    private func addFromPastedPath() {
        let lines = pastedPath
            .components(separatedBy: .newlines)
            .map { AppScanner.cleanPastedPath($0) }
            .filter { !$0.isEmpty }
        let rules = lines.compactMap { AppScanner.makeRuleFromPath($0, preferredMode: nil, target: target) }
        guard !rules.isEmpty else { return }
        store.addAppRules(rules)
        store.setStatus("已按路径添加 \(rules.count) 条应用规则，点击「应用并热更新」生效", isError: false)
        dismiss()
    }

    private func pickCustomFile() {
        let panel = NSOpenPanel()
        panel.title = "选择应用程序或可执行文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }

        let rules = panel.urls.compactMap {
            AppScanner.makeRuleFromPath($0.path, preferredMode: nil, target: target)
        }
        if !rules.isEmpty {
            store.addAppRules(rules)
            store.setStatus("已添加 \(rules.count) 条应用规则，点击「应用并热更新」生效", isError: false)
            dismiss()
        }
    }

    private func pickCustomFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择应用所在目录（将生成该目录通配规则）"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }

        let rules = panel.urls.compactMap {
            AppScanner.makeRuleFromPath($0.path + "/", preferredMode: .processPathWildcard, target: target)
        }
        if !rules.isEmpty {
            store.addAppRules(rules)
            store.setStatus("已按目录添加 \(rules.count) 条应用规则，点击「应用并热更新」生效", isError: false)
            dismiss()
        }
    }
}

// MARK: - Single App Rule Editor Sheet

struct AppRuleEditorSheet: View {
    @ObservedObject var store: RuleStore
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    let onSave: (AppRule) -> Void

    @State private var rule: AppRule

    init(
        store: RuleStore,
        initialRule: AppRule,
        isNew: Bool = true,
        onSave: @escaping (AppRule) -> Void
    ) {
        self.store = store
        self.isNew = isNew
        self.onSave = onSave
        _rule = State(initialValue: initialRule)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                AppIconView(bundlePath: rule.appBundlePath, size: 28)
                Text(isNew ? "新建应用规则" : "编辑应用规则")
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding()

            Divider()

            Form {
                Section("基础信息") {
                    TextField("显示名称", text: $rule.displayName, prompt: Text("例如：Telegram 或 curl"))
                    Picker("匹配方式", selection: $rule.matchMode) {
                        ForEach(AppMatchMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    TextField("匹配值", text: $rule.content, prompt: Text("/Applications/App.app/* 或 进程名（支持直接粘贴带引号路径）"))
                        .font(.system(.body, design: .monospaced))
                    HStack(spacing: 8) {
                        Button("选文件...") {
                            pickIntoRuleField(chooseDirectory: false)
                        }
                        .controlSize(.small)
                        Button("选目录...") {
                            pickIntoRuleField(chooseDirectory: true)
                        }
                        .controlSize(.small)
                        Text("也可直接粘贴 Finder / 终端复制的路径")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    LabeledContent("目标策略") {
                        TargetPickerButton(
                            selection: $rule.target,
                            groups: store.availableProxyGroups,
                            nodes: store.availableNodes
                        )
                    }
                    TextField("备注（可选）", text: $rule.note)
                    Toggle("启用此规则", isOn: $rule.enabled)
                }

                Section {
                    if rule.subConditions.isEmpty {
                        Text("未添加附加条件（匹配该应用的全部流量）")
                            .font(.callout)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach($rule.subConditions) { $cond in
                            HStack(spacing: 8) {
                                Picker("", selection: $cond.negated) {
                                    Text("符合").tag(false)
                                    Text("排除").tag(true)
                                }
                                .labelsHidden()
                                .frame(width: 70)

                                Picker("", selection: $cond.kind) {
                                    ForEach(SubConditionKind.allCases) { kind in
                                        Text(kind.displayName).tag(kind)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 115)

                                TextField(cond.kind.placeholder, text: $cond.value)
                                    .font(.system(.body, design: .monospaced))

                                if cond.kind.supportsNoResolve {
                                    Toggle("no-resolve", isOn: $cond.noResolve)
                                        .font(.caption)
                                }

                                Button {
                                    rule.subConditions.removeAll { $0.id == cond.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundColor(.red.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Button {
                        rule.subConditions.append(AppSubCondition(kind: .domainSuffix, value: ""))
                    } label: {
                        Label("叠加细分条件（AND / NOT）", systemImage: "plus.circle")
                    }
                } header: {
                    Text("单应用细分条件（可选）")
                }

                Section("生成规则预览（classical 格式）") {
                    Text(ProviderNaming.classicalRuleLine(for: rule))
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .foregroundColor(.accentColor)

                    let validationErrors = RuleValidator.validate(appRule: rule)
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
                    let cleaned = AppScanner.cleanPastedPath(rule.content)
                    rule.content = cleaned
                    if rule.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        rule.displayName = cleaned
                    }
                    onSave(rule)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!RuleValidator.validate(appRule: {
                    var copy = rule
                    copy.content = AppScanner.cleanPastedPath(copy.content)
                    return copy
                }()).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 640, height: 590)
    }

    private func pickIntoRuleField(chooseDirectory: Bool) {
        let panel = NSOpenPanel()
        panel.title = chooseDirectory ? "选择应用所在目录" : "选择应用程序或可执行文件"
        panel.canChooseFiles = !chooseDirectory
        panel.canChooseDirectories = chooseDirectory
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let raw = chooseDirectory ? url.path + "/" : url.path
        if let inferred = AppScanner.makeRuleFromPath(raw, preferredMode: nil, target: rule.target) {
            rule.content = inferred.content
            rule.matchMode = inferred.matchMode
            rule.appBundlePath = inferred.appBundlePath
            if rule.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                rule.displayName = inferred.displayName
            }
        }
    }
}
