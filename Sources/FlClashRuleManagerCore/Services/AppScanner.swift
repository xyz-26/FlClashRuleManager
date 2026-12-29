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
