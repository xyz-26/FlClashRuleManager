import Foundation

public enum ExternalEngineError: LocalizedError {
    case insecureURL(String)
    case invalidDownloadURL(String)
    case downloadFailed(String)
    case fileTooSmall(Int64)
    case invalidMachOHeader
    case verificationFailed(String)
    case noBackupAvailable

    public var errorDescription: String? {
        switch self {
        case .insecureURL(let raw):
            return "出于安全考虑，默认下载仅允许 HTTPS 地址：\(raw)"
        case .invalidDownloadURL(let raw):
            return "下载链接无效：\(raw)"
        case .downloadFailed(let detail):
            return "下载检测引擎失败：\(detail)"
        case .fileTooSmall(let bytes):
            return "下载文件过小（\(bytes) 字节），可能不完整"
        case .invalidMachOHeader:
            return "下载的文件不是有效的 macOS 可执行文件（Mach-O 校验失败）"
        case .verificationFailed(let detail):
            return "新下载的引擎自检失败（ut -v）：\(detail)"
        case .noBackupAvailable:
            return "当前没有可回滚的旧版本备份"
        }
    }
}

public enum ExternalEngineManager {
    public static let repoURLString = "https://github.com/oneclickvirt/UnlockTests"
    public static let releasePageURLString = "https://github.com/oneclickvirt/UnlockTests/releases/tag/output"
    public static let minBinarySizeBytes: Int64 = 1_000_000

    public static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "amd64"
        #endif
    }

    public static var defaultDownloadURL: String {
        "https://github.com/oneclickvirt/UnlockTests/releases/download/output/ut-darwin-\(currentArchitecture)"
    }

    public static func toolsDirectory(in dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent("tools", isDirectory: true)
    }

    public static func managedBinaryURL(in dataDirectory: URL) -> URL {
        toolsDirectory(in: dataDirectory).appendingPathComponent("ut")
    }

    public static func backupBinaryURL(in dataDirectory: URL) -> URL {
        toolsDirectory(in: dataDirectory).appendingPathComponent("ut.bak")
    }

    public static func tempBinaryURL(in dataDirectory: URL) -> URL {
        toolsDirectory(in: dataDirectory).appendingPathComponent("ut.tmp")
    }

    public static func systemCandidatePaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/go/bin/ut",
            "/opt/homebrew/bin/ut",
            "/usr/local/bin/ut"
        ]
    }

    public static func locateEngine(
        in dataDirectory: URL,
        customPath: String = ""
    ) -> (path: String, source: ExternalEngineSource)? {
        let fm = FileManager.default
        let trimmedCustom = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty, fm.isExecutableFile(atPath: trimmedCustom) {
            return (trimmedCustom, .customPath)
        }
        let managed = managedBinaryURL(in: dataDirectory).path
        if fm.isExecutableFile(atPath: managed) {
            return (managed, .managedTools)
        }
        for candidate in systemCandidatePaths() where fm.isExecutableFile(atPath: candidate) {
            return (candidate, .systemPath)
        }
        return nil
    }

    public static func inspectStatus(
        in dataDirectory: URL,
        customPath: String = ""
    ) async -> ExternalEngineStatus {
        let fm = FileManager.default
        let hasBackup = fm.isExecutableFile(atPath: backupBinaryURL(in: dataDirectory).path)
        guard let found = locateEngine(in: dataDirectory, customPath: customPath) else {
            return ExternalEngineStatus(
                isInstalled: false,
                resolvedPath: nil,
                source: .notInstalled,
                versionText: nil,
                hasBackup: hasBackup,
                architecture: currentArchitecture,
                defaultDownloadURL: defaultDownloadURL
            )
        }
        let version = try? await probeVersion(at: found.path)
        return ExternalEngineStatus(
            isInstalled: true,
            resolvedPath: found.path,
            source: found.source,
            versionText: version,
            hasBackup: hasBackup,
            architecture: currentArchitecture,
            defaultDownloadURL: defaultDownloadURL
        )
    }

    public static func isValidMachOFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4), data.count == 4 else { return false }
        let magic = data.withUnsafeBytes { raw -> UInt32 in
            raw.load(as: UInt32.self).bigEndian
        }
        // 64-bit Mach-O (big/little endian) and fat/universal binary headers
        let validMagics: Set<UInt32> = [
            0xFEEDFACF, 0xCFFAEDFE,
            0xCAFEBABE, 0xBEBAFECA,
            0xFEEDFACE, 0xCEFAEDFE
        ]
        return validMagics.contains(magic)
    }

    public static func runProcess(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let state = LockedProcessOutput()
        let box = LockedProcessRef()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments
                box.set(process)

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                let drainGroup = DispatchGroup()

                drainGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    state.setStdout(data)
                    drainGroup.leave()
                }

                drainGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    state.setStderr(data)
                    drainGroup.leave()
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    box.terminate()
                }
                timer.resume()

                process.terminationHandler = { proc in
                    timer.cancel()
                    drainGroup.wait()
                    if let snapshot = state.finish() {
                        continuation.resume(returning: (
                            proc.terminationStatus,
                            String(data: snapshot.stdout, encoding: .utf8) ?? "",
                            String(data: snapshot.stderr, encoding: .utf8) ?? ""
                        ))
                    }
                }

                do {
                    try process.run()
                } catch {
                    timer.cancel()
                    if state.finish() != nil {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            box.terminate()
        }
    }

    public static func probeVersion(at path: String, timeout: TimeInterval = 5) async throws -> String {
        let res = try await runProcess(executablePath: path, arguments: ["-v"], timeout: timeout)
        let combined = (res.stdout + "\n" + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        guard res.exitCode == 0, !combined.isEmpty else {
            throw ExternalEngineError.verificationFailed(combined.isEmpty ? "exit \(res.exitCode)" : combined)
        }
        return combined.split(whereSeparator: \.isNewline).first.map(String.init) ?? combined
    }

    public static func downloadAndInstall(
        in dataDirectory: URL,
        proxyURL: String?,
        customURL: String = ""
    ) async throws -> ExternalEngineStatus {
        let trimmedURL = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = trimmedURL.isEmpty ? defaultDownloadURL : trimmedURL
        guard let targetURL = URL(string: urlString),
              let scheme = targetURL.scheme?.lowercased(),
              let host = targetURL.host, !host.isEmpty else {
            throw ExternalEngineError.invalidDownloadURL(urlString)
        }
        guard scheme == "https" else {
            throw ExternalEngineError.insecureURL(urlString)
        }

        let fm = FileManager.default
        let toolsDir = toolsDirectory(in: dataDirectory)
        try fm.createDirectory(at: toolsDir, withIntermediateDirectories: true)
        let tmpURL = tempBinaryURL(in: dataDirectory)
        let managedURL = managedBinaryURL(in: dataDirectory)
        let backupURL = backupBinaryURL(in: dataDirectory)
        try? fm.removeItem(at: tmpURL)

        var lastError: Error?
        var downloaded = false

        var candidateProxies: [String?] = []
        if let proxyURL, !proxyURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            candidateProxies.append(proxyURL)
        }
        candidateProxies.append(nil)

        for candidateProxy in candidateProxies {
            do {
                let session = try DriftProbeRunner.makeProxySession(proxyURL: candidateProxy, timeout: 60)
                defer { session.finishTasksAndInvalidate() }
                let (localFile, response) = try await session.download(from: targetURL)
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                guard (200...299).contains(code) else {
                    lastError = ExternalEngineError.downloadFailed("HTTP \(code)")
                    continue
                }
                try? fm.removeItem(at: tmpURL)
                try fm.moveItem(at: localFile, to: tmpURL)
                downloaded = true
                break
            } catch {
                lastError = error
            }
        }

        guard downloaded else {
            try? fm.removeItem(at: tmpURL)
            throw ExternalEngineError.downloadFailed(lastError?.localizedDescription ?? "未知错误")
        }

        let attrs = try fm.attributesOfItem(atPath: tmpURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize >= minBinarySizeBytes else {
            try? fm.removeItem(at: tmpURL)
            throw ExternalEngineError.fileTooSmall(fileSize)
        }
        guard isValidMachOFile(at: tmpURL) else {
            try? fm.removeItem(at: tmpURL)
            throw ExternalEngineError.invalidMachOHeader
        }

        try fm.setAttributes([.posixPermissions: NSNumber(value: Int16(0o755))], ofItemAtPath: tmpURL.path)

        do {
            _ = try await probeVersion(at: tmpURL.path)
        } catch {
            try? fm.removeItem(at: tmpURL)
            throw error
        }

        // Backup previous managed binary before atomic replacement
        if fm.fileExists(atPath: managedURL.path) {
            try? fm.removeItem(at: backupURL)
            try? fm.copyItem(at: managedURL, to: backupURL)
            _ = try fm.replaceItemAt(managedURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: managedURL)
        }

        return await inspectStatus(in: dataDirectory)
    }

    public static func rollbackToBackup(in dataDirectory: URL) async throws -> ExternalEngineStatus {
        let fm = FileManager.default
        let backupURL = backupBinaryURL(in: dataDirectory)
        let managedURL = managedBinaryURL(in: dataDirectory)
        guard fm.isExecutableFile(atPath: backupURL.path) else {
            throw ExternalEngineError.noBackupAvailable
        }
        let tmpRestore = tempBinaryURL(in: dataDirectory)
        try? fm.removeItem(at: tmpRestore)
        try fm.copyItem(at: backupURL, to: tmpRestore)
        try fm.setAttributes([.posixPermissions: NSNumber(value: Int16(0o755))], ofItemAtPath: tmpRestore.path)
        if fm.fileExists(atPath: managedURL.path) {
            _ = try fm.replaceItemAt(managedURL, withItemAt: tmpRestore)
        } else {
            try fm.moveItem(at: tmpRestore, to: managedURL)
        }
        return await inspectStatus(in: dataDirectory)
    }

    public static func removeManagedEngine(in dataDirectory: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: managedBinaryURL(in: dataDirectory))
        try? fm.removeItem(at: tempBinaryURL(in: dataDirectory))
    }
}

private final class LockedProcessRef: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?

    func set(_ process: Process) {
        lock.lock()
        self.process = process
        lock.unlock()
    }

    func terminate() {
        lock.lock()
        let proc = self.process
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }
}

private final class LockedProcessOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var stdout = Data()
    private var stderr = Data()

    func setStdout(_ data: Data) {
        lock.lock()
        stdout = data
        lock.unlock()
    }

    func setStderr(_ data: Data) {
        lock.lock()
        stderr = data
        lock.unlock()
    }

    func finish() -> (stdout: Data, stderr: Data)? {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return nil }
        finished = true
        return (stdout, stderr)
    }
}
