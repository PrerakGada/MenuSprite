import Foundation
import Testing
@testable import SystemMonitoring

private func catalogMetric(_ id: String) -> Metric? {
    MonitoringCatalog.base.first { $0.id == id }
}

private func makeLegacySprite(name: String, metrics: [String], showInMenuBar: Bool = true, enabled: Bool = true) -> SpriteConfiguration {
    var config = SpriteConfiguration(name: name, metricIDs: metrics, enabled: enabled, showInMenuBar: showInMenuBar)
    config.design = SpriteDesign.migrated(from: config, metric: catalogMetric)
    config.templateID = nil
    config.normalize()
    return config
}

@Test func spriteSourceMetaRoundTripsAndLegacyJSONDecodesNil() throws {
    var config = SpriteConfiguration(name: "GitHub PRs", metricIDs: [])
    config.sourceMeta = SpriteSourceMeta(
        id: "prerak/github-prs",
        title: "GitHub PRs",
        author: "Prerak",
        version: "1.2.0",
        sourceURL: "https://menusprite.prerakgada.in/community/github-prs.menusprite",
        importedAt: Date(timeIntervalSince1970: 1_760_000_000)
    )
    let encoded = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(SpriteConfiguration.self, from: encoded)
    #expect(decoded.sourceMeta == config.sourceMeta)

    var legacyJSON = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    legacyJSON.removeValue(forKey: "sourceMeta")
    let legacy = try JSONDecoder().decode(SpriteConfiguration.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
    #expect(legacy.sourceMeta == nil)
    #expect(legacy.id == config.id)
}

@Test func starterProfilePresetsReferenceValidTemplatesAndUniqueIDs() {
    let ids = StarterProfilePreset.all.map(\.id)
    #expect(Set(ids).count == ids.count)
    for required in ["developer", "minimal", "full", "aiPowerUser", "batteryThermal"] {
        #expect(StarterProfilePreset.preset(required) != nil, "Missing required preset \(required)")
    }
    for preset in StarterProfilePreset.all {
        #expect(!preset.allTemplateIDs.isEmpty)
        for templateID in preset.allTemplateIDs {
            #expect(SpriteTemplates.template(templateID) != nil, "\(preset.id) names unknown template \(templateID)")
        }
    }
}

@Test func v2ToV3MigrationCreatesBackupAndSynthesizesDefaultProfile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("menusprite-v2-migrate-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let net = makeLegacySprite(name: "Network", metrics: ["network.upload", "network.download"])
    let cpu = makeLegacySprite(name: "CPU", metrics: ["cpu.usage"])
    let hiddenActive = makeLegacySprite(name: "Power Logger", metrics: ["sensor.PSTR"], showInMenuBar: false, enabled: true)
    let paused = makeLegacySprite(name: "Disk", metrics: ["disk.available"], showInMenuBar: false, enabled: false)

    let v2 = MonitoringSavedConfiguration(version: 2, sprites: [net, cpu, hiddenActive, paused], cachedMetrics: nil, profiles: nil, activeProfileID: nil)
    let url = dir.appendingPathComponent("monitoring.json")
    let originalData = try JSONEncoder().encode(v2)
    try originalData.write(to: url)

    let leftStrip = LeftStripSnapshot(leftIDs: [net.id], enabled: true, background: "wallpaper")
    let loaded = try MenuBarProfileEngine.loadConfiguration(from: url, leftStrip: leftStrip)

    #expect(loaded.migratedFromVersion == 2)
    let backupURL = try #require(loaded.backupURL)
    #expect(backupURL.lastPathComponent.hasPrefix("monitoring.before-profiles-"))
    #expect(FileManager.default.fileExists(atPath: backupURL.path))
    #expect(try Data(contentsOf: backupURL) == originalData)

    #expect(loaded.profiles.count == 1)
    let profile = try #require(loaded.profiles.first)
    #expect(loaded.activeProfileID == profile.id)
    #expect(profile.name == "Default")
    #expect(profile.leftSpriteIDs == [net.id])
    #expect(profile.rightSpriteIDs == [cpu.id])
    #expect(profile.backgroundSpriteIDs == [hiddenActive.id])
    #expect(profile.leftStripEnabled == true)
    #expect(profile.leftStripBackground == "wallpaper")

    // Saving v3 and reloading is idempotent (no second backup, no migration flag).
    let v3 = MonitoringSavedConfiguration(
        version: MonitoringSavedConfiguration.currentVersion,
        sprites: loaded.sprites,
        cachedMetrics: loaded.cachedMetrics,
        profiles: loaded.profiles,
        activeProfileID: loaded.activeProfileID
    )
    try JSONEncoder().encode(v3).write(to: url)
    let reloaded = try MenuBarProfileEngine.loadConfiguration(from: url, leftStrip: leftStrip)
    #expect(reloaded.migratedFromVersion == nil)
    #expect(reloaded.backupURL == nil)
    #expect(reloaded.profiles == loaded.profiles)
    #expect(reloaded.activeProfileID == loaded.activeProfileID)
}

@Test func v1MigrationSeedsBatteryAndSynthesizesProfile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("menusprite-v1-migrate-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cpu = makeLegacySprite(name: "CPU", metrics: ["cpu.usage"])
    let v1 = MonitoringSavedConfiguration(version: 1, sprites: [cpu])
    let url = dir.appendingPathComponent("monitoring.json")
    try JSONEncoder().encode(v1).write(to: url)

    let loaded = try MenuBarProfileEngine.loadConfiguration(from: url, leftStrip: LeftStripSnapshot())
    #expect(loaded.migratedFromVersion == 1)
    #expect(loaded.sprites.count == 2)
    #expect(loaded.sprites.contains { $0.isBatteryItem })
    #expect(loaded.profiles.count == 1)
    #expect(loaded.profiles[0].rightSpriteIDs.count == 2)
}

@Test func profileSwitchAppliesExactOrderAndDisablesUnusedSpritesForZeroCPU() {
    let s1 = makeLegacySprite(name: "Network", metrics: ["network.upload", "network.download"])
    let s2 = makeLegacySprite(name: "CPU", metrics: ["cpu.usage"])
    let s3 = makeLegacySprite(name: "RAM", metrics: ["memory.usage"])
    let s4 = makeLegacySprite(name: "Power", metrics: ["sensor.PSTR"])
    let s5 = makeLegacySprite(name: "Battery", metrics: ["battery.charge"])

    let minimal = MenuBarProfile(
        name: "Minimal",
        leftSpriteIDs: [s5.id],
        rightSpriteIDs: [s3.id, s2.id],
        backgroundSpriteIDs: [s4.id],
        leftStripEnabled: true
    )

    let applied = MenuBarProfileEngine.apply(profile: minimal, to: [s1, s2, s3, s4, s5])

    // Left first, then right in exact order, then inactive sprites preserving prior order.
    #expect(applied.map(\.id) == [s5.id, s3.id, s2.id, s1.id, s4.id])

    let byID = Dictionary(uniqueKeysWithValues: applied.map { ($0.id, $0) })
    // Visible bar sprites are shown and enabled.
    #expect(byID[s5.id]?.showInMenuBar == true && byID[s5.id]?.enabled == true)
    #expect(byID[s3.id]?.showInMenuBar == true && byID[s3.id]?.enabled == true)
    #expect(byID[s2.id]?.showInMenuBar == true && byID[s2.id]?.enabled == true)
    // Background sprite is hidden from bar but keeps sampling.
    #expect(byID[s4.id]?.showInMenuBar == false && byID[s4.id]?.enabled == true)
    // Unused sprite (Network) is both hidden and disabled -> 0% sampling CPU.
    #expect(byID[s1.id]?.showInMenuBar == false && byID[s1.id]?.enabled == false)
}

@Test func semanticTemplateMatchingRecognizesLegacyAndVariantSpritesWithoutMatchingCommands() throws {
    let cpuStacked = try #require(SpriteTemplates.template("cpu.stacked"))
    let cpuBarOnly = try #require(SpriteTemplates.template("cpu.barOnly"))
    let memoryPressure = try #require(SpriteTemplates.template("memory.pressure"))
    let networkTwoRows = try #require(SpriteTemplates.template("network.twoRows"))
    let bluetoothStatus = try #require(SpriteTemplates.template("bluetooth.status"))

    let legacyCPU = makeLegacySprite(name: "CPU", metrics: ["cpu.usage"])
    let legacyRAM = makeLegacySprite(name: "RAM", metrics: ["memory.usage"])
    let legacyNet = makeLegacySprite(name: "Network", metrics: ["network.download", "network.upload"])
    let exactBarOnly = cpuBarOnly.make(metric: catalogMetric)

    // Legacy sprites (templateID == nil) match semantically by displayed reading set.
    #expect(cpuStacked.matchKind(for: legacyCPU) == .legacySameMetrics)
    #expect(cpuStacked.matches(legacyCPU))
    #expect(memoryPressure.matchKind(for: legacyRAM) == .legacySameMetrics)
    #expect(networkTwoRows.matchKind(for: legacyNet) == .legacySameMetrics)

    // Exact template match takes top priority.
    #expect(cpuBarOnly.matchKind(for: exactBarOnly) == .exactTemplate)
    #expect(cpuBarOnly.matches(exactBarOnly))

    // Another template variant only matches when includeVariants == true (Sets / Starter Profiles).
    #expect(cpuStacked.matchKind(for: exactBarOnly) == .sameMetricsVariant)
    #expect(!cpuStacked.matches(exactBarOnly, includeVariants: false))
    #expect(cpuStacked.matches(exactBarOnly, includeVariants: true))

    // Best match prefers exactTemplate over legacySameMetrics over sameMetricsVariant.
    let best = SpriteTemplates.bestMatch(for: "cpu.barOnly", in: [legacyCPU, exactBarOnly])
    #expect(best?.id == exactBarOnly.id)

    // Command-backed custom sprite never semantically matches a reading template.
    var scripted = SpriteConfiguration(name: "Custom CPU", metricIDs: [])
    scripted.design = SpriteDesign(
        root: .row([DesignNode.text([.value("cpu"), .value("cmd")])]),
        variables: [
            SpriteVariable(id: "cpu", name: "CPU", source: .reading(metric: "cpu.usage")),
            SpriteVariable(id: "cmd", name: "Host", source: .command(CommandSource(command: "hostname")))
        ]
    )
    scripted.templateID = nil
    #expect(cpuStacked.matchKind(for: scripted) == .none)
    #expect(!cpuStacked.matches(scripted, includeVariants: true))

    // Rule-only icon sprite (Bluetooth) matches legacy sprite with same rule-only readings.
    var legacyBT = bluetoothStatus.make(metric: catalogMetric)
    legacyBT.templateID = nil
    #expect(bluetoothStatus.matchKind(for: legacyBT) == .legacySameMetrics)
    #expect(bluetoothStatus.matches(legacyBT))
}

@Test func createProfileFromPresetReusesSemanticallyMatchingSpritesWithoutDuplicating() throws {
    let legacyCPU = makeLegacySprite(name: "CPU", metrics: ["cpu.usage"])
    let legacyRAM = makeLegacySprite(name: "RAM", metrics: ["memory.usage"])
    let legacyBattery = makeLegacySprite(name: "Battery", metrics: ["battery.charge"])
    let existing = [legacyCPU, legacyRAM, legacyBattery]

    let minimalPreset = try #require(StarterProfilePreset.preset("minimal"))
    let minimal = MenuBarProfileEngine.createProfile(from: minimalPreset, existingSprites: existing, metric: catalogMetric)
    #expect(minimal.addedSprites.isEmpty)
    #expect(minimal.profile.leftSpriteIDs.isEmpty)
    #expect(minimal.profile.rightSpriteIDs == [legacyCPU.id, legacyRAM.id, legacyBattery.id])
    #expect(minimal.profile.leftStripEnabled == false)

    // Developer preset reuses CPU, RAM, Battery and creates only the 4 missing sprites.
    let devPreset = try #require(StarterProfilePreset.preset("developer"))
    let dev = MenuBarProfileEngine.createProfile(from: devPreset, existingSprites: existing, metric: catalogMetric)
    #expect(dev.addedSprites.count == 4)
    #expect(dev.profile.leftSpriteIDs.count == 3)
    #expect(dev.profile.rightSpriteIDs.count == 4)
    #expect(dev.profile.rightSpriteIDs.contains(legacyCPU.id))
    #expect(dev.profile.rightSpriteIDs.contains(legacyRAM.id))
    #expect(dev.profile.rightSpriteIDs.contains(legacyBattery.id))
    #expect(dev.profile.leftStripEnabled == true)
}

@Test func reorderBarSpritesMovesAcrossSidesDeduplicatesAndAutoEnablesLeftStrip() {
    let a = makeLegacySprite(name: "A", metrics: ["cpu.usage"])
    let b = makeLegacySprite(name: "B", metrics: ["memory.usage"])
    let c = makeLegacySprite(name: "C", metrics: ["battery.charge"])
    let dangling = UUID()

    let initial = MenuBarProfile(name: "Work", leftSpriteIDs: [], rightSpriteIDs: [a.id, b.id, c.id], leftStripEnabled: false)
    let result = MenuBarProfileEngine.reordered(
        sprites: [a, b, c],
        leftIDs: [c.id, dangling, c.id],
        rightIDs: [b.id, c.id], // c.id already in left -> deduplicated out of right
        backgroundIDs: [],
        profile: initial
    )

    #expect(result.profile.leftSpriteIDs == [c.id])
    #expect(result.profile.rightSpriteIDs == [b.id])
    #expect(result.profile.leftStripEnabled == true)
    #expect(result.sprites.map(\.id) == [c.id, b.id, a.id])

    let byID = Dictionary(uniqueKeysWithValues: result.sprites.map { ($0.id, $0) })
    #expect(byID[c.id]?.showInMenuBar == true && byID[c.id]?.enabled == true)
    #expect(byID[b.id]?.showInMenuBar == true && byID[b.id]?.enabled == true)
    #expect(byID[a.id]?.showInMenuBar == false && byID[a.id]?.enabled == false)
}

@Test func uniqueProfileNameAvoidsCollisionsCaseInsensitively() {
    #expect(MenuBarProfileEngine.uniqueProfileName("Minimal", existing: ["Default"]) == "Minimal")
    #expect(MenuBarProfileEngine.uniqueProfileName("minimal", existing: ["Default", "Minimal"]) == "minimal 2")
    #expect(MenuBarProfileEngine.uniqueProfileName("Minimal", existing: ["Minimal", "Minimal 2"]) == "Minimal 3")
    #expect(MenuBarProfileEngine.uniqueProfileName("   ", existing: []) == "Profile")
}
