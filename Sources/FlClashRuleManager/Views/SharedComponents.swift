import SwiftUI
import AppKit
import FlClashRuleManagerCore

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]
    private var order: [String] = []
    private let maxEntries = 200

    func icon(for path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        if let cached = cache[path] {
            return cached
        }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 32, height: 32)
        if order.count >= maxEntries, let oldest = order.first {
            order.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        cache[path] = img
        order.append(path)
        return img
    }
}

struct AppIconView: View {
    let bundlePath: String?
    let size: CGFloat

    var body: some View {
        if let image = AppIconCache.shared.icon(for: bundlePath) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22)
                    .fill(Color.secondary.opacity(0.15))
                Image(systemName: "terminal")
                    .font(.system(size: size * 0.48))
                    .foregroundColor(.secondary)
            }
            .frame(width: size, height: size)
        }
    }
}

enum TargetStyle {
    static func color(for target: String, isNode: Bool = false) -> Color {
        switch target.uppercased() {
        case "DIRECT": return .green
        case "REJECT": return .orange
        case "REJECT-DROP": return .red
        default: return isNode ? .teal : .accentColor
        }
    }
}

struct TargetBadge: View {
    let target: String
    var isNode: Bool = false

    var body: some View {
        let tint = TargetStyle.color(for: target, isNode: isNode)
        HStack(spacing: 3) {
            if isNode {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 9))
            }
            Text(target)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundColor(tint)
        .background(tint.opacity(0.14))
        .clipShape(Capsule())
    }
}

struct SmallBadge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundColor(color)
            .background(color.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// Searchable popover picker supporting built-in actions, proxy groups, and individual subscription nodes.
struct TargetPickerButton: View {
    @Binding var selection: String
    let groups: [String]
    let nodes: [String]

    @State private var isPresented = false
    @State private var searchText = ""

    private let builtIns = PersistedConfig.defaultBuiltInTargets

    private var isSelectedNode: Bool {
        !builtIns.contains(selection.uppercased()) && !groups.contains(selection) && nodes.contains(selection)
    }

    private func matches(_ text: String) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        return text.localizedCaseInsensitiveContains(q)
    }

    var body: some View {
        Button {
            searchText = ""
            isPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                TargetBadge(target: selection.isEmpty ? "DIRECT" : selection, isNode: isSelectedNode)
                    .frame(maxWidth: 220, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("搜索策略组或具体节点...", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(NSColor.controlBackgroundColor))

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        let filteredBuiltIns = builtIns.filter(matches)
                        if !filteredBuiltIns.isEmpty {
                            sectionHeader("内置策略")
                            ForEach(filteredBuiltIns, id: \.self) { item in
                                pickerRow(item, isNode: false)
                            }
                        }

                        let filteredGroups = groups.filter(matches)
                        if !filteredGroups.isEmpty {
                            sectionHeader("策略组（\(filteredGroups.count)）")
                            ForEach(filteredGroups, id: \.self) { item in
                                pickerRow(item, isNode: false)
                            }
                        }

                        let filteredNodes = nodes.filter(matches)
                        if !filteredNodes.isEmpty {
                            sectionHeader("订阅具体节点（\(filteredNodes.count)）")
                            ForEach(filteredNodes, id: \.self) { item in
                                pickerRow(item, isNode: true)
                            }
                        }

                        if filteredBuiltIns.isEmpty && filteredGroups.isEmpty && filteredNodes.isEmpty {
                            Text("没有匹配的策略组或节点")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding()
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(6)
                }
            }
            .frame(width: 340, height: 380)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func pickerRow(_ item: String, isNode: Bool) -> some View {
        let isCurrent = (selection == item)
        return Button {
            selection = item
            isPresented = false
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(TargetStyle.color(for: item, isNode: isNode))
                    .frame(width: 7, height: 7)
                Text(item)
                    .font(.callout)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isCurrent ? Color.accentColor.opacity(0.12) : Color.clear)
            .cornerRadius(5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
