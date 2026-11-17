import Foundation
import PowerControl

/// The battery level over the last days, for the Battery & Power chart. It records a point only when
/// the level or the power source changes, from the power events PowerStore already handles, so it costs
/// no timer and a few hundred bytes of memory. `pmset -g log` is not read on open: its 119 MB of output
/// cost 17 s of CPU on Nebula. It is read once, at low priority, to fill a new file.
@MainActor
final class BatteryHistoryStore: ObservableObject {
    @Published private(set) var points: [BatteryHistoryPoint] = []
    private let url: URL
    private var running = false
    private var last: BatteryHistoryPoint?
    private let defaults = UserDefaults.standard
    private static let seedKey = "MenuSprite.BatteryHistorySeed"

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MenuSprite/battery-history.csv")) {
        self.url = url
    }
    /// Only the running app records; validation modes and sandboxes never call this.
    func start() {
        guard !running else { return }
        running = true
        let cutoff = Date().addingTimeInterval(-BatteryHistory.keptSeconds)
        let kept = BatteryHistory.decode((try? String(contentsOf: url, encoding: .utf8)) ?? "").filter { $0.time >= cutoff }
        points = kept; last = kept.last
        write(kept)
        // 2: the first fill kept 72 hours; the log holds about a week.
        if defaults.integer(forKey: Self.seedKey) < 2 { seed() }
    }
    func record(percent: Int?, onPower: Bool?) {
        guard running, let percent, let onPower else { return }
        if let last, last.percent == percent, last.onPower == onPower { return }
        let point = BatteryHistoryPoint(time: Date(), percent: percent, onPower: onPower)
        last = point; points.append(point)
        append(point)
        let cutoff = Date().addingTimeInterval(-BatteryHistory.keptSeconds)
        if let first = points.first, first.time < cutoff { points.removeAll { $0.time < cutoff } }
    }
    private func seed() {
        Task.detached(priority: .background) {
            let seeded = Self.readPowerLog(since: Date().addingTimeInterval(-BatteryHistory.keptSeconds))
            await MainActor.run { [weak self] in self?.adopt(seeded) }
        }
    }
    private func adopt(_ seeded: [BatteryHistoryPoint]) {
        defaults.set(2, forKey: Self.seedKey)
        let merged = BatteryHistory.normalized(seeded + points)
        points = merged; last = merged.last
        write(merged)
    }
    /// Line by line through a pipe, keeping only the lines that carry a level, so the size of the log
    /// never reaches memory.
    nonisolated private static func readPowerLog(since cutoff: Date) -> [BatteryHistoryPoint] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); process.arguments = ["-g", "log"]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        process.qualityOfService = .background
        guard (try? process.run()) != nil else { return [] }
        let formatter = BatteryHistory.powerLogFormatter()
        var points: [BatteryHistoryPoint] = [], pending = Data()
        let marker = Data("Using ".utf8), handle = pipe.fileHandleForReading
        while let chunk = try? handle.read(upToCount: 1 << 16), !chunk.isEmpty {
            pending.append(chunk)
            guard let end = pending.lastIndex(of: 10) else { continue }
            for line in pending[pending.startIndex..<end].split(separator: 10) where line.range(of: marker) != nil {
                if let point = BatteryHistory.parsePowerLog(String(decoding: line, as: UTF8.self), formatter: formatter), point.time >= cutoff {
                    points.append(point)
                }
            }
            pending = Data(pending[pending.index(after: end)...])
        }
        process.waitUntilExit()
        return BatteryHistory.normalized(points)
    }
    private func write(_ points: [BatteryHistoryPoint]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? points.map(BatteryHistory.line).joined().write(to: url, atomically: true, encoding: .utf8)
    }
    private func append(_ point: BatteryHistoryPoint) {
        guard let handle = try? FileHandle(forWritingTo: url) else { write(points); return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(BatteryHistory.line(for: point).utf8))
    }
}
