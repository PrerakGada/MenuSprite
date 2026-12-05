import AppKit
import Foundation
import SpriteSharing
import SpriteSpec
import SwiftUI
import SystemMonitoring

/// Off-screen render harness for Discover, Import Review Sheet (Tiers 0/1/2), and Export Sheet.
///
///     MenuSprite --sharing-render <dir>
///
/// Uses a scratch directory, zero network traffic, and asserts that ZERO shell commands executed
/// during static preview & review sheet rendering.
@MainActor
enum SharingRenderHarness {
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--sharing-render"),
              arguments.indices.contains(index + 1) else { return }
        exit(run(outputDirectory: arguments[index + 1]))
    }

    static func run(outputDirectory: String) -> Int32 {
        let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let scratchConfig = directory.appendingPathComponent("scratch-monitoring.json")
        let store = MonitoringStore(configurationURL: scratchConfig)
        store.injectReadingsForValidation([
            "cpu.usage": Reading(28),
            "memory.usage": Reading(62),
            "memory.pressure": Reading(text: "Normal"),
            "battery.charge": Reading(84),
            "battery.state": Reading(text: "Charging"),
            "network.download": Reading(1_450_000),
            "network.upload": Reading(210_000),
            "sensor.PSTR": Reading(18.5),
            "sensor.cpuTemperature": Reading(54),
            "sensor.fanSpeed": Reading(2400),
            "ai.claude.session": Reading(34),
            "ai.claude.weekly": Reading(62),
            "ai.codex.weekly": Reading(18),
        ])

        let controller = SpriteImportController(store: store)
        let catalog = DiscoverView.loadStarterCatalog()
        var report: [String] = ["Starter catalog items: \(catalog.items.count)"]

        // 1 & 2. Discover view in dark & light modes
        let discoverDark = DiscoverView(store: store, sharing: controller)
            .frame(width: 1120, height: 840)
        snapshotSync(discoverDark, appearance: .darkAqua, size: NSSize(width: 1120, height: 840),
                     to: directory.appendingPathComponent("1-discover-dark.png"))
        report.append("1-discover-dark.png")

        let discoverLight = DiscoverView(store: store, sharing: controller)
            .frame(width: 1120, height: 840)
        snapshotSync(discoverLight, appearance: .aqua, size: NSSize(width: 1120, height: 840),
                     to: directory.appendingPathComponent("2-discover-light.png"))
        report.append("2-discover-light.png")

        // 3. Import Review Sheet — Tier 0 Safe (System Dashboard)
        if let safeEntry = catalog.items.first(where: { !$0.hasCommands && $0.kind == .sprite }),
           let embedded = safeEntry.embeddedBundle,
           let bundle = try? SpriteBundle.decode(embedded) {
            let session = controller.makeImportSession(bundle: bundle, sourceLabel: "system-dashboard.menusprite")
            let sheet = SpriteImportSheet(session: session, controller: controller)
            snapshotSync(sheet, appearance: .darkAqua, size: NSSize(width: 640, height: 580),
                         to: directory.appendingPathComponent("3-import-tier0-safe.png"))
            report.append("3-import-tier0-safe.png (tier=\(session.audit.tier.rawValue), cmds=\(session.audit.allCommands.count))")
        }

        // 4. Import Review Sheet — Tier 1 Scripted (GitHub PRs)
        if let scriptedEntry = catalog.items.first(where: { $0.id == "menusprite/github-prs" }) ?? catalog.items.first(where: { $0.hasCommands && $0.kind == .sprite }),
           let embedded = scriptedEntry.embeddedBundle,
           let bundle = try? SpriteBundle.decode(embedded) {
            let session = controller.makeImportSession(bundle: bundle, sourceLabel: "github-prs.menusprite")
            let sheet = SpriteImportSheet(session: session, controller: controller)
            snapshotSync(sheet, appearance: .darkAqua, size: NSSize(width: 640, height: 740),
                         to: directory.appendingPathComponent("4-import-tier1-scripted.png"))
            report.append("4-import-tier1-scripted.png (tier=\(session.audit.tier.rawValue), cmds=\(session.audit.allCommands.count), files=\(session.audit.allFiles.count))")
        }

        // 5. Import Review Sheet — Tier 2 Profile (Clean System & AI Profile)
        if let profileEntry = catalog.items.first(where: { $0.kind == .profile }),
           let embedded = profileEntry.embeddedBundle,
           let bundle = try? SpriteBundle.decode(embedded) {
            let session = controller.makeImportSession(bundle: bundle, sourceLabel: "clean-system-ai.menusprite")
            let sheet = SpriteImportSheet(session: session, controller: controller)
            snapshotSync(sheet, appearance: .darkAqua, size: NSSize(width: 640, height: 700),
                         to: directory.appendingPathComponent("5-import-tier2-profile.png"))
            report.append("5-import-tier2-profile.png (tier=\(session.audit.tier.rawValue), sprites=\(session.compiledSprites.count))")
        }

        // 6. Export Sheet
        if let firstSprite = store.sprites.first {
            let exportSheet = SpriteExportSheet(target: .sprite(firstSprite), controller: controller)
            snapshotSync(exportSheet, appearance: .darkAqua, size: NSSize(width: 620, height: 610),
                         to: directory.appendingPathComponent("6-export-sheet.png"))
            report.append("6-export-sheet.png")
        }

        // Critical safety assertion: ZERO shell commands may run during preview/review rendering.
        let commandsExecuted = store.commands.results.count
        let commandsRunning = store.commands.running.count
        let networkAllowed = CommunityCatalogGating.allowsNetwork()
        report.append("commandsExecuted=\(commandsExecuted) commandsRunning=\(commandsRunning) networkAllowed=\(networkAllowed)")

        try? FileManager.default.removeItem(at: scratchConfig)
        try? report.joined(separator: "\n").write(to: directory.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(report.joined(separator: "\n"))

        if commandsExecuted != 0 || commandsRunning != 0 || networkAllowed {
            FileHandle.standardError.write(Data("SharingRenderHarness assertion failed: commands or network triggered during static preview.\n".utf8))
            return 1
        }
        return 0
    }

    private static func snapshotSync<V: View>(_ view: V, appearance: NSAppearance.Name, size: NSSize, to url: URL) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.contentView = nil
    }
}
