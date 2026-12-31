import Foundation

public enum AppScanner {
    public static func defaultSearchDirectories() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true)
        ]
    }

    public static func scanInstalledApps(in directories: [URL] = defaultSearchDirectories()) -> [InstalledApp] {
        let fm = FileManager.default
        var resultsByPath: [String: InstalledApp] = [:]

        for dir in directories where fm.fileExists(atPath: dir.path) {
            guard let topLevel = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in topLevel {
                if item.pathExtension.lowercased() == "app" {
                    if let app = inspectAppBundle(at: item) {
                        resultsByPath[app.bundlePath] = app
                    }
                } else if item.lastPathComponent == "Utilities" || item.hasDirectoryPath {
                    // Shallow 1-level scan for folders like /Applications/Utilities or /System/Applications/Utilities
                    guard let children = try? fm.contentsOfDirectory(
                        at: item,
                        includingPropertiesForKeys: [.isDirectoryKey],
                        options: [.skipsHiddenFiles]
                    ) else { continue }
                    for child in children where child.pathExtension.lowercased() == "app" {
                        if let app = inspectAppBundle(at: child) {
                            resultsByPath[app.bundlePath] = app
                        }
                    }
                }
            }
        }

        return resultsByPath.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public static func inspectAppBundle(at url: URL) -> InstalledApp? {
        let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
        let path = resolvedURL.path
        guard path.lowercased().hasSuffix(".app") else { return nil }
        let bundle = Bundle(url: resolvedURL)
        let info = bundle?.infoDictionary

        let displayName = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? resolvedURL.deletingPathExtension().lastPathComponent
        let bundleId = bundle?.bundleIdentifier
        let executableName = (info?["CFBundleExecutable"] as? String)
            ?? bundle?.executableURL?.lastPathComponent
        let executablePath = bundle?.executableURL?.resolvingSymlinksInPath().standardizedFileURL.path

        return InstalledApp(
            name: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? resolvedURL.deletingPathExtension().lastPathComponent
                : displayName,
            bundlePath: path,
            bundleIdentifier: bundleId,
            executableName: executableName,
            executablePath: executablePath
        )
    }

    /// Cleans a pasted file/folder path by trimming whitespace and stripping surrounding quotes
    /// or shell-escaped spaces (e.g. Finder/Terminal copy-paste).
    public static func cleanPastedPath(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var strippedQuote = false
        while s.count >= 2 {
            if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                strippedQuote = true
                continue
            }
            break
        }
        if !strippedQuote {
            s = s.replacingOccurrences(of: "\\ ", with: " ")
        }
        return s
    }

    /// Builds an `AppRule` from a manually selected or pasted `.app` bundle, directory, binary,
    /// or explicit wildcard pattern.
    public static func makeRuleFromPath(
        _ rawPath: String,
        preferredMode: AppMatchMode? = nil,
        target: String
    ) -> AppRule? {
        let cleaned = cleanPastedPath(rawPath)
        guard !cleaned.isEmpty else { return nil }

        // 1. Explicit wildcard pattern
        if cleaned.contains("*") || cleaned.contains("?") {
            let parts = cleaned
                .split(whereSeparator: { $0 == "/" || $0 == "\\" })
                .map(String.init)
                .filter { !$0.isEmpty && !$0.contains("*") && !$0.contains("?") }
            let name = parts.last.map {
                $0.lowercased().hasSuffix(".app") ? String($0.dropLast(4)) : $0
            } ?? cleaned
            return AppRule(
                displayName: name,
                appBundlePath: extractAppBundleRoot(from: cleaned),
                matchMode: .processPathWildcard,
                content: cleaned,
                target: target
            )
        }

        let fm = FileManager.default
        let isWindowsStyle = cleaned.contains("\\") || (
            cleaned.count >= 2
                && cleaned[cleaned.index(cleaned.startIndex, offsetBy: 1)] == ":"
                && cleaned.first!.isLetter
        )
        let sep = isWindowsStyle ? "\\" : "/"

        let resolved: String
        if !isWindowsStyle && fm.fileExists(atPath: cleaned) {
            resolved = URL(fileURLWithPath: cleaned).resolvingSymlinksInPath().standardizedFileURL.path
        } else {
            resolved = cleaned
        }

        let trimmed = resolved.replacingOccurrences(of: "[/\\\\]+$", with: "", options: .regularExpression)

        // 2. macOS `.app` bundle
        if trimmed.lowercased().hasSuffix(".app") {
            let url = URL(fileURLWithPath: trimmed)
            if !isWindowsStyle, let app = inspectAppBundle(at: url) {
                return AppRule(
                    displayName: app.name,
                    appBundlePath: app.bundlePath,
                    matchMode: .processPathWildcard,
                    content: app.wildcardPath,
                    target: target
                )
            }
            let base = (trimmed as NSString).lastPathComponent
            let name = base.lowercased().hasSuffix(".app") ? String(base.dropLast(4)) : base
            return AppRule(
                displayName: name,
                appBundlePath: trimmed,
                matchMode: .processPathWildcard,
                content: "\(trimmed)/*",
                target: target
            )
        }

        // 3. Directory on disk or path with trailing slash
        var isDirObj: ObjCBool = false
        let existsAsDir = !isWindowsStyle && fm.fileExists(atPath: resolved, isDirectory: &isDirObj) && isDirObj.boolValue
        let hasTrailingSlash = resolved.hasSuffix("/") || resolved.hasSuffix("\\")
        if existsAsDir || hasTrailingSlash {
            let base = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? trimmed
            return AppRule(
                displayName: base,
                appBundlePath: trimmed,
                matchMode: .processPathWildcard,
                content: "\(trimmed)\(sep)*",
                target: target
            )
        }

        // 4. Executable / file path
        let base = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? trimmed
        let display = base.lowercased().hasSuffix(".exe") ? String(base.dropLast(4)) : base
        let bundleRoot = isWindowsStyle ? nil : extractAppBundleRoot(from: resolved)

        switch preferredMode {
        case .processName:
            return AppRule(
                displayName: display,
                appBundlePath: bundleRoot,
                matchMode: .processName,
                content: base,
                target: target
            )
        case .processPathWildcard:
            let parentParts = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
            guard parentParts.count > 1 else {
                return AppRule(
                    displayName: display,
                    appBundlePath: bundleRoot,
                    matchMode: .processName,
                    content: base,
                    target: target
                )
            }
            let prefix = resolved.hasPrefix("/") ? "/" : ""
            let parent = prefix + parentParts.dropLast().joined(separator: sep)
            return AppRule(
                displayName: display,
                appBundlePath: bundleRoot ?? parent,
                matchMode: .processPathWildcard,
                content: "\(parent)\(sep)*",
                target: target
            )
        default:
            return AppRule(
                displayName: display,
                appBundlePath: bundleRoot,
                matchMode: .processPath,
                content: resolved,
                target: target
            )
        }
    }

    /// Extracts the outermost `.app` bundle path from an executable or nested Helper path.
    /// Example: `/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/Contents/MacOS/Foo Helper`
    /// -> `/Applications/Foo.app`
    public static func extractAppBundleRoot(from executablePath: String) -> String? {
        let trimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let components = (trimmed as NSString).pathComponents
        var built: [String] = []
        for component in components {
            built.append(component)
            if component.lowercased().hasSuffix(".app") {
                return NSString.path(withComponents: built)
            }
        }
        return nil
    }
}
