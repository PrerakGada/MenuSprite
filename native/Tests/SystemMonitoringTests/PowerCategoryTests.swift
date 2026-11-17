import Foundation
import Testing
@testable import SystemMonitoring

private func process(_ pid: Int32, _ path: String, cwd: String? = nil) -> ProcessMemoryRecord {
    .init(pid: pid, parentPID: 1, userID: 501, started: 1, name: URL(fileURLWithPath: path).lastPathComponent, executablePath: path,
          bytes: 1024, cpuTicks: nil, energyNanojoules: nil, sampledUptime: nil,
          context: cwd.map { ProcessContext(workingDirectory: $0) })
}
private func app(_ id: String, bundle: String?, _ processes: [ProcessMemoryRecord]) -> MemoryConsumer {
    MemoryConsumer(id: id, name: id, bundlePath: bundle, bytes: 1024, processes: processes)
}
private func rate(_ consumer: MemoryConsumer, _ watts: Double) -> ProcessConsumerRate {
    ProcessConsumerRate(consumer: consumer, value: watts, processValues: [consumer.processes[0].pid: watts], missingCount: 0)
}

struct PowerSideTests {
    @Test func appsWithADockPresenceAreForeground() {
        let bundle = "/Applications/X.app"
        #expect(PowerSides.classify(app("x", bundle: bundle, []), facts: .init(identifier: "x", agent: false)) == .foreground)
        #expect(PowerSides.classify(app("x", bundle: "/System/Library/CoreServices/Finder.app", []), facts: .init(identifier: "com.apple.finder", agent: false)) == .foreground)
        #expect(PowerSides.classify(app("x", bundle: bundle, []), facts: nil) == .foreground)
    }
    @Test func agentsAndMenuSpriteAreBackground() {
        let bundle = "/Applications/X.app"
        #expect(PowerSides.classify(app("x", bundle: bundle, []), facts: .init(identifier: "x", agent: true)) == .background)
        #expect(PowerSides.classify(app("m", bundle: bundle, []), facts: .init(identifier: "in.prerakgada.MenuSprite", agent: false)) == .background)
    }
    @Test func processesWithoutAnAppGoByWhatTheyRunAndWhere() {
        #expect(PowerSides.classify(app(ClaudeCode.groupID, bundle: nil, []), facts: nil) == .foreground)
        #expect(PowerSides.classify(app("p", bundle: nil, [process(2, "/Users/example/.nvm/versions/node/v22/bin/node")]), facts: nil) == .foreground)
        #expect(PowerSides.classify(app("p", bundle: nil, [process(4, "/usr/local/bin/tool", cwd: "/Users/example/Developer/Repo")]), facts: nil) == .foreground)
        #expect(PowerSides.classify(app("p", bundle: nil, [process(5, "/usr/libexec/replayd", cwd: "/")]), facts: nil) == .background)
    }
    private func sample(_ id: String) -> MemoryConsumer { app(id, bundle: nil, [process(1, "/x/\(id)")]) }
    @Test func breakdownIsAlwaysTheSameFourPillsInTheSameOrder() {
        let sides: [String: PowerSide] = ["big": .foreground, "small": .foreground, "other": .foreground, "daemon": .background]
        let result = PowerBreakdown.make(system: 20, outside: 1.5, rows: [rate(sample("small"), 1), rate(sample("big"), 7), rate(sample("other"), 2), rate(sample("daemon"), 3)]) { sides[$0.id]! }
        #expect(result.entries.map(\.id) == ["app:big", "others", "background", "rest"])
        #expect(result.entries.map(\.watts) == [7, 3, 3, 8.5])   // 20 − 13, plus the 1.5 W outside
        #expect(result.attributed == 13)
    }
    @Test func emptySlotsStayInPlaceAtZero() {
        let only = PowerBreakdown.make(system: 10, outside: nil, rows: [rate(sample("a"), 2)]) { _ in .foreground }
        #expect(only.entries.map(\.id) == ["app:a", "others", "background", "rest"])
        #expect(only.entries[1].watts == 0); #expect(only.entries[2].watts == 0)
    }
    @Test func breakdownNeverGoesNegativeAndKeepsSystemWholeWithoutApps() {
        let over = PowerBreakdown.make(system: 3, outside: nil, rows: [rate(sample("busy"), 4)]) { _ in .foreground }
        #expect(over.entries.last?.watts == 0)
        let none = PowerBreakdown.make(system: 12, outside: 0.01, rows: []) { _ in .foreground }
        #expect(none.entries.map(\.kind) == [.system])
    }
    @Test func niceCeilings() {
        #expect(EnergyChart.niceCeiling(0) == 1)
        #expect(EnergyChart.niceCeiling(34) == 50)
        #expect(EnergyChart.niceCeiling(87) == 100)
        #expect(EnergyChart.niceCeiling(210) == 250)
    }
}
