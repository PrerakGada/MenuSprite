import Foundation
import PowerControl

/// The Mac's power use by the hour, for the Power Used chart. macOS keeps no history of this that an
/// app can read, so one SMC reading every 30 s adds it up from the first run on. A finished hour is
/// appended to a small file; two months is about 1,500 short lines.
@MainActor
final class PowerHistoryStore: ObservableObject {
    @Published private(set) var slots: [PowerSlot] = []
    private let url: URL
    private var timer: Timer?
    private var lastUptime: TimeInterval?
    private lazy var hardware = BatteryHardware()

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MenuSprite/power-history.csv")) {
        self.url = url
    }
    /// Only the running app records; validation modes and render harnesses never call this.
    func start() {
        guard timer == nil else { return }
        let cutoff = Date().addingTimeInterval(-PowerHistory.keptSeconds)
        slots = PowerHistory.decode((try? String(contentsOf: url, encoding: .utf8)) ?? "").filter { $0.start >= cutoff }
        rewrite()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        sample()
    }
    private func sample() {
        guard let watts = hardware.sensor("PSTR"), watts.isFinite, watts >= 0, watts < 1000 else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let elapsed = min(lastUptime.map { uptime - $0 } ?? 30, PowerHistory.longestSampleGap)
        lastUptime = uptime
        let onPower = hardware.snapshot().pluggedIn != false
        let start = PowerHistory.slotStart(for: Date())
        if slots.last?.start != start {
            flush()
            slots.append(PowerSlot(start: start))
        }
        slots[slots.count - 1].add(watts: watts, seconds: elapsed, onPower: onPower)
    }
    /// The hour so far. Written at each new hour, at sleep and on quit; a later copy of a slot wins.
    func flush() {
        guard let slot = slots.last else { return }
        guard let handle = try? FileHandle(forWritingTo: url) else { rewrite(); return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(PowerHistory.line(for: slot).utf8))
    }
    private func rewrite() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? slots.map(PowerHistory.line).joined().write(to: url, atomically: true, encoding: .utf8)
    }
}
