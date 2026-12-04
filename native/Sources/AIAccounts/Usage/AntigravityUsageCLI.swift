import Foundation

/// Seam for fetching Antigravity quota usage via the official `agy usage --json` CLI command.
public protocol AntigravityUsageRunning: Sendable {
    func isInstalled() -> Bool
    func fetchUsage(now: Date) async throws -> UsageSnapshot
}

/// Reads Antigravity's 5-hour and weekly quota limits by running the documented `agy usage --json`
/// command. Nothing touches internal credentials or undocumented local services: `agy` handles its
/// own authentication and returns structured remaining fractions and reset times.
public struct AntigravityUsageCLI: AntigravityUsageRunning {
    static let sessionSeconds: Double = 18_000
    static let weekSeconds: Double = 604_800
    static let defaultTimeout: TimeInterval = 25

    private let executableOverride: String?
    private let timeout: TimeInterval

    public init(executablePath: String? = nil, timeout: TimeInterval = 25) {
        self.executableOverride = executablePath
        self.timeout = timeout
    }

    public func isInstalled() -> Bool {
        resolvedExecutable() != nil
    }

    public func fetchUsage(now: Date) async throws -> UsageSnapshot {
        guard let binary = resolvedExecutable() else { throw UsageError.notLoggedIn }
        let output = try await Self.run(executable: binary, arguments: ["usage", "--json"], timeout: timeout)
        if output.timedOut { throw UsageError.connectionFailed }
        if output.status != 0 {
            if let mapped = Self.errorFromFailure(stdout: output.stdout, stderr: output.stderr, status: output.status) {
                throw mapped
            }
            throw UsageError.requestFailed(status: Int(output.status))
        }
        return try Self.snapshot(from: output.stdout, now: now)
    }

    func resolvedExecutable() -> String? {
        if let executableOverride {
            return FileManager.default.isExecutableFile(atPath: executableOverride) ? executableOverride : nil
        }
        return AccountSwitcher.findExecutable("agy")
    }

    // MARK: - Parsing

    /// Maps the JSON emitted by `agy usage --json` to a MenuSprite `UsageSnapshot`.
    /// `agy` reports `remaining_fraction` (0–1); MenuSprite stores `usedPercent` (0–100 used).
    /// Sentinel epoch-zero reset times (`1970-01-01T00:00:00Z`) represent inactive/unused windows and
    /// map to `resetsAt == nil`.
    public static func snapshot(from data: Data, now: Date) throws -> UsageSnapshot {
        guard let root = UsageParse.object(data) else { throw UsageError.invalidResponse }
        if let status = UsageParse.text(root["status"]), status.uppercased() != "SUCCESS" {
            let detail = UsageParse.text(root["error"]) ?? UsageParse.text(root["message"]) ?? UsageParse.text(root["response"]) ?? ""
            throw classifyErrorMessage(detail) ?? .invalidResponse
        }
        guard let command = root["command"] as? [String: Any],
              let payload = command["data"] as? [String: Any],
              let groups = payload["groups"] as? [Any] else {
            throw UsageError.invalidResponse
        }

        var windows: [UsageWindow] = []
        var seen: Set<String> = []
        for entry in groups {
            guard let group = entry as? [String: Any],
                  let buckets = group["buckets"] as? [Any] else { continue }
            let groupName = UsageParse.text(group["name"])
            for rawBucket in buckets {
                guard let bucket = rawBucket as? [String: Any],
                      let remaining = UsageParse.number(bucket["remaining_fraction"]) else { continue }
                let rawID = UsageParse.text(bucket["id"]) ?? ""
                let rawWindow = UsageParse.text(bucket["window"])?.lowercased() ?? ""
                let mapped = mapBucket(id: rawID, window: rawWindow, groupName: groupName)
                guard !mapped.id.isEmpty, seen.insert(mapped.id).inserted else { continue }

                let clampedRemaining = min(1, max(0, remaining))
                let usedPercent = min(100, max(0, (1 - clampedRemaining) * 100))
                let parsedReset = UsageParse.date(bucket["reset_time"])
                let resetsAt = parsedReset.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                windows.append(UsageWindow(id: mapped.id, label: mapped.label, usedPercent: usedPercent,
                                           resetsAt: resetsAt, windowSeconds: mapped.seconds))
            }
        }
        guard !windows.isEmpty else { throw UsageError.invalidResponse }

        let order = ["session": 0, "weekly": 1, "thirdPartySession": 2, "thirdPartyWeekly": 3]
        windows.sort { lhs, rhs in
            let left = order[lhs.id] ?? Int.max
            let right = order[rhs.id] ?? Int.max
            if left != right { return left < right }
            return false
        }

        let email = UsageParse.text(payload["email"]) ?? UsageParse.text(payload["account_email"])
            ?? UsageParse.text(root["email"])
        let plan = UsageParse.text(payload["plan"]) ?? UsageParse.text(payload["tier"])
            ?? UsageParse.text(root["plan"])
        return UsageSnapshot(provider: .antigravity, accountEmail: email, plan: plan,
                             windows: windows, fetchedAt: now)
    }

    private static func mapBucket(id: String, window: String, groupName: String?) -> (id: String, label: String, seconds: Double?) {
        let loweredID = id.lowercased()
        let seconds = windowSeconds(window: window, id: loweredID)
        switch loweredID {
        case "gemini-5h":
            return ("session", "Gemini 5h", seconds ?? sessionSeconds)
        case "gemini-weekly":
            return ("weekly", "Gemini 7d", seconds ?? weekSeconds)
        case "3p-5h":
            return ("thirdPartySession", "3P 5h", seconds ?? sessionSeconds)
        case "3p-weekly":
            return ("thirdPartyWeekly", "3P 7d", seconds ?? weekSeconds)
        default:
            let normalizedID = camelCaseIdentifier(loweredID.isEmpty ? "\(groupName ?? "quota")-\(window)" : loweredID)
            let suffix = window == "5h" ? "5h" : (window == "weekly" ? "7d" : window)
            let prefix = groupName?.split(separator: " ").first.map(String.init) ?? normalizedID
            let label = suffix.isEmpty ? prefix : "\(prefix) \(suffix)"
            return (normalizedID, label, seconds)
        }
    }

    private static func windowSeconds(window: String, id: String) -> Double? {
        if window == "5h" || id.hasSuffix("-5h") { return sessionSeconds }
        if window == "weekly" || id.hasSuffix("-weekly") { return weekSeconds }
        return nil
    }

    private static func camelCaseIdentifier(_ raw: String) -> String {
        let parts = raw.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.isEmpty }
        guard let first = parts.first else { return "" }
        return ([first.lowercased()] + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }).joined()
    }

    private static func errorFromFailure(stdout: Data, stderr: Data, status: Int32) -> UsageError? {
        if let root = UsageParse.object(stdout),
           let detail = UsageParse.text(root["error"]) ?? UsageParse.text(root["message"]) ?? UsageParse.text(root["response"]),
           let classified = classifyErrorMessage(detail) {
            return classified
        }
        let combined = [String(decoding: stderr, as: UTF8.self), String(decoding: stdout, as: UTF8.self)].joined(separator: "\n")
        return classifyErrorMessage(combined)
    }

    private static func classifyErrorMessage(_ text: String) -> UsageError? {
        let lowered = text.lowercased()
        guard !lowered.isEmpty else { return nil }
        if lowered.contains("not logged in") || lowered.contains("not signed in")
            || lowered.contains("unauthenticated") || lowered.contains("authentication")
            || lowered.contains("login required") || lowered.contains("sign in") {
            return .notLoggedIn
        }
        if lowered.contains("rate limit") || lowered.contains("429") || lowered.contains("too many requests") {
            return .rateLimited(retryAfterSeconds: nil)
        }
        if lowered.contains("connection") || lowered.contains("network") || lowered.contains("offline")
            || lowered.contains("timed out") || lowered.contains("timeout") || lowered.contains("unreachable")
            || lowered.contains("unavailable") || lowered.contains("dial tcp") || lowered.contains("no such host") {
            return .connectionFailed
        }
        return nil
    }

    // MARK: - Subprocess execution

    private struct ProcessOutput: Sendable {
        let stdout: Data
        let stderr: Data
        let status: Int32
        let timedOut: Bool
    }

    private final class LockedCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var stdout = Data()
        private var stderr = Data()
        private var finished = false
        private var timedOut = false

        func appendStdout(_ data: Data) {
            lock.lock(); stdout.append(data); lock.unlock()
        }

        func appendStderr(_ data: Data) {
            lock.lock(); stderr.append(data); lock.unlock()
        }

        func markTimedOut() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            timedOut = true
            return true
        }

        func finish(status: Int32) -> ProcessOutput? {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return nil }
            finished = true
            return ProcessOutput(stdout: stdout, stderr: stderr, status: status, timedOut: timedOut)
        }
    }

    private static func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = processEnvironment()
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let collector = LockedCollector()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil } else { collector.appendStdout(chunk) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil } else { collector.appendStderr(chunk) }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let watchdog = Task.detached(priority: .utility) {
                    try? await Task.sleep(for: .milliseconds(Int(max(100, timeout * 1000))))
                    guard !Task.isCancelled else { return }
                    if collector.markTimedOut(), process.isRunning {
                        process.terminate()
                    }
                }

                process.terminationHandler = { ended in
                    watchdog.cancel()
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    let tailOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                    if !tailOut.isEmpty { collector.appendStdout(tailOut) }
                    let tailErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                    if !tailErr.isEmpty { collector.appendStderr(tailErr) }
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                    if let output = collector.finish(status: ended.terminationStatus) {
                        continuation.resume(returning: output)
                    }
                }

                do {
                    try process.run()
                } catch {
                    watchdog.cancel()
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                    if collector.finish(status: -1) != nil {
                        continuation.resume(throwing: UsageError.connectionFailed)
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private static func processEnvironment() -> [String: String] {
        let base = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env: [String: String] = [
            "HOME": base["HOME"] ?? home,
            "USER": base["USER"] ?? NSUserName(),
            "LOGNAME": base["LOGNAME"] ?? NSUserName(),
            "TMPDIR": base["TMPDIR"] ?? NSTemporaryDirectory(),
            "LANG": base["LANG"] ?? "en_US.UTF-8"
        ]
        for key in ["LC_ALL", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY"] {
            if let value = base[key] { env[key] = value }
        }
        let existing = (base["PATH"] ?? "").split(separator: ":").map(String.init)
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        var merged: [String] = []
        for entry in existing + extra where !entry.isEmpty && !merged.contains(entry) {
            merged.append(entry)
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }
}
