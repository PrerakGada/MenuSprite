import Foundation

/// A named, switchable menu bar layout: which sprites appear on the Left Strip and Right Menu Bar,
/// their exact left-to-right order, which sprites stay active in the background, and optional
/// Left Strip and spacing preferences.
///
/// Sprites themselves remain in the shared library (`MonitoringStore.sprites`), keeping their
/// `SpriteFolders` files intact with zero duplication when switching profiles.
public struct MenuBarProfile: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var symbol: String
    public var summary: String
    /// Ordered left-to-right sprite IDs placed on the Left Strip.
    public var leftSpriteIDs: [UUID]
    /// Ordered left-to-right sprite IDs placed on the Right Menu Bar.
    public var rightSpriteIDs: [UUID]
    /// Sprite IDs kept enabled in the background (for boards/history) while hidden from the bar.
    public var backgroundSpriteIDs: [UUID]
    /// Optional Left Strip on/off override; nil preserves the current preference.
    public var leftStripEnabled: Bool?
    /// Optional Left Strip background raw value ("wallpaper", "glass", "black").
    public var leftStripBackground: String?
    /// Optional MenuBarSpacing preset raw value ("standard", "small", "verySmall", "none").
    public var spacingPreset: String?
    /// Built-in starter preset ID this profile was created from, if any.
    public var presetID: String?
    public var updatedAt: Date

    public init(id: UUID = UUID(), name: String, symbol: String = "menubar.rectangle", summary: String = "",
                leftSpriteIDs: [UUID] = [], rightSpriteIDs: [UUID] = [], backgroundSpriteIDs: [UUID] = [],
                leftStripEnabled: Bool? = nil, leftStripBackground: String? = nil, spacingPreset: String? = nil,
                presetID: String? = nil, updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.summary = summary
        self.leftSpriteIDs = leftSpriteIDs
        self.rightSpriteIDs = rightSpriteIDs
        self.backgroundSpriteIDs = backgroundSpriteIDs
        self.leftStripEnabled = leftStripEnabled
        self.leftStripBackground = leftStripBackground
        self.spacingPreset = spacingPreset
        self.presetID = presetID
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, symbol, summary, leftSpriteIDs, rightSpriteIDs, backgroundSpriteIDs
        case leftStripEnabled, leftStripBackground, spacingPreset, presetID, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Profile"
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "menubar.rectangle"
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        leftSpriteIDs = try c.decodeIfPresent([UUID].self, forKey: .leftSpriteIDs) ?? []
        rightSpriteIDs = try c.decodeIfPresent([UUID].self, forKey: .rightSpriteIDs) ?? []
        backgroundSpriteIDs = try c.decodeIfPresent([UUID].self, forKey: .backgroundSpriteIDs) ?? []
        leftStripEnabled = try c.decodeIfPresent(Bool.self, forKey: .leftStripEnabled)
        leftStripBackground = try c.decodeIfPresent(String.self, forKey: .leftStripBackground)
        spacingPreset = try c.decodeIfPresent(String.self, forKey: .spacingPreset)
        presetID = try c.decodeIfPresent(String.self, forKey: .presetID)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    /// All visible sprite IDs in bar order: left strip first, then right menu bar.
    public var visibleSpriteIDs: [UUID] { leftSpriteIDs + rightSpriteIDs }

    /// Every sprite ID that should remain enabled (sampling) while this profile is active.
    public var enabledSpriteIDs: Set<UUID> {
        Set(leftSpriteIDs).union(rightSpriteIDs).union(backgroundSpriteIDs)
    }

    /// Number of sprites visible in the menu bar for this profile.
    public var visibleCount: Int { leftSpriteIDs.count + rightSpriteIDs.count }

    /// Cleans metadata and ensures each sprite ID appears at most once across left, right and background.
    public mutating func normalize(validSpriteIDs: Set<UUID>? = nil) {
        name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        if name.isEmpty { name = "Profile" }
        symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        if symbol.isEmpty { symbol = "menubar.rectangle" }
        summary = String(summary.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))

        var seen: Set<UUID> = []
        func clean(_ ids: [UUID]) -> [UUID] {
            ids.filter { id in
                if let validSpriteIDs, !validSpriteIDs.contains(id) { return false }
                return seen.insert(id).inserted
            }
        }
        leftSpriteIDs = clean(leftSpriteIDs)
        rightSpriteIDs = clean(rightSpriteIDs)
        backgroundSpriteIDs = clean(backgroundSpriteIDs)
    }
}

/// A curated full-menu-bar layout that can be previewed or turned into a new `MenuBarProfile`.
public struct StarterProfilePreset: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let symbol: String
    public let summary: String
    public let leftTemplateIDs: [String]
    public let rightTemplateIDs: [String]
    public let leftStripEnabled: Bool
    public let leftStripBackground: String?
    public let spacingPreset: String?

    public init(id: String, name: String, symbol: String, summary: String,
                leftTemplateIDs: [String], rightTemplateIDs: [String],
                leftStripEnabled: Bool, leftStripBackground: String? = nil, spacingPreset: String? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.summary = summary
        self.leftTemplateIDs = leftTemplateIDs
        self.rightTemplateIDs = rightTemplateIDs
        self.leftStripEnabled = leftStripEnabled
        self.leftStripBackground = leftStripBackground
        self.spacingPreset = spacingPreset
    }

    public var allTemplateIDs: [String] { leftTemplateIDs + rightTemplateIDs }

    public static func preset(_ id: String?) -> StarterProfilePreset? {
        id.flatMap { wanted in all.first { $0.id == wanted } }
    }

    public static let all: [StarterProfilePreset] = [
        StarterProfilePreset(
            id: "developer",
            name: "Developer",
            symbol: "chevron.left.forwardslash.chevron.right",
            summary: "Network, fan and Claude session on the left strip; CPU bar, RAM, power and battery on the right.",
            leftTemplateIDs: ["network.bits", "heat.fanTemp", "ai.claudeSession"],
            rightTemplateIDs: ["cpu.barOnly", "memory.pressure", "power.precise", "battery.glyph"],
            leftStripEnabled: true,
            leftStripBackground: "wallpaper",
            spacingPreset: "verySmall"
        ),
        StarterProfilePreset(
            id: "minimal",
            name: "Minimal",
            symbol: "sparkles",
            summary: "Three quiet readings on the right side, with the left strip off for clean presentations.",
            leftTemplateIDs: [],
            rightTemplateIDs: ["cpu.bar", "memory.pressure", "battery.glyph"],
            leftStripEnabled: false,
            leftStripBackground: nil,
            spacingPreset: "small"
        ),
        StarterProfilePreset(
            id: "full",
            name: "Full Setup",
            symbol: "square.grid.2x2",
            summary: "Everything a heavy user watches: network, heat, AI limits, CPU, RAM, power, Wi-Fi, Bluetooth and battery.",
            leftTemplateIDs: ["network.bits", "heat.quiet", "ai.weeklyPair", "ai.claudeSession"],
            rightTemplateIDs: ["cpu.barOnly", "memory.pressure", "power.precise", "wifi.icon", "bluetooth.status", "battery.glyph"],
            leftStripEnabled: true,
            leftStripBackground: "wallpaper",
            spacingPreset: "none"
        ),
        StarterProfilePreset(
            id: "aiPowerUser",
            name: "AI Power User",
            symbol: "brain",
            summary: "Claude, Codex and Antigravity pace limits on the left alongside system load and battery.",
            leftTemplateIDs: ["ai.claudeSession", "ai.weeklyPair", "ai.antigravityPair", "network.bits"],
            rightTemplateIDs: ["cpu.barOnly", "memory.pressure", "power.system", "battery.glyph"],
            leftStripEnabled: true,
            leftStripBackground: "wallpaper",
            spacingPreset: "verySmall"
        ),
        StarterProfilePreset(
            id: "batteryThermal",
            name: "Battery & Thermal",
            symbol: "leaf",
            summary: "Low-overhead mobile setup focused on CPU heat, power draw and remaining battery time.",
            leftTemplateIDs: [],
            rightTemplateIDs: ["heat.cpuTemp", "power.system", "battery.timeLeft"],
            leftStripEnabled: false,
            leftStripBackground: nil,
            spacingPreset: "standard"
        )
    ]
}

/// Snapshot of Left Strip preferences passed across module boundaries (SystemMonitoring ↔ MenuSprite).
public struct LeftStripSnapshot: Sendable, Equatable {
    public var leftIDs: Set<UUID>
    public var enabled: Bool
    public var background: String?

    public init(leftIDs: Set<UUID> = [], enabled: Bool = true, background: String? = nil) {
        self.leftIDs = leftIDs
        self.enabled = enabled
        self.background = background
    }
}

/// The on-disk `monitoring.json` container.
///
/// Version 1: initial sprite list.
/// Version 2: seeded the battery item once.
/// Version 3: adds optional `profiles` and `activeProfileID` while keeping top-level `sprites` intact
/// so older builds can still read the sprite array.
public struct MonitoringSavedConfiguration: Codable, Sendable, Equatable {
    public static let currentVersion = 3

    public var version: Int
    public var sprites: [SpriteConfiguration]
    public var cachedMetrics: [Metric]?
    public var profiles: [MenuBarProfile]?
    public var activeProfileID: UUID?

    public init(version: Int = Self.currentVersion, sprites: [SpriteConfiguration],
                cachedMetrics: [Metric]? = nil, profiles: [MenuBarProfile]? = nil, activeProfileID: UUID? = nil) {
        self.version = version
        self.sprites = sprites
        self.cachedMetrics = cachedMetrics
        self.profiles = profiles
        self.activeProfileID = activeProfileID
    }

    enum CodingKeys: String, CodingKey {
        case version, sprites, cachedMetrics, profiles, activeProfileID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        sprites = try c.decode([SpriteConfiguration].self, forKey: .sprites)
        cachedMetrics = try c.decodeIfPresent([Metric].self, forKey: .cachedMetrics)
        profiles = try c.decodeIfPresent([MenuBarProfile].self, forKey: .profiles)
        activeProfileID = try c.decodeIfPresent(UUID.self, forKey: .activeProfileID)
    }
}

/// Outcome of loading and migrating `monitoring.json`.
public struct ProfileLoadResult: Sendable, Equatable {
    public var sprites: [SpriteConfiguration]
    public var cachedMetrics: [Metric]
    public var profiles: [MenuBarProfile]
    public var activeProfileID: UUID
    /// Set when the file was upgraded from an earlier version (v1/v2) or profiles were synthesized.
    public var migratedFromVersion: Int?
    /// Backup copy created before a v1/v2 → v3 profile migration, if written.
    public var backupURL: URL?

    public init(sprites: [SpriteConfiguration], cachedMetrics: [Metric], profiles: [MenuBarProfile],
                activeProfileID: UUID, migratedFromVersion: Int? = nil, backupURL: URL? = nil) {
        self.sprites = sprites
        self.cachedMetrics = cachedMetrics
        self.profiles = profiles
        self.activeProfileID = activeProfileID
        self.migratedFromVersion = migratedFromVersion
        self.backupURL = backupURL
    }
}

/// Pure, deterministic profile migration, switching, preset instantiation and bar reordering.
public enum MenuBarProfileEngine {
    /// Builds a `"Default"` profile reflecting the current sprites and Left Strip state.
    public static func synthesizeDefaultProfile(sprites: [SpriteConfiguration], leftStrip: LeftStripSnapshot,
                                                now: Date = Date()) -> MenuBarProfile {
        let visible = sprites.filter(\.showInMenuBar)
        let leftIDs = visible.filter { leftStrip.leftIDs.contains($0.id) }.map(\.id)
        let rightIDs = visible.filter { !leftStrip.leftIDs.contains($0.id) }.map(\.id)
        let backgroundIDs = sprites.filter { !$0.showInMenuBar && $0.enabled }.map(\.id)
        var profile = MenuBarProfile(
            name: "Default",
            symbol: "menubar.rectangle",
            summary: "Your saved menu bar layout.",
            leftSpriteIDs: leftIDs,
            rightSpriteIDs: rightIDs,
            backgroundSpriteIDs: backgroundIDs,
            leftStripEnabled: leftStrip.enabled,
            leftStripBackground: leftStrip.background,
            updatedAt: now
        )
        profile.normalize(validSpriteIDs: Set(sprites.map(\.id)))
        return profile
    }

    /// Loads `monitoring.json`, handling v1→v2 battery seeding and v2→v3 profile migration with backup.
    public static func loadConfiguration(from url: URL, leftStrip: LeftStripSnapshot,
                                         now: Date = Date()) throws -> ProfileLoadResult {
        let data = try Data(contentsOf: url)
        let saved = try JSONDecoder().decode(MonitoringSavedConfiguration.self, from: data)
        guard (1...MonitoringSavedConfiguration.currentVersion).contains(saved.version) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        var seenIDs: Set<UUID> = []
        var sprites = saved.sprites.filter { seenIDs.insert($0.id).inserted }.map { config in
            var copy = config
            copy.normalize()
            return copy
        }
        var migratedFrom: Int? = saved.version < MonitoringSavedConfiguration.currentVersion ? saved.version : nil
        if saved.version < 2, !sprites.contains(where: \.isBatteryItem) {
            sprites.append(.battery)
        }

        let validIDs = Set(sprites.map(\.id))
        var profiles: [MenuBarProfile]
        var backupURL: URL?

        if let savedProfiles = saved.profiles, !savedProfiles.isEmpty {
            var seenProfileIDs: Set<UUID> = []
            profiles = savedProfiles.filter { seenProfileIDs.insert($0.id).inserted }.map { profile in
                var copy = profile
                copy.normalize(validSpriteIDs: validIDs)
                return copy
            }
        } else {
            if FileManager.default.fileExists(atPath: url.path) {
                let stamp = backupStamp(for: now)
                let copy = url.deletingLastPathComponent()
                    .appendingPathComponent("monitoring.before-profiles-\(stamp).json")
                if (try? FileManager.default.copyItem(at: url, to: copy)) != nil {
                    backupURL = copy
                }
            }
            profiles = [synthesizeDefaultProfile(sprites: sprites, leftStrip: leftStrip, now: now)]
            migratedFrom = migratedFrom ?? saved.version
        }

        let activeID: UUID
        if let savedActive = saved.activeProfileID, profiles.contains(where: { $0.id == savedActive }) {
            activeID = savedActive
        } else {
            activeID = profiles[0].id
        }

        return ProfileLoadResult(
            sprites: sprites,
            cachedMetrics: saved.cachedMetrics ?? [],
            profiles: profiles,
            activeProfileID: activeID,
            migratedFromVersion: migratedFrom,
            backupURL: backupURL
        )
    }

    /// Applies `profile` to the sprite library:
    /// - Sprites in `leftSpriteIDs` or `rightSpriteIDs` become `showInMenuBar = true, enabled = true`.
    /// - Sprites in `backgroundSpriteIDs` become `showInMenuBar = false, enabled = true`.
    /// - All other sprites become `showInMenuBar = false, enabled = false` (0% sampling CPU).
    /// - Ordering becomes `leftSpriteIDs`, then `rightSpriteIDs`, then inactive sprites in prior order.
    public static func apply(profile: MenuBarProfile, to sprites: [SpriteConfiguration]) -> [SpriteConfiguration] {
        var normalized = profile
        normalized.normalize(validSpriteIDs: Set(sprites.map(\.id)))

        let leftSet = Set(normalized.leftSpriteIDs)
        let rightSet = Set(normalized.rightSpriteIDs)
        let visibleSet = leftSet.union(rightSet)
        let backgroundSet = Set(normalized.backgroundSpriteIDs)

        var byID: [UUID: SpriteConfiguration] = [:]
        byID.reserveCapacity(sprites.count)
        for var sprite in sprites {
            let visible = visibleSet.contains(sprite.id)
            sprite.showInMenuBar = visible
            sprite.enabled = visible || backgroundSet.contains(sprite.id)
            byID[sprite.id] = sprite
        }

        var ordered: [SpriteConfiguration] = []
        ordered.reserveCapacity(sprites.count)
        var placed: Set<UUID> = []
        for id in normalized.leftSpriteIDs + normalized.rightSpriteIDs {
            if let sprite = byID[id], placed.insert(id).inserted { ordered.append(sprite) }
        }
        for sprite in sprites where !placed.contains(sprite.id) {
            if let updated = byID[sprite.id] { ordered.append(updated) }
        }
        return ordered
    }

    /// Captures the current live sprite visibility, order and Left Strip placement back into `profile`.
    public static func syncActiveProfile(_ profile: MenuBarProfile, from sprites: [SpriteConfiguration],
                                         leftStrip: LeftStripSnapshot, now: Date = Date()) -> MenuBarProfile {
        var next = profile
        let visible = sprites.filter(\.showInMenuBar)
        next.leftSpriteIDs = visible.filter { leftStrip.leftIDs.contains($0.id) }.map(\.id)
        next.rightSpriteIDs = visible.filter { !leftStrip.leftIDs.contains($0.id) }.map(\.id)
        next.backgroundSpriteIDs = sprites.filter { !$0.showInMenuBar && $0.enabled }.map(\.id)
        next.leftStripEnabled = leftStrip.enabled
        next.leftStripBackground = leftStrip.background
        next.updatedAt = now
        next.normalize(validSpriteIDs: Set(sprites.map(\.id)))
        return next
    }

    /// Instantiates a `MenuBarProfile` from a `StarterProfilePreset`, semantically reusing existing
    /// sprites when they already display the same readings instead of creating duplicates.
    public static func createProfile(from preset: StarterProfilePreset, existingSprites: [SpriteConfiguration],
                                     metric: (String) -> Metric?, name: String? = nil,
                                     existingNames: [String] = [], now: Date = Date())
        -> (profile: MenuBarProfile, addedSprites: [SpriteConfiguration])
    {
        var usedIDs: Set<UUID> = []
        var addedSprites: [SpriteConfiguration] = []

        func resolve(_ templateID: String) -> UUID? {
            let available = existingSprites.filter { !usedIDs.contains($0.id) }
            if let reused = SpriteTemplates.bestMatch(for: templateID, in: available, includeVariants: true) {
                usedIDs.insert(reused.id)
                return reused.id
            }
            guard let template = SpriteTemplates.template(templateID) else { return nil }
            let created = template.make(metric: metric)
            usedIDs.insert(created.id)
            addedSprites.append(created)
            return created.id
        }

        let leftIDs = preset.leftTemplateIDs.compactMap(resolve)
        let rightIDs = preset.rightTemplateIDs.compactMap(resolve)
        let chosenName = name ?? uniqueProfileName(preset.name, existing: existingNames)

        var profile = MenuBarProfile(
            name: chosenName,
            symbol: preset.symbol,
            summary: preset.summary,
            leftSpriteIDs: leftIDs,
            rightSpriteIDs: rightIDs,
            backgroundSpriteIDs: [],
            leftStripEnabled: preset.leftStripEnabled,
            leftStripBackground: preset.leftStripBackground,
            spacingPreset: preset.spacingPreset,
            presetID: preset.id,
            updatedAt: now
        )
        let allIDs = Set(existingSprites.map(\.id)).union(addedSprites.map(\.id))
        profile.normalize(validSpriteIDs: allIDs)
        return (profile, addedSprites)
    }

    /// Updates the active profile's Left/Right/Background lists and returns the reordered sprites + profile.
    public static func reordered(sprites: [SpriteConfiguration], leftIDs: [UUID], rightIDs: [UUID],
                                 backgroundIDs: [UUID]? = nil, profile: MenuBarProfile,
                                 now: Date = Date()) -> (sprites: [SpriteConfiguration], profile: MenuBarProfile) {
        let validIDs = Set(sprites.map(\.id))
        var nextProfile = profile
        nextProfile.leftSpriteIDs = leftIDs
        nextProfile.rightSpriteIDs = rightIDs
        if let backgroundIDs {
            nextProfile.backgroundSpriteIDs = backgroundIDs
        }
        if !leftIDs.isEmpty {
            nextProfile.leftStripEnabled = true
        }
        nextProfile.updatedAt = now
        nextProfile.normalize(validSpriteIDs: validIDs)
        let nextSprites = apply(profile: nextProfile, to: sprites)
        return (nextSprites, nextProfile)
    }

    /// Produces a non-colliding profile name ("Minimal", "Minimal 2", …).
    public static func uniqueProfileName(_ base: String, existing: [String]) -> String {
        let trimmed = String(base.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let stem = trimmed.isEmpty ? "Profile" : trimmed
        let lower = Set(existing.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        if !lower.contains(stem.lowercased()) { return stem }
        var index = 2
        while true {
            let suffix = " \(index)"
            let candidate = String(stem.prefix(max(1, 40 - suffix.count))) + suffix
            if !lower.contains(candidate.lowercased()) { return candidate }
            index += 1
        }
    }

    private static func backupStamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        let secs = Int(date.timeIntervalSince1970) % 100_000
        return "\(formatter.string(from: date))-\(secs)"
    }
}
