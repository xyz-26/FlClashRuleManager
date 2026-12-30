import Foundation
import AppKit
import Security
import Darwin

public enum FlClashAutoBinderError: LocalizedError {
    case flClashDirectoryMissing(String)
    case databaseMissing(String)
    case sqliteFailed(String)
    case integrityCheckFailed(String)
    case flClashAppMissing
    case flClashStillRunning
    case unsupportedSchema(String)
    case invalidPreferencesFormat(String)

    public var errorDescription: String? {
        switch self {
        case .flClashDirectoryMissing(let path):
            return "未找到 FlClash 数据目录：\(path)"
        case .databaseMissing(let path):
            return "未找到 FlClash 数据库：\(path)"
        case .sqliteFailed(let message):
            return "更新 FlClash 数据库失败（已自动回滚）：\(message)"
        case .integrityCheckFailed(let result):
            return "数据库完整性校验失败（已自动回滚）：\(result)"
        case .flClashAppMissing:
            return "未找到 FlClash.app（已检查 Spotlight 与常用应用程序目录）"
        case .flClashStillRunning:
            return "FlClash 进程尚未完全退出，为避免损坏数据库已中止操作，请手动退出 FlClash 后重试"
        case .unsupportedSchema(let detail):
            return "当前 FlClash 数据库结构不受自动绑定支持（\(detail)），请改用手动复制脚本"
        case .invalidPreferencesFormat(let detail):
            return "FlClash 偏好配置格式无法解析：\(detail)"
        }
    }
}

public struct FlClashControllerSettings: Sendable, Equatable {
    public let controllerURL: String
    public let secret: String
    public let wasModified: Bool

    public init(
        controllerURL: String,
        secret: String,
        wasModified: Bool
    ) {
        self.controllerURL = controllerURL
        self.secret = secret
        self.wasModified = wasModified
    }
}

public struct AutoBindResult: Sendable {
    public let backupPath: String
    public let plistBackupPath: String?
    public let scriptPath: String
    public let boundProfileCount: Int
    public let controllerURL: String
    public let secret: String
    public let controllerWasAutoConfigured: Bool
    public let flClashAppURL: URL
    public let previousPIDs: Set<pid_t>
}

public struct UnbindResult: Sendable {
    public let backupPath: String
    public let unboundProfileCount: Int
    public let flClashAppURL: URL
    public let previousPIDs: Set<pid_t>
}

public enum FlClashAutoBinder {
    public static let scriptId: Int64 = 900_001_000_001
    public static let scriptLabel = "FlClashRuleManager"
    public static let flClashBundleId = "com.follow.clash"
    public static let flClashPrefsDomain = "com.follow.clash"
    public static let flutterConfigKey = "flutter.config"
    public static let defaultControllerBind = "127.0.0.1:9090"

    public static var flClashDataDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("com.follow.clash", isDirectory: true)
    }

    public static var flClashPrefsPlistURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Preferences/\(flClashPrefsDomain).plist")
    }

    public static var configYAMLURL: URL {
        flClashDataDirectory.appendingPathComponent("config.yaml")
    }

    /// Dynamically locates FlClash.app via LaunchServices, falling back to common install locations.
    public static func locateFlClashAppURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: flClashBundleId),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            URL(fileURLWithPath: "/Applications/FlClash.app"),
            home.appendingPathComponent("Applications/FlClash.app")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Controller Settings Discovery & Provisioning

    /// Converts a raw Clash `external-controller` string into a normalized HTTP URL.
    public static func normalizeControllerURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if trimmed.hasPrefix(":") {
            return "http://127.0.0.1\(trimmed)"
        }
        if trimmed.hasPrefix("0.0.0.0:") {
            let port = trimmed.dropFirst("0.0.0.0:".count)
            return "http://127.0.0.1:\(port)"
        }
        if trimmed.hasPrefix("[::]:") {
            let port = trimmed.dropFirst("[::]:".count)
            return "http://127.0.0.1:\(port)"
        }
        return "http://\(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    /// Generates a random 32-character alphanumeric secret using `SecRandomCopyBytes`.
    public static func generateSecret(length: Int = 32) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var bytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        if status == errSecSuccess {
            return String(bytes.map { alphabet[Int($0) % alphabet.count] })
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    /// Read-only inspection of FlClash's current `external-controller` and `secret` in `com.follow.clash` prefs.
    public static func readFlClashControllerSettings() -> FlClashControllerSettings? {
        let domain = flClashPrefsDomain as CFString
        CFPreferencesAppSynchronize(domain)
        guard let raw = CFPreferencesCopyAppValue(flutterConfigKey as CFString, domain) as? String,
              let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let patch = root["patchClashConfig"] as? [String: Any] else {
            return nil
        }
        let rawController = (patch["external-controller"] as? String) ?? ""
        let rawSecret = (patch["secret"] as? String) ?? ""
        let normalizedURL = normalizeControllerURL(rawController)
        guard !normalizedURL.isEmpty else { return nil }
        return FlClashControllerSettings(
            controllerURL: normalizedURL,
            secret: rawSecret.trimmingCharacters(in: .whitespacesAndNewlines),
            wasModified: false
        )
    }

    /// Pure helper that ensures `patchClashConfig.external-controller` and `patchClashConfig.secret`
    /// are populated while leaving any existing non-empty values completely untouched.
    public static func patchFlutterConfigJSON(
        _ rawJSON: String,
        defaultController: String = defaultControllerBind,
        secretGenerator: () -> String = { generateSecret() }
    ) throws -> (updatedJSON: String, settings: FlClashControllerSettings) {
        guard let data = rawJSON.data(using: .utf8),
              var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FlClashAutoBinderError.invalidPreferencesFormat("flutter.config 不是有效 JSON 对象")
        }

        var patch = (root["patchClashConfig"] as? [String: Any]) ?? [:]
        var controllerModified = false

        var controller = ((patch["external-controller"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if controller.isEmpty {
            controller = defaultController
            patch["external-controller"] = controller
            controllerModified = true
        }

        var secret = ((patch["secret"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if secret.isEmpty {
            secret = secretGenerator()
            patch["secret"] = secret
            controllerModified = true
        }

        root["patchClashConfig"] = patch

        let updatedJSON: String
        if controllerModified {
            let encoded = try JSONSerialization.data(withJSONObject: root, options: [])
            guard let str = String(data: encoded, encoding: .utf8) else {
                throw FlClashAutoBinderError.invalidPreferencesFormat("无法重新编码 flutter.config")
            }
            updatedJSON = str
        } else {
            updatedJSON = rawJSON
        }

        let settings = FlClashControllerSettings(
            controllerURL: normalizeControllerURL(controller),
            secret: secret,
            wasModified: controllerModified
        )
        return (updatedJSON, settings)
    }

    private static func ensureFlClashControllerEnabled() throws -> FlClashControllerSettings {
        let domain = flClashPrefsDomain as CFString
        let key = flutterConfigKey as CFString
        CFPreferencesAppSynchronize(domain)
        guard let raw = CFPreferencesCopyAppValue(key, domain) as? String else {
            throw FlClashAutoBinderError.invalidPreferencesFormat("未找到 flutter.config，请先打开一次 FlClash")
        }
        let (updatedJSON, settings) = try patchFlutterConfigJSON(raw)
        if settings.wasModified {
            CFPreferencesSetAppValue(key, updatedJSON as CFString, domain)
            let synced = CFPreferencesAppSynchronize(domain)
            guard synced else {
                throw FlClashAutoBinderError.invalidPreferencesFormat("写入 com.follow.clash 偏好设置失败")
            }
        }
        return settings
    }

    // MARK: - Resolved `rule-providers` Paths

    public static func resolvedFrmProviderPaths(configYAMLURL: URL = configYAMLURL) -> [String: String] {
        guard let content = try? String(contentsOf: configYAMLURL, encoding: .utf8) else {
            return [:]
        }
        return parseFrmProviderPaths(fromYAML: content)
    }

    public static func parseFrmProviderPaths(fromYAML content: String) -> [String: String] {
        var result: [String: String] = [:]
        var inRuleProviders = false
        var currentProviderId: String?

        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).replacingOccurrences(of: "\r", with: "")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            if leadingSpaces == 0 {
                inRuleProviders = (trimmed == "rule-providers:")
                currentProviderId = nil
                continue
            }

            guard inRuleProviders else { continue }

            if leadingSpaces == 2, trimmed.hasSuffix(":") {
                let key = unquoteYAML(String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces))
                currentProviderId = key.hasPrefix("frm-") ? key : nil
                continue
            }

            if leadingSpaces >= 4, let providerId = currentProviderId, trimmed.hasPrefix("path:") {
                let rawValue = String(trimmed.dropFirst("path:".count)).trimmingCharacters(in: .whitespaces)
                let cleaned = unquoteYAML(rawValue)
                if !cleaned.isEmpty {
                    result[providerId] = cleaned
                }
            }
        }

        return result
    }

    private static func unquoteYAML(_ value: String) -> String {
        if value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"") {
            let inner = String(value.dropFirst().dropLast())
            return inner
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if value.count >= 2 && value.hasPrefix("'") && value.hasSuffix("'") {
            let inner = String(value.dropFirst().dropLast())
            return inner.replacingOccurrences(of: "''", with: "'")
        }
        return value
    }

    // MARK: - Schema Probing

    private static func tableColumns(databasePath: String, table: String) throws -> Set<String> {
        let output = try runSQLite(databasePath: databasePath, sql: "PRAGMA table_info(\(table));")
        var columns: Set<String> = []
        for raw in output.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: "|", omittingEmptySubsequences: false)
            if parts.count >= 2 {
                columns.insert(String(parts[1]))
            }
        }
        return columns
    }

    public static func profilesTableColumns(databasePath: String) throws -> Set<String> {
        try tableColumns(databasePath: databasePath, table: "profiles")
    }

    public static func scriptsTableColumns(databasePath: String) throws -> Set<String> {
        try tableColumns(databasePath: databasePath, table: "scripts")
    }

    private static func restoreDatabase(from backupURL: URL, to dbURL: URL) {
        let fm = FileManager.default
        let tempRestore = dbURL.deletingLastPathComponent().appendingPathComponent(".database.sqlite.restore.tmp")
        try? fm.removeItem(at: tempRestore)
        do {
            try fm.copyItem(at: backupURL, to: tempRestore)
            try? fm.removeItem(at: dbURL)
            try fm.moveItem(at: tempRestore, to: dbURL)
        } catch {
            try? fm.removeItem(at: tempRestore)
        }
    }

    // MARK: - One-Click Auto Bind

    public static func bindBridgeScript(
        bridgeScriptContent: String,
        relaunchAfterModify: Bool = true
    ) throws -> AutoBindResult {
        let fm = FileManager.default
        let flDir = flClashDataDirectory
        let dbURL = flDir.appendingPathComponent("database.sqlite")
        let scriptsDir = flDir.appendingPathComponent("scripts", isDirectory: true)
        let scriptURL = scriptsDir.appendingPathComponent("\(scriptId).js")

        guard fm.fileExists(atPath: flDir.path) else {
            throw FlClashAutoBinderError.flClashDirectoryMissing(flDir.path)
        }
        guard fm.fileExists(atPath: dbURL.path) else {
            throw FlClashAutoBinderError.databaseMissing(dbURL.path)
        }
        guard let flClashAppURL = locateFlClashAppURL() else {
            throw FlClashAutoBinderError.flClashAppMissing
        }

        // Probe schema BEFORE quitting FlClash so unsupported versions fail fast with zero disruption.
        let profileCols = try profilesTableColumns(databasePath: dbURL.path)
        guard profileCols.contains("script_id") else {
            throw FlClashAutoBinderError.unsupportedSchema("profiles 表缺少 script_id 列")
        }
        let hasExtendType = profileCols.contains("extend_type")
        let hasTrustInbounds = profileCols.contains("trust_inbounds")

        let requiredScriptCols: Set<String> = ["id", "label", "last_update_time", "url", "order"]
        let scriptCols = try scriptsTableColumns(databasePath: dbURL.path)
        let missingScriptCols = requiredScriptCols.subtracting(scriptCols)
        guard missingScriptCols.isEmpty else {
            throw FlClashAutoBinderError.unsupportedSchema(
                "scripts 表缺少必需列：\(missingScriptCols.sorted().joined(separator: ", "))"
            )
        }

        let oldPIDs = currentFlClashPIDs()
        let wasRunning = !oldPIDs.isEmpty || isFlClashCoreRunning()
        try quitFlClashStrictly()

        // Timestamped backups before modifying database.sqlite or preferences.
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let backupURL = flDir.appendingPathComponent("database.sqlite.bak.\(stamp)")
        try fm.copyItem(at: dbURL, to: backupURL)

        var plistBackupPath: String?
        if fm.fileExists(atPath: flClashPrefsPlistURL.path) {
            let plistBak = flDir.appendingPathComponent("com.follow.clash.plist.bak.\(stamp)")
            try? fm.copyItem(at: flClashPrefsPlistURL, to: plistBak)
            plistBackupPath = plistBak.path
        }

        let domain = flClashPrefsDomain as CFString
        CFPreferencesAppSynchronize(domain)
        let originalPrefsRaw = CFPreferencesCopyAppValue(flutterConfigKey as CFString, domain) as? String

        do {
            let controllerSettings = try ensureFlClashControllerEnabled()

            try fm.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
            try bridgeScriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)

            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            var setAssignments: [String] = ["script_id = \(scriptId)"]
            if hasExtendType {
                setAssignments.insert("extend_type = 'script'", at: 0)
            }
            if hasTrustInbounds {
                setAssignments.append("trust_inbounds = 1")
            }
            let updateSQL = "UPDATE profiles SET \(setAssignments.joined(separator: ", ")) WHERE script_id IS NULL OR script_id = \(scriptId);"

            let sql = """
            BEGIN TRANSACTION;
            INSERT OR REPLACE INTO scripts (id, label, last_update_time, url, "order")
            VALUES (\(scriptId), '\(scriptLabel)', \(nowMs), NULL, 0);
            \(updateSQL)
            COMMIT;
            SELECT COUNT(*) FROM profiles WHERE script_id = \(scriptId);
            """
            let output = try runSQLite(databasePath: dbURL.path, sql: sql)
            let boundCount = output
                .split(whereSeparator: \.isNewline)
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                .last ?? 0

            let integrity = try runSQLite(databasePath: dbURL.path, sql: "PRAGMA integrity_check;")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard integrity.lowercased() == "ok" else {
                throw FlClashAutoBinderError.integrityCheckFailed(integrity)
            }

            if relaunchAfterModify {
                relaunchFlClash(appURL: flClashAppURL)
            }

            return AutoBindResult(
                backupPath: backupURL.path,
                plistBackupPath: plistBackupPath,
                scriptPath: scriptURL.path,
                boundProfileCount: boundCount,
                controllerURL: controllerSettings.controllerURL,
                secret: controllerSettings.secret,
                controllerWasAutoConfigured: controllerSettings.wasModified,
                flClashAppURL: flClashAppURL,
                previousPIDs: oldPIDs
            )
        } catch {
            // Auto-rollback DB and prefs on any failure.
            restoreDatabase(from: backupURL, to: dbURL)
            if let originalPrefsRaw {
                CFPreferencesSetAppValue(flutterConfigKey as CFString, originalPrefsRaw as CFString, domain)
                CFPreferencesAppSynchronize(domain)
            }
            if wasRunning {
                relaunchFlClash(appURL: flClashAppURL)
            }
            throw error
        }
    }

    // MARK: - One-Click Unbind (Symmetrical Cleanup)

    public static func unbindFromFlClash(relaunchAfterModify: Bool = true) throws -> UnbindResult {
        let fm = FileManager.default
        let flDir = flClashDataDirectory
        let dbURL = flDir.appendingPathComponent("database.sqlite")
        let scriptURL = flDir.appendingPathComponent("scripts/\(scriptId).js")

        guard fm.fileExists(atPath: dbURL.path) else {
            throw FlClashAutoBinderError.databaseMissing(dbURL.path)
        }
        guard let flClashAppURL = locateFlClashAppURL() else {
            throw FlClashAutoBinderError.flClashAppMissing
        }

        let profileCols = try profilesTableColumns(databasePath: dbURL.path)
        guard profileCols.contains("script_id") else {
            throw FlClashAutoBinderError.unsupportedSchema("profiles 表缺少 script_id 列")
        }
        let hasExtendType = profileCols.contains("extend_type")

        let scriptCols = try scriptsTableColumns(databasePath: dbURL.path)
        guard scriptCols.contains("id") else {
            throw FlClashAutoBinderError.unsupportedSchema("scripts 表缺少 id 列")
        }

        let oldPIDs = currentFlClashPIDs()
        let wasRunning = !oldPIDs.isEmpty || isFlClashCoreRunning()
        try quitFlClashStrictly()

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backupURL = flDir.appendingPathComponent("database.sqlite.bak.unbind-\(formatter.string(from: Date()))")
        try fm.copyItem(at: dbURL, to: backupURL)

        do {
            let countOut = try runSQLite(databasePath: dbURL.path, sql: "SELECT COUNT(*) FROM profiles WHERE script_id = \(scriptId);")
            let unboundCount = countOut
                .split(whereSeparator: \.isNewline)
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                .last ?? 0

            let updateSQL = hasExtendType
                ? "UPDATE profiles SET extend_type = 'standard', script_id = NULL WHERE script_id = \(scriptId);"
                : "UPDATE profiles SET script_id = NULL WHERE script_id = \(scriptId);"

            let sql = """
            BEGIN TRANSACTION;
            \(updateSQL)
            DELETE FROM scripts WHERE id = \(scriptId);
            COMMIT;
            """
            _ = try runSQLite(databasePath: dbURL.path, sql: sql)

            let integrity = try runSQLite(databasePath: dbURL.path, sql: "PRAGMA integrity_check;")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard integrity.lowercased() == "ok" else {
                throw FlClashAutoBinderError.integrityCheckFailed(integrity)
            }

            try? fm.removeItem(at: scriptURL)
            if relaunchAfterModify {
                relaunchFlClash(appURL: flClashAppURL)
            }

            return UnbindResult(
                backupPath: backupURL.path,
                unboundProfileCount: unboundCount,
                flClashAppURL: flClashAppURL,
                previousPIDs: oldPIDs
            )
        } catch {
            restoreDatabase(from: backupURL, to: dbURL)
            if wasRunning {
                relaunchFlClash(appURL: flClashAppURL)
            }
            throw error
        }
    }

    // MARK: - Process Helpers (Deadlock-Free Pipe Draining)

    @MainActor
    public static func launchFlClashInForeground(
        appURL: URL,
        excludingPIDs: Set<pid_t> = []
    ) async -> Bool {
        // Give LaunchServices a moment to finish tearing down the previous instance.
        try? await Task.sleep(nanoseconds: 600_000_000)

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false

        do {
            let app = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            if !excludingPIDs.contains(app.processIdentifier) {
                app.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
                try? await Task.sleep(nanoseconds: 300_000_000)
                if currentFlClashPIDs().contains(app.processIdentifier) {
                    return true
                }
            }
        } catch {
            // Fall through to `/usr/bin/open` fallbacks below.
        }

        if let pid = await waitForNewFlClashPID(excludingPIDs: excludingPIDs, maxAttempts: 7, intervalNs: 300_000_000) {
            NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return true
        }

        // Fallback 1: standard `open -a`
        _ = runProcess(executable: "/usr/bin/open", arguments: ["-a", appURL.path])
        if let pid = await waitForNewFlClashPID(excludingPIDs: excludingPIDs, maxAttempts: 7, intervalNs: 300_000_000) {
            NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return true
        }

        // Fallback 2: force a fresh instance `open -n -a`
        _ = runProcess(executable: "/usr/bin/open", arguments: ["-n", "-a", appURL.path])
        if let pid = await waitForNewFlClashPID(excludingPIDs: excludingPIDs, maxAttempts: 7, intervalNs: 300_000_000) {
            NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return true
        }

        return false
    }

    private static func waitForNewFlClashPID(
        excludingPIDs: Set<pid_t>,
        maxAttempts: Int,
        intervalNs: UInt64
    ) async -> pid_t? {
        for _ in 0..<maxAttempts {
            let pids = currentFlClashPIDs().subtracting(excludingPIDs)
            if let pid = pids.first {
                return pid
            }
            try? await Task.sleep(nanoseconds: intervalNs)
        }
        return nil
    }

    private static func currentFlClashPIDs() -> Set<pid_t> {
        let res = runProcess(executable: "/usr/bin/pgrep", arguments: ["-u", String(getuid()), "-x", "FlClash"])
        guard res.status == 0 else { return [] }
        let pids = res.stdout
            .split(whereSeparator: \.isNewline)
            .compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
        return Set(pids)
    }

    private static func relaunchFlClash(appURL: URL) {
        Thread.sleep(forTimeInterval: 0.6)
        let first = runProcess(executable: "/usr/bin/open", arguments: ["-a", appURL.path])
        if first.status == 0 {
            for _ in 0..<5 {
                if isFlClashRunning() { return }
                Thread.sleep(forTimeInterval: 0.3)
            }
        }
        _ = runProcess(executable: "/usr/bin/open", arguments: ["-n", "-a", appURL.path])
    }

    private static func quitFlClashStrictly() throws {
        NSRunningApplication.runningApplications(withBundleIdentifier: flClashBundleId).forEach {
            $0.terminate()
        }
        for _ in 0..<12 {
            if !isFlClashRunning() && !isFlClashCoreRunning() { return }
            Thread.sleep(forTimeInterval: 0.4)
        }
        if isFlClashRunning() {
            NSRunningApplication.runningApplications(withBundleIdentifier: flClashBundleId).forEach {
                $0.forceTerminate()
            }
            if isFlClashRunning() {
                _ = runProcess(executable: "/usr/bin/killall", arguments: ["-u", String(getuid()), "FlClash"])
            }
        }
        for _ in 0..<10 {
            if !isFlClashRunning() && !isFlClashCoreRunning() { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
        if isFlClashRunning() || isFlClashCoreRunning() {
            throw FlClashAutoBinderError.flClashStillRunning
        }
    }

    private static func isFlClashRunning() -> Bool {
        !currentFlClashPIDs().isEmpty
    }

    private static func isFlClashCoreRunning() -> Bool {
        runProcess(executable: "/usr/bin/pgrep", arguments: ["-u", "0,\(getuid())", "-x", "FlClashCore"]).status == 0
    }

    private static func runSQLite(databasePath: String, sql: String) throws -> String {
        let res = runProcess(executable: "/usr/bin/sqlite3", arguments: [databasePath, sql])
        guard res.status == 0 else {
            throw FlClashAutoBinderError.sqliteFailed(res.stderr.isEmpty ? res.stdout : res.stderr)
        }
        return res.stdout
    }

    /// Reads stdout and stderr concurrently before `waitUntilExit()` to avoid >64KB pipe deadlocks.
    @discardableResult
    private static func runProcess(executable: String, arguments: [String]) -> (status: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }

        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        proc.waitUntilExit()
        group.wait()

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        return (proc.terminationStatus, stdout, stderr)
    }
}
