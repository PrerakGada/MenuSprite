import AgentProtocol
import Foundation
import SpriteSpec
import SystemMonitoring

/// Constants for MenuSprite's portable `.menusprite` document format (version 1).
public enum SpriteBundleFormat {
    public static let version = 1
    public static let fileExtension = "menusprite"
    public static let utTypeIdentifier = "in.prerakgada.menusprite.document"
    public static let mimeType = "application/vnd.menusprite+json"
    /// Hard cap enforced before JSON parsing so oversized or malicious files are rejected early.
    public static let maxBundleBytes = 4 * 1024 * 1024
    /// Maximum number of sprites carried in a single pack or profile bundle.
    public static let maxSpritesPerBundle = 30
    /// Maximum tags allowed in bundle metadata.
    public static let maxTags = 8
    /// Maximum characters kept for a bundle summary.
    public static let maxSummaryLength = 240
}

/// What a `.menusprite` document contains.
/// Omitting `"kind"` defaults to `.sprite`, making every raw `SpriteSpec` v1 JSON a valid `.menusprite` file.
public enum SpriteBundleKind: String, Codable, Sendable, CaseIterable {
    case sprite
    case pack
    case profile
}

/// Attribution for a shared sprite, pack, or profile.
public struct SpriteBundleAuthor: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var handle: String?
    public var url: String?

    public init(name: String, handle: String? = nil, url: String? = nil) {
        self.name = name
        self.handle = handle
        self.url = url
    }
}

/// Optional discovery, attribution, and compatibility metadata carried in a `.menusprite` file.
public struct SpriteBundleMeta: Codable, Sendable, Equatable, Hashable {
    /// Stable community slug (for example `"menusprite/github-prs"`).
    public var id: String?
    /// Display title for a pack or profile (for a single sprite, defaults to the sprite's `name`).
    public var title: String?
    public var summary: String?
    public var author: SpriteBundleAuthor?
    /// Semantic version string (for example `"1.0.0"`).
    public var version: String?
    /// Category slug (for example `"developer"`, `"system"`, `"ai"`, `"network"`, `"productivity"`).
    public var category: String?
    public var tags: [String]?
    public var license: String?
    public var homepage: String?
    public var minAppVersion: String?
    /// ISO-8601 timestamp.
    public var createdAt: String?
    /// Human-readable external CLI tools or permissions this bundle expects (for example `["gh", "python3"]`).
    public var requires: [String]?

    public init(
        id: String? = nil,
        title: String? = nil,
        summary: String? = nil,
        author: SpriteBundleAuthor? = nil,
        version: String? = nil,
        category: String? = nil,
        tags: [String]? = nil,
        license: String? = nil,
        homepage: String? = nil,
        minAppVersion: String? = nil,
        createdAt: String? = nil,
        requires: [String]? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.author = author
        self.version = version
        self.category = category
        self.tags = tags
        self.license = license
        self.homepage = homepage
        self.minAppVersion = minAppVersion
        self.createdAt = createdAt
        self.requires = requires
    }
}

/// Static stand-in values bundled with a sprite so Import Review & Discover can render a crisp preview
/// without running any shell commands. Uses the same scalar value model as `AgentRender.StandIns`.
public struct SpritePreviewSnapshot: Codable, Sendable, Equatable {
    public var values: [String: JSONValue]
    public var notes: String?
    public var appearance: String?

    public init(values: [String: JSONValue] = [:], notes: String? = nil, appearance: String? = nil) {
        self.values = values
        self.notes = notes
        self.appearance = appearance
    }

    public var isEmpty: Bool { values.isEmpty && (notes?.isEmpty ?? true) && (appearance?.isEmpty ?? true) }
}

/// Portable menu bar layout settings carried by `kind == "profile"` bundles.
/// Uses portable `slot` keys instead of machine-local sprite UUIDs.
public struct SpriteProfilePayload: Codable, Sendable, Equatable {
    public var name: String
    public var icon: String?
    public var leftStripEnabled: Bool?
    public var leftStripBackground: String?
    public var leftStripReveal: String?
    public var menuBarSpacing: String?
    public var leftOrder: [String]
    public var rightOrder: [String]
    public var backgroundOrder: [String]?

    public init(
        name: String,
        icon: String? = nil,
        leftStripEnabled: Bool? = nil,
        leftStripBackground: String? = nil,
        leftStripReveal: String? = nil,
        menuBarSpacing: String? = nil,
        leftOrder: [String] = [],
        rightOrder: [String] = [],
        backgroundOrder: [String]? = nil
    ) {
        self.name = name
        self.icon = icon
        self.leftStripEnabled = leftStripEnabled
        self.leftStripBackground = leftStripBackground
        self.leftStripReveal = leftStripReveal
        self.menuBarSpacing = menuBarSpacing
        self.leftOrder = leftOrder
        self.rightOrder = rightOrder
        self.backgroundOrder = backgroundOrder
    }
}

/// One sprite inside a `.menusprite` bundle, paired with its portable slot identifier and optional preview.
public struct BundledSprite: Sendable, Equatable {
    /// Portable identifier unique within the bundle (never a machine UUID).
    public var slot: String
    /// Clean `SpriteSpec` v1 JSON object (envelope keys and local UUID stripped).
    public var spec: JSONValue
    /// Optional per-sprite static preview values.
    public var preview: SpritePreviewSnapshot?

    public init(slot: String, spec: JSONValue, preview: SpritePreviewSnapshot? = nil) {
        self.slot = slot
        self.spec = spec
        self.preview = preview
    }

    /// The sprite's display name declared in its spec.
    public var name: String {
        spec["name"]?.string ?? slot
    }

    /// The SF Symbol name declared in its spec.
    public var icon: String {
        spec["icon"]?.string ?? "sparkles"
    }

    /// The embedded text files declared in its spec, if any.
    public var files: [String: String] {
        guard let members = spec["files"]?.members else { return [:] }
        var result: [String: String] = [:]
        for member in members {
            if let text = member.value.string {
                result[member.key] = text
            }
        }
        return result
    }
}

/// A compiled sprite from a bundle, ready for static preview rendering or installation.
public struct CompiledBundleSprite: Sendable {
    public var slot: String
    public var compiled: CompiledSprite
    public var preview: SpritePreviewSnapshot?
    public var diagnostics: [SpecDiagnostic]

    public init(slot: String, compiled: CompiledSprite, preview: SpritePreviewSnapshot? = nil, diagnostics: [SpecDiagnostic] = []) {
        self.slot = slot
        self.compiled = compiled
        self.preview = preview
        self.diagnostics = diagnostics
    }
}

/// Errors thrown while decoding or encoding a `.menusprite` bundle.
public enum SpriteBundleError: Error, Sendable, Equatable, CustomStringConvertible {
    case fileTooLarge(bytes: Int, limit: Int)
    case emptyDocument
    case invalidJSON(String)
    case notAnObject
    case unsupportedVersion(String)
    case invalidKind(String)
    case invalidField(path: String, reason: String)
    case emptySprites
    case tooManySprites(count: Int, limit: Int)
    case missingProfile

    public var description: String {
        switch self {
        case .fileTooLarge(let bytes, let limit):
            return "File is \(bytes / 1024) KiB, exceeding the \(limit / (1024 * 1024)) MiB limit for .menusprite files."
        case .emptyDocument:
            return "The .menusprite file is empty."
        case .invalidJSON(let message):
            return message
        case .notAnObject:
            return "A .menusprite file must be a JSON object."
        case .unsupportedVersion(let found):
            return "Unsupported .menusprite format version \(found); this MenuSprite reads version \(SpriteBundleFormat.version)."
        case .invalidKind(let found):
            return "Unknown .menusprite kind “\(found)”. Expected sprite, pack, or profile."
        case .invalidField(let path, let reason):
            return "\(path): \(reason)"
        case .emptySprites:
            return "A pack or profile must include at least one sprite."
        case .tooManySprites(let count, let limit):
            return "Bundle carries \(count) sprites; the maximum per .menusprite file is \(limit)."
        case .missingProfile:
            return "A profile bundle requires a \"profile\" object with its name and ordering."
        }
    }
}

/// Unified portable `.menusprite` document supporting single sprites, packs, full menu bar profiles,
/// and raw `SpriteSpec` v1 JSON files.
public struct SpriteBundle: Sendable, Equatable {
    public var version: Int
    public var kind: SpriteBundleKind
    public var meta: SpriteBundleMeta?
    public var preview: SpritePreviewSnapshot?
    public var profile: SpriteProfilePayload?
    public var sprites: [BundledSprite]

    public init(
        version: Int = SpriteBundleFormat.version,
        kind: SpriteBundleKind = .sprite,
        meta: SpriteBundleMeta? = nil,
        preview: SpritePreviewSnapshot? = nil,
        profile: SpriteProfilePayload? = nil,
        sprites: [BundledSprite]
    ) {
        self.version = version
        self.kind = kind
        self.meta = meta
        self.preview = preview
        self.profile = profile
        self.sprites = sprites
    }

    /// Best human-readable title for this bundle.
    public var displayTitle: String {
        if let title = meta?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let profileName = profile?.name.trimmingCharacters(in: .whitespacesAndNewlines), !profileName.isEmpty {
            return profileName
        }
        return sprites.first?.name ?? "MenuSprite Bundle"
    }

    /// Suggested filename stem (`<slug>.menusprite`).
    public var suggestedFilename: String {
        "\(Self.slug(from: displayTitle)).\(SpriteBundleFormat.fileExtension)"
    }

    // MARK: - Decoding

    /// Decodes a `.menusprite` document from UTF-8 JSON bytes, enforcing the 4 MiB size cap first.
    public static func decode(_ data: Data) throws -> SpriteBundle {
        guard data.count <= SpriteBundleFormat.maxBundleBytes else {
            throw SpriteBundleError.fileTooLarge(bytes: data.count, limit: SpriteBundleFormat.maxBundleBytes)
        }
        guard !String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SpriteBundleError.emptyDocument
        }
        let json: JSONValue
        do {
            json = try JSONValue.parse(data)
        } catch let error as JSONParseError {
            throw SpriteBundleError.invalidJSON(error.description)
        }
        return try decode(json)
    }

    /// Decodes a `.menusprite` document from a UTF-8 JSON string.
    public static func decode(_ text: String) throws -> SpriteBundle {
        try decode(Data(text.utf8))
    }

    /// Decodes a `.menusprite` document from a parsed `JSONValue`.
    /// Accepts both wrapped `.menusprite` bundles (`sprite`, `pack`, `profile`) and raw `SpriteSpec` v1 JSON.
    public static func decode(_ json: JSONValue) throws -> SpriteBundle {
        guard let members = json.members else { throw SpriteBundleError.notAnObject }

        // Version check
        guard let rawVersion = json["menusprite"] else {
            throw SpriteBundleError.invalidField(path: "menusprite", reason: "Missing \"menusprite\": 1 format version.")
        }
        guard let versionNumber = rawVersion.number, versionNumber == Double(SpriteBundleFormat.version) else {
            throw SpriteBundleError.unsupportedVersion(rawVersion.serialized())
        }

        // Kind (defaults to `.sprite` when omitted, keeping 100% raw SpriteSpec v1 compatibility)
        let kind: SpriteBundleKind
        if let rawKind = json["kind"], !rawKind.isNull {
            guard let text = rawKind.string else {
                throw SpriteBundleError.invalidField(path: "kind", reason: "Must be \"sprite\", \"pack\", or \"profile\".")
            }
            guard let parsed = SpriteBundleKind(rawValue: text.lowercased()) else {
                throw SpriteBundleError.invalidKind(text)
            }
            kind = parsed
        } else {
            kind = .sprite
        }

        let meta = try decodeMeta(json["meta"])
        let topPreview = try decodePreview(json["preview"], path: "preview")

        switch kind {
        case .sprite:
            let cleanedSpec = stripEnvelopeAndLocalID(from: members)
            try validateEmbeddedFiles(in: cleanedSpec, path: "files")
            let slot = Self.slug(from: cleanedSpec["name"]?.string ?? meta?.id ?? "sprite")
            let bundled = BundledSprite(slot: slot, spec: cleanedSpec, preview: topPreview)
            return SpriteBundle(
                version: SpriteBundleFormat.version,
                kind: .sprite,
                meta: meta,
                preview: topPreview,
                profile: nil,
                sprites: [bundled]
            )

        case .pack, .profile:
            var profilePayload: SpriteProfilePayload?
            if kind == .profile {
                guard let rawProfile = json["profile"], !rawProfile.isNull else {
                    throw SpriteBundleError.missingProfile
                }
                profilePayload = try decodeProfile(rawProfile)
            }
            let sprites = try decodeSpriteList(json["sprites"])
            return SpriteBundle(
                version: SpriteBundleFormat.version,
                kind: kind,
                meta: meta,
                preview: topPreview,
                profile: profilePayload,
                sprites: sprites
            )
        }
    }

    // MARK: - Encoding

    /// Serializes this bundle to UTF-8 JSON bytes (pretty-printed by default).
    public func encode(pretty: Bool = true) throws -> Data {
        let data = Data((jsonValue().serialized(pretty: pretty) + "\n").utf8)
        guard data.count <= SpriteBundleFormat.maxBundleBytes else {
            throw SpriteBundleError.fileTooLarge(bytes: data.count, limit: SpriteBundleFormat.maxBundleBytes)
        }
        return data
    }

    /// Builds an ordered `JSONValue` representation preserving readable key order.
    public func jsonValue() -> JSONValue {
        switch kind {
        case .sprite:
            var members: [JSONMember] = [
                JSONMember("menusprite", .number(Double(version))),
                JSONMember("kind", .string(SpriteBundleKind.sprite.rawValue)),
            ]
            if let metaJSON = Self.encodeMeta(meta) {
                members.append(JSONMember("meta", metaJSON))
            }
            let effectivePreview = preview ?? sprites.first?.preview
            if let previewJSON = Self.encodePreview(effectivePreview) {
                members.append(JSONMember("preview", previewJSON))
            }
            if let spriteMembers = sprites.first?.spec.members {
                for member in spriteMembers where !Self.envelopeKeys.contains(member.key) && member.key != "menusprite" && member.key != "id" {
                    members.append(member)
                }
            }
            return .object(members)

        case .pack, .profile:
            var members: [JSONMember] = [
                JSONMember("menusprite", .number(Double(version))),
                JSONMember("kind", .string(kind.rawValue)),
            ]
            if let metaJSON = Self.encodeMeta(meta) {
                members.append(JSONMember("meta", metaJSON))
            }
            if let previewJSON = Self.encodePreview(preview) {
                members.append(JSONMember("preview", previewJSON))
            }
            if kind == .profile, let profile, let profileJSON = try? JSONValue(encoding: profile) {
                members.append(JSONMember("profile", profileJSON))
            }
            let encodedSprites: [JSONValue] = sprites.map { item in
                var itemMembers: [JSONMember] = [JSONMember("slot", .string(item.slot))]
                if let itemPreview = Self.encodePreview(item.preview) {
                    itemMembers.append(JSONMember("preview", itemPreview))
                }
                if let specMembers = item.spec.members {
                    for member in specMembers where !Self.envelopeKeys.contains(member.key) && member.key != "id" && member.key != "slot" {
                        itemMembers.append(member)
                    }
                }
                return .object(itemMembers)
            }
            members.append(JSONMember("sprites", .array(encodedSprites)))
            return .object(members)
        }
    }

    // MARK: - Export Builders

    /// Exports a single saved sprite to a portable `.menusprite` bundle.
    /// Strips machine-local UUIDs and `CommandSource.directory` paths so the file imports cleanly on any Mac.
    public static func exportSprite(
        _ config: SpriteConfiguration,
        side: SpriteSide = .right,
        files: [String: String] = [:],
        environment: SpecEnvironment,
        meta: SpriteBundleMeta? = nil,
        preview: SpritePreviewSnapshot? = nil
    ) -> SpriteBundle {
        let emitted = SpriteSpecFormat.emit(config, side: side, files: files, environment: environment)
        let portableSpec = stripLocalID(from: emitted)
        let cleanPreview = preview.flatMap { $0.isEmpty ? nil : $0 }
        let slot = slug(from: config.name)
        return SpriteBundle(
            version: SpriteBundleFormat.version,
            kind: .sprite,
            meta: meta,
            preview: cleanPreview,
            profile: nil,
            sprites: [BundledSprite(slot: slot, spec: portableSpec, preview: cleanPreview)]
        )
    }

    /// Exports a collection of sprites as a shareable `kind: "pack"` bundle.
    public static func exportPack(
        sprites: [(config: SpriteConfiguration, side: SpriteSide, files: [String: String], preview: SpritePreviewSnapshot?)],
        environment: SpecEnvironment,
        meta: SpriteBundleMeta
    ) -> SpriteBundle {
        var usedSlots: Set<String> = []
        let bundled: [BundledSprite] = sprites.prefix(SpriteBundleFormat.maxSpritesPerBundle).map { entry in
            let emitted = SpriteSpecFormat.emit(entry.config, side: entry.side, files: entry.files, environment: environment)
            let portableSpec = stripLocalID(from: emitted)
            let slot = uniqueSlot(base: slug(from: entry.config.name), used: &usedSlots)
            let cleanPreview = entry.preview.flatMap { $0.isEmpty ? nil : $0 }
            return BundledSprite(slot: slot, spec: portableSpec, preview: cleanPreview)
        }
        return SpriteBundle(
            version: SpriteBundleFormat.version,
            kind: .pack,
            meta: meta,
            preview: nil,
            profile: nil,
            sprites: bundled
        )
    }

    /// Exports a full menu bar profile layout and its sprites as a portable `kind: "profile"` bundle.
    public static func exportProfile(
        profile: SpriteProfilePayload,
        sprites: [(slot: String, config: SpriteConfiguration, side: SpriteSide, files: [String: String], preview: SpritePreviewSnapshot?)],
        environment: SpecEnvironment,
        meta: SpriteBundleMeta? = nil
    ) -> SpriteBundle {
        var usedSlots: Set<String> = []
        let bundled: [BundledSprite] = sprites.prefix(SpriteBundleFormat.maxSpritesPerBundle).map { entry in
            let emitted = SpriteSpecFormat.emit(entry.config, side: entry.side, files: entry.files, environment: environment)
            let portableSpec = stripLocalID(from: emitted)
            let desired = entry.slot.trimmingCharacters(in: .whitespacesAndNewlines)
            let slot = uniqueSlot(base: desired.isEmpty ? slug(from: entry.config.name) : desired, used: &usedSlots)
            let cleanPreview = entry.preview.flatMap { $0.isEmpty ? nil : $0 }
            return BundledSprite(slot: slot, spec: portableSpec, preview: cleanPreview)
        }
        return SpriteBundle(
            version: SpriteBundleFormat.version,
            kind: .profile,
            meta: meta,
            preview: nil,
            profile: profile,
            sprites: bundled
        )
    }

    // MARK: - Compilation (Zero Execution)

    /// Compiles every sprite in this bundle through `SpriteSpecFormat.compile` without writing files or running commands.
    public func compileAll(
        environment: SpecEnvironment,
        existingBySlot: [String: SpriteConfiguration] = [:]
    ) -> (sprites: [CompiledBundleSprite], diagnostics: [SpecDiagnostic]) {
        var compiledList: [CompiledBundleSprite] = []
        var allDiagnostics: [SpecDiagnostic] = []
        for (index, item) in sprites.enumerated() {
            let prefix = kind == .sprite ? "" : "sprites[\(index)]"
            let (compiled, diagnostics) = SpriteSpecFormat.compile(
                item.spec,
                existing: existingBySlot[item.slot],
                environment: environment
            )
            let scoped = diagnostics.map { diag in
                guard !prefix.isEmpty else { return diag }
                let path = diag.path.isEmpty ? prefix : "\(prefix).\(diag.path)"
                return SpecDiagnostic(diag.severity, path, diag.message, hint: diag.hint)
            }
            allDiagnostics.append(contentsOf: scoped)
            if let compiled {
                compiledList.append(CompiledBundleSprite(
                    slot: item.slot,
                    compiled: compiled,
                    preview: item.preview ?? (kind == .sprite ? preview : nil),
                    diagnostics: scoped
                ))
            }
        }
        if kind == .profile, let profile {
            let knownSlots = Set(sprites.map(\.slot))
            for slot in profile.leftOrder + profile.rightOrder + (profile.backgroundOrder ?? []) {
                if !knownSlots.contains(slot) {
                    allDiagnostics.append(.warning("profile", "Profile references unknown sprite slot “\(slot)”."))
                }
            }
        }
        return (compiledList, allDiagnostics)
    }

    // MARK: - Helpers

    /// Converts a sprite or bundle name into a safe lowercase filename/slot slug.
    public static func slug(from name: String) -> String {
        var result = ""
        var lastWasDash = false
        for scalar in name.lowercased().unicodeScalars {
            if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        let trimmed = String(result.prefix(48))
        return trimmed.isEmpty ? "sprite" : trimmed
    }

    private static func uniqueSlot(base: String, used: inout Set<String>) -> String {
        let clean = slug(from: base)
        var candidate = clean
        var index = 2
        while !used.insert(candidate).inserted {
            candidate = "\(clean)-\(index)"
            index += 1
        }
        return candidate
    }

    private static let envelopeKeys: Set<String> = ["kind", "meta", "preview", "profile", "sprites"]

    /// Removes envelope-only keys and machine-local `id` so `SpriteSpecFormat.compile` sees a clean spec.
    private static func stripEnvelopeAndLocalID(from members: [JSONMember]) -> JSONValue {
        var kept: [JSONMember] = []
        var hasVersion = false
        for member in members {
            if envelopeKeys.contains(member.key) || member.key == "id" || member.key == "slot" { continue }
            if member.key == "menusprite" { hasVersion = true }
            kept.append(member)
        }
        if !hasVersion {
            kept.insert(JSONMember("menusprite", .number(Double(SpriteBundleFormat.version))), at: 0)
        }
        return .object(kept)
    }

    private static func stripLocalID(from spec: JSONValue) -> JSONValue {
        guard let members = spec.members else { return spec }
        return .object(members.filter { $0.key != "id" })
    }

    private static func decodeMeta(_ raw: JSONValue?) throws -> SpriteBundleMeta? {
        guard let raw, !raw.isNull else { return nil }
        guard raw.members != nil else {
            throw SpriteBundleError.invalidField(path: "meta", reason: "Expected a JSON object.")
        }
        do {
            var meta = try raw.decode(SpriteBundleMeta.self)
            if let summary = meta.summary, summary.count > SpriteBundleFormat.maxSummaryLength {
                meta.summary = String(summary.prefix(SpriteBundleFormat.maxSummaryLength))
            }
            if let tags = meta.tags, tags.count > SpriteBundleFormat.maxTags {
                meta.tags = Array(tags.prefix(SpriteBundleFormat.maxTags))
            }
            return meta
        } catch {
            throw SpriteBundleError.invalidField(path: "meta", reason: "Invalid metadata object: \(error.localizedDescription)")
        }
    }

    private static func decodePreview(_ raw: JSONValue?, path: String) throws -> SpritePreviewSnapshot? {
        guard let raw, !raw.isNull else { return nil }
        guard raw.members != nil else {
            throw SpriteBundleError.invalidField(path: path, reason: "Expected a JSON object.")
        }
        var values: [String: JSONValue] = [:]
        if let rawValues = raw["values"], !rawValues.isNull {
            guard let members = rawValues.members else {
                throw SpriteBundleError.invalidField(path: "\(path).values", reason: "Expected an object mapping value IDs to scalar values.")
            }
            for member in members {
                switch member.value {
                case .number, .string, .bool, .null:
                    values[member.key] = member.value
                case .array, .object:
                    throw SpriteBundleError.invalidField(
                        path: "\(path).values.\(member.key)",
                        reason: "Preview values must be numbers, strings, booleans, or null."
                    )
                }
            }
        }
        let notes = raw["notes"]?.string
        let appearance = raw["appearance"]?.string
        let snapshot = SpritePreviewSnapshot(values: values, notes: notes, appearance: appearance)
        return snapshot.isEmpty ? nil : snapshot
    }

    private static func decodeProfile(_ raw: JSONValue) throws -> SpriteProfilePayload {
        guard raw.members != nil else {
            throw SpriteBundleError.invalidField(path: "profile", reason: "Expected a JSON object.")
        }
        do {
            let payload = try raw.decode(SpriteProfilePayload.self)
            guard !payload.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SpriteBundleError.invalidField(path: "profile.name", reason: "Profile name cannot be empty.")
            }
            return payload
        } catch let error as SpriteBundleError {
            throw error
        } catch {
            throw SpriteBundleError.invalidField(path: "profile", reason: "Invalid profile payload: \(error.localizedDescription)")
        }
    }

    private static func decodeSpriteList(_ raw: JSONValue?) throws -> [BundledSprite] {
        guard let raw, let items = raw.items else {
            throw SpriteBundleError.invalidField(path: "sprites", reason: "Expected a JSON array of sprites.")
        }
        guard !items.isEmpty else { throw SpriteBundleError.emptySprites }
        guard items.count <= SpriteBundleFormat.maxSpritesPerBundle else {
            throw SpriteBundleError.tooManySprites(count: items.count, limit: SpriteBundleFormat.maxSpritesPerBundle)
        }
        var usedSlots: Set<String> = []
        var result: [BundledSprite] = []
        for (index, item) in items.enumerated() {
            let path = "sprites[\(index)]"
            guard let members = item.members else {
                throw SpriteBundleError.invalidField(path: path, reason: "Each sprite entry must be a JSON object.")
            }
            let itemPreview = try decodePreview(item["preview"], path: "\(path).preview")
            // Accept either inline sprite spec keys or nested `"spec": {...}` form.
            let specSourceMembers: [JSONMember]
            if let nested = item["spec"]?.members {
                specSourceMembers = nested
            } else {
                specSourceMembers = members
            }
            let spec = stripEnvelopeAndLocalID(from: specSourceMembers)
            try validateEmbeddedFiles(in: spec, path: "\(path).files")
            let rawSlot = item["slot"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            let slotBase = (rawSlot?.isEmpty == false ? rawSlot! : nil) ?? spec["name"]?.string ?? "sprite-\(index + 1)"
            let slot = uniqueSlot(base: slotBase, used: &usedSlots)
            result.append(BundledSprite(slot: slot, spec: spec, preview: itemPreview))
        }
        return result
    }

    /// Enforces `SpriteFolders` naming, count, case-collision, and 256 KiB per-file limits at bundle decode time.
    private static func validateEmbeddedFiles(in spec: JSONValue, path: String) throws {
        guard let rawFiles = spec["files"], !rawFiles.isNull else { return }
        guard let members = rawFiles.members else {
            throw SpriteBundleError.invalidField(path: path, reason: "files must be an object mapping file names to UTF-8 text.")
        }
        if members.count > SpriteFolders.maximumFiles {
            throw SpriteBundleError.invalidField(path: path, reason: "At most \(SpriteFolders.maximumFiles) files per sprite.")
        }
        var seenLower: Set<String> = []
        for member in members {
            guard SpriteFolders.isValidName(member.key) else {
                throw SpriteBundleError.invalidField(path: "\(path).\(member.key)", reason: "Invalid file name; use ASCII letters, digits, ., _, - and no leading dot.")
            }
            guard seenLower.insert(member.key.lowercased()).inserted else {
                throw SpriteBundleError.invalidField(path: "\(path).\(member.key)", reason: "Duplicate file name differing only by case.")
            }
            guard let text = member.value.string else {
                throw SpriteBundleError.invalidField(path: "\(path).\(member.key)", reason: "File content must be UTF-8 text.")
            }
            if text.utf8.count > SpriteFolders.maximumFileBytes {
                throw SpriteBundleError.invalidField(path: "\(path).\(member.key)", reason: "File exceeds \(SpriteFolders.maximumFileBytes / 1024) KiB limit.")
            }
        }
    }

    private static func encodeMeta(_ meta: SpriteBundleMeta?) -> JSONValue? {
        guard let meta else { return nil }
        var members: [JSONMember] = []
        if let v = meta.id { members.append(JSONMember("id", .string(v))) }
        if let v = meta.title { members.append(JSONMember("title", .string(v))) }
        if let v = meta.summary { members.append(JSONMember("summary", .string(v))) }
        if let author = meta.author {
            var authorMembers = [JSONMember("name", .string(author.name))]
            if let handle = author.handle { authorMembers.append(JSONMember("handle", .string(handle))) }
            if let url = author.url { authorMembers.append(JSONMember("url", .string(url))) }
            members.append(JSONMember("author", .object(authorMembers)))
        }
        if let v = meta.version { members.append(JSONMember("version", .string(v))) }
        if let v = meta.category { members.append(JSONMember("category", .string(v))) }
        if let v = meta.tags, !v.isEmpty { members.append(JSONMember("tags", .array(v.map(JSONValue.string)))) }
        if let v = meta.license { members.append(JSONMember("license", .string(v))) }
        if let v = meta.homepage { members.append(JSONMember("homepage", .string(v))) }
        if let v = meta.minAppVersion { members.append(JSONMember("minAppVersion", .string(v))) }
        if let v = meta.createdAt { members.append(JSONMember("createdAt", .string(v))) }
        if let v = meta.requires, !v.isEmpty { members.append(JSONMember("requires", .array(v.map(JSONValue.string)))) }
        return members.isEmpty ? nil : .object(members)
    }

    private static func encodePreview(_ preview: SpritePreviewSnapshot?) -> JSONValue? {
        guard let preview, !preview.isEmpty else { return nil }
        var members: [JSONMember] = []
        if !preview.values.isEmpty {
            let sorted = preview.values.keys.sorted().map { JSONMember($0, preview.values[$0]!) }
            members.append(JSONMember("values", .object(sorted)))
        }
        if let notes = preview.notes, !notes.isEmpty { members.append(JSONMember("notes", .string(notes))) }
        if let appearance = preview.appearance, !appearance.isEmpty { members.append(JSONMember("appearance", .string(appearance))) }
        return members.isEmpty ? nil : .object(members)
    }
}
