import AgentProtocol
import Foundation
import SpriteSpec
import SystemMonitoring

/// 3-tier trust classification for imported sprites, packs, and profiles.
public enum TrustTier: Int, Codable, Sendable, Comparable, CaseIterable {
    /// Readings, fixed text, and built-in panels only: zero shell commands and zero files.
    case safe = 0
    /// Runs at least one shell command or carries embedded script files.
    case scripted = 1
    /// Multi-sprite pack or full menu bar profile (review per-sprite badges).
    case profileOrPack = 2

    public static func < (lhs: TrustTier, rhs: TrustTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .safe: "Readings only · No scripts"
        case .scripted: "Runs commands or scripts"
        case .profileOrPack: "Multiple sprites"
        }
    }
}

/// Where a shell command lives inside a sprite.
public enum CommandSurface: String, Codable, Sendable, CaseIterable {
    case scheduledValue
    case boardScript
    case boardBlocks
    case clickAction
    case toggleAction

    public var label: String {
        switch self {
        case .scheduledValue: "Scheduled value"
        case .boardScript: "Board script rows"
        case .boardBlocks: "Board script blocks"
        case .clickAction: "Click action"
        case .toggleAction: "Toggle switch"
        }
    }
}

/// One verbatim shell command discovered during a static audit.
public struct AuditedCommand: Codable, Sendable, Equatable, Hashable {
    public var command: String
    public var surface: CommandSurface
    public var label: String
    public var interval: Double?
    public var background: Bool

    public init(command: String, surface: CommandSurface, label: String, interval: Double? = nil, background: Bool = false) {
        self.command = command
        self.surface = surface
        self.label = label
        self.interval = interval
        self.background = background
    }

    public var summaryLine: String {
        let cadence: String
        if let interval {
            let whole = Int(interval)
            let formatted = whole % 3600 == 0 ? "\(whole / 3600)h" : whole % 60 == 0 ? "\(whole / 60)m" : "\(whole)s"
            cadence = " · every \(formatted)\(background ? " (background)" : "")"
        } else {
            cadence = " · \(surface.label.lowercased())"
        }
        return "\(command)\(cadence)"
    }
}

/// One embedded file carried by a sprite.
public struct AuditedFile: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var bytes: Int
    public var isExecutable: Bool
    public var content: String

    public init(name: String, content: String) {
        self.name = name
        self.bytes = content.utf8.count
        self.isExecutable = content.hasPrefix("#!")
        self.content = content
    }
}

/// An external URL, application launch, or remote image referenced by a sprite's board.
public struct AuditedExternalRef: Codable, Sendable, Equatable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case openURL
        case openApp
        case remoteImage
    }
    public var kind: Kind
    public var target: String
    public var isSecureHTTPS: Bool

    public init(kind: Kind, target: String, isSecureHTTPS: Bool) {
        self.kind = kind
        self.target = target
        self.isSecureHTTPS = isSecureHTTPS
    }
}

/// Informational risk callout surfaced in the Import Review Sheet.
public struct SecurityWarning: Codable, Sendable, Equatable, Hashable {
    public enum Severity: String, Codable, Sendable {
        case info
        case caution
        case high
    }
    public var severity: Severity
    public var title: String
    public var detail: String
    public var source: String

    public init(severity: Severity, title: String, detail: String, source: String) {
        self.severity = severity
        self.title = title
        self.detail = detail
        self.source = source
    }
}

/// Static audit report for a single sprite (zero execution).
public struct SpriteAuditReport: Sendable, Equatable {
    public var slot: String
    public var spriteName: String
    public var tier: TrustTier
    public var commands: [AuditedCommand]
    public var files: [AuditedFile]
    public var externalRefs: [AuditedExternalRef]
    public var readingIDs: [String]
    public var sensitivePermissions: [String]
    public var missingReadings: [String]
    public var requiredTools: [String]
    public var missingTools: [String]
    public var warnings: [SecurityWarning]

    public var hasExecutableCode: Bool { !commands.isEmpty || !files.isEmpty }

    public init(
        slot: String,
        spriteName: String,
        tier: TrustTier,
        commands: [AuditedCommand] = [],
        files: [AuditedFile] = [],
        externalRefs: [AuditedExternalRef] = [],
        readingIDs: [String] = [],
        sensitivePermissions: [String] = [],
        missingReadings: [String] = [],
        requiredTools: [String] = [],
        missingTools: [String] = [],
        warnings: [SecurityWarning] = []
    ) {
        self.slot = slot
        self.spriteName = spriteName
        self.tier = tier
        self.commands = commands
        self.files = files
        self.externalRefs = externalRefs
        self.readingIDs = readingIDs
        self.sensitivePermissions = sensitivePermissions
        self.missingReadings = missingReadings
        self.requiredTools = requiredTools
        self.missingTools = missingTools
        self.warnings = warnings
    }
}

/// Aggregate static audit report for an entire `.menusprite` bundle (sprite, pack, or profile).
public struct BundleAuditReport: Sendable, Equatable {
    public var kind: SpriteBundleKind
    public var tier: TrustTier
    public var containsExecutableCode: Bool
    public var sprites: [SpriteAuditReport]
    public var allCommands: [AuditedCommand]
    public var allFiles: [AuditedFile]
    public var allWarnings: [SecurityWarning]
    public var requiredTools: [String]
    public var missingTools: [String]

    public init(kind: SpriteBundleKind, sprites: [SpriteAuditReport]) {
        self.kind = kind
        self.sprites = sprites
        let allCommands = sprites.flatMap(\.commands)
        let allFiles = sprites.flatMap(\.files)
        let allWarnings = sprites.flatMap(\.warnings)
        self.allCommands = allCommands
        self.allFiles = allFiles
        self.allWarnings = allWarnings
        self.containsExecutableCode = !allCommands.isEmpty || !allFiles.isEmpty
        var seenReq: Set<String> = []
        self.requiredTools = sprites.flatMap(\.requiredTools).filter { seenReq.insert($0).inserted }
        var seenMissing: Set<String> = []
        self.missingTools = sprites.flatMap(\.missingTools).filter { seenMissing.insert($0).inserted }
        switch kind {
        case .sprite:
            self.tier = self.containsExecutableCode ? .scripted : .safe
        case .pack, .profile:
            self.tier = .profileOrPack
        }
    }
}

/// Exhaustive static security auditor for sprites and `.menusprite` bundles.
/// Never executes commands, never writes files, and never makes network requests.
public enum SpriteSecurityAudit {

    /// Audits a compiled `SpriteConfiguration` and its attached files.
    public static func audit(
        sprite: SpriteConfiguration,
        slot: String = "",
        files: [String: String] = [:],
        declaredRequires: [String] = [],
        knownReading: (String) -> Bool = { _ in true },
        toolExists: ((String) -> Bool)? = nil
    ) -> SpriteAuditReport {
        var commands: [AuditedCommand] = []
        var externalRefs: [AuditedExternalRef] = []
        var readingIDs: [String] = []
        var seenReadings: Set<String> = []

        func recordReading(_ id: String) {
            if seenReadings.insert(id).inserted { readingIDs.append(id) }
        }

        if let design = sprite.design {
            for variable in design.variables {
                switch variable.source {
                case .reading(let metricID):
                    recordReading(metricID)
                case .command(let source):
                    let trimmed = source.command.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        commands.append(AuditedCommand(
                            command: trimmed,
                            surface: .scheduledValue,
                            label: variable.name.isEmpty ? variable.id : variable.name,
                            interval: source.interval,
                            background: source.background
                        ))
                    }
                case .constant:
                    break
                }
            }

            if let board = design.board {
                for block in board.root.flattened {
                    let blockLabel = block.name.isEmpty ? block.kind.title : block.name
                    if block.kind == .script, let command = block.command {
                        let trimmed = command.command.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            commands.append(AuditedCommand(
                                command: trimmed,
                                surface: .boardScript,
                                label: blockLabel,
                                interval: command.interval,
                                background: false
                            ))
                        }
                    } else if block.kind == .blocks, let command = block.command {
                        let trimmed = command.command.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            commands.append(AuditedCommand(
                                command: trimmed,
                                surface: .boardBlocks,
                                label: blockLabel,
                                interval: command.interval,
                                background: false
                            ))
                        }
                    } else if block.kind == .image {
                        let src = block.source.trimmingCharacters(in: .whitespacesAndNewlines)
                        if src.contains("://") {
                            externalRefs.append(AuditedExternalRef(
                                kind: .remoteImage,
                                target: src,
                                isSecureHTTPS: src.lowercased().hasPrefix("https://")
                            ))
                        }
                    }

                    if block.kind == .toggle {
                        if let onAction = block.action {
                            collectAction(onAction, surface: .toggleAction, label: "\(blockLabel) (On)", commands: &commands, externalRefs: &externalRefs)
                        }
                        if let offAction = block.offAction {
                            collectAction(offAction, surface: .toggleAction, label: "\(blockLabel) (Off)", commands: &commands, externalRefs: &externalRefs)
                        }
                    } else if let action = block.action {
                        collectAction(action, surface: .clickAction, label: blockLabel, commands: &commands, externalRefs: &externalRefs)
                    }
                }
            }
        } else {
            for metricID in sprite.metricIDs { recordReading(metricID) }
        }

        let auditedFiles = files.keys.sorted().map { AuditedFile(name: $0, content: files[$0]!) }
        return buildReport(
            slot: slot.isEmpty ? SpriteBundle.slug(from: sprite.name) : slot,
            spriteName: sprite.name,
            commands: commands,
            files: auditedFiles,
            externalRefs: externalRefs,
            readingIDs: readingIDs,
            declaredRequires: declaredRequires,
            knownReading: knownReading,
            toolExists: toolExists
        )
    }

    /// Compiles and audits an entire `.menusprite` bundle using `environment`.
    /// Falls back to raw JSON inspection for any sprite that fails compilation so warnings are never hidden.
    public static func audit(
        bundle: SpriteBundle,
        environment: SpecEnvironment,
        toolExists: ((String) -> Bool)? = nil
    ) -> (report: BundleAuditReport, diagnostics: [SpecDiagnostic]) {
        let (compiledSprites, diagnostics) = bundle.compileAll(environment: environment)
        let compiledBySlot = Dictionary(compiledSprites.map { ($0.slot, $0) }, uniquingKeysWith: { first, _ in first })
        let declaredRequires = bundle.meta?.requires ?? []

        let reports: [SpriteAuditReport] = bundle.sprites.map { item in
            if let compiled = compiledBySlot[item.slot] {
                return audit(
                    sprite: compiled.compiled.config,
                    slot: item.slot,
                    files: compiled.compiled.files ?? item.files,
                    declaredRequires: declaredRequires,
                    knownReading: { environment.metric($0) != nil },
                    toolExists: toolExists
                )
            } else {
                return auditRaw(
                    specJSON: item.spec,
                    slot: item.slot,
                    declaredRequires: declaredRequires,
                    knownReading: { environment.metric($0) != nil },
                    toolExists: toolExists
                )
            }
        }
        return (BundleAuditReport(kind: bundle.kind, sprites: reports), diagnostics)
    }

    /// Audits a `.menusprite` bundle directly from its JSON without requiring a live `SpecEnvironment`.
    /// Useful in `MenuSpriteCLI` and offline validation tools.
    public static func auditRaw(
        bundle: SpriteBundle,
        toolExists: ((String) -> Bool)? = nil
    ) -> BundleAuditReport {
        let declaredRequires = bundle.meta?.requires ?? []
        let reports = bundle.sprites.map { item in
            auditRaw(specJSON: item.spec, slot: item.slot, declaredRequires: declaredRequires, toolExists: toolExists)
        }
        return BundleAuditReport(kind: bundle.kind, sprites: reports)
    }

    /// Audits a single `SpriteSpec` JSON object without compiling against a live Mac catalog.
    public static func auditRaw(
        specJSON: JSONValue,
        slot: String = "",
        declaredRequires: [String] = [],
        knownReading: (String) -> Bool = { _ in true },
        toolExists: ((String) -> Bool)? = nil
    ) -> SpriteAuditReport {
        let spriteName = specJSON["name"]?.string ?? (slot.isEmpty ? "Sprite" : slot)
        var commands: [AuditedCommand] = []
        var externalRefs: [AuditedExternalRef] = []
        var readingIDs: [String] = []
        var seenReadings: Set<String> = []

        if let values = specJSON["values"]?.items {
            for item in values {
                if let reading = item["reading"]?.string, seenReadings.insert(reading).inserted {
                    readingIDs.append(reading)
                }
                if let command = item["command"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty {
                    let label = item["name"]?.string ?? item["id"]?.string ?? "Value"
                    let interval = parseDurationSeconds(item["every"]) ?? 60
                    let background = item["background"]?.bool ?? false
                    commands.append(AuditedCommand(
                        command: command,
                        surface: .scheduledValue,
                        label: label,
                        interval: interval,
                        background: background
                    ))
                }
            }
        }

        if let blocks = specJSON["board"]?["blocks"]?.items {
            for block in blocks {
                walkRawBoardBlock(block, commands: &commands, externalRefs: &externalRefs)
            }
        }

        var files: [AuditedFile] = []
        if let fileMembers = specJSON["files"]?.members {
            for member in fileMembers.sorted(by: { $0.key < $1.key }) {
                if let content = member.value.string {
                    files.append(AuditedFile(name: member.key, content: content))
                }
            }
        }

        return buildReport(
            slot: slot.isEmpty ? SpriteBundle.slug(from: spriteName) : slot,
            spriteName: spriteName,
            commands: commands,
            files: files,
            externalRefs: externalRefs,
            readingIDs: readingIDs,
            declaredRequires: declaredRequires,
            knownReading: knownReading,
            toolExists: toolExists
        )
    }

    /// Checks whether a CLI tool exists on MenuSprite's curated command `PATH`.
    public static func defaultToolExists(_ tool: String) -> Bool {
        let trimmed = tool.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            return FileManager.default.isExecutableFile(atPath: trimmed)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let directories = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/bin",
            "\(home)/.cargo/bin",
            "\(home)/.bun/bin",
            "\(home)/go/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        for dir in directories {
            if FileManager.default.isExecutableFile(atPath: "\(dir)/\(trimmed)") {
                return true
            }
        }
        return false
    }

    // MARK: - Internal Builders

    private static func collectAction(
        _ action: BoardAction,
        surface: CommandSurface,
        label: String,
        commands: inout [AuditedCommand],
        externalRefs: inout [AuditedExternalRef]
    ) {
        let value = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        switch action.kind {
        case .runCommand:
            commands.append(AuditedCommand(command: value, surface: surface, label: label, interval: nil, background: false))
        case .openURL:
            externalRefs.append(AuditedExternalRef(kind: .openURL, target: value, isSecureHTTPS: value.lowercased().hasPrefix("https://")))
        case .openApp:
            externalRefs.append(AuditedExternalRef(kind: .openApp, target: value, isSecureHTTPS: true))
        case .copyText, .refresh:
            break
        }
    }

    private static func walkRawBoardBlock(
        _ block: JSONValue,
        commands: inout [AuditedCommand],
        externalRefs: inout [AuditedExternalRef]
    ) {
        guard block.members != nil else { return }
        let label = block["name"]?.string ?? block["button"]?.string ?? block["toggle"]?.string ?? block["title"]?.string ?? "Block"

        if let script = block["script"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !script.isEmpty {
            commands.append(AuditedCommand(command: script, surface: .boardScript, label: label, interval: parseDurationSeconds(block["every"]) ?? 60))
        }
        if let blocksCmd = block["blocks"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !blocksCmd.isEmpty {
            commands.append(AuditedCommand(command: blocksCmd, surface: .boardBlocks, label: label, interval: parseDurationSeconds(block["every"]) ?? 60))
        }
        if let run = block["run"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !run.isEmpty {
            commands.append(AuditedCommand(command: run, surface: .clickAction, label: label))
        }
        if let onCmd = block["on"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !onCmd.isEmpty {
            commands.append(AuditedCommand(command: onCmd, surface: .toggleAction, label: "\(label) (On)"))
        }
        if let offCmd = block["off"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !offCmd.isEmpty {
            commands.append(AuditedCommand(command: offCmd, surface: .toggleAction, label: "\(label) (Off)"))
        }
        if let openURL = block["open"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !openURL.isEmpty {
            externalRefs.append(AuditedExternalRef(kind: .openURL, target: openURL, isSecureHTTPS: openURL.lowercased().hasPrefix("https://")))
        }
        if let app = block["app"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            externalRefs.append(AuditedExternalRef(kind: .openApp, target: app, isSecureHTTPS: true))
        }
        if let img = block["image"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), img.contains("://") {
            externalRefs.append(AuditedExternalRef(kind: .remoteImage, target: img, isSecureHTTPS: img.lowercased().hasPrefix("https://")))
        }

        for containerKey in ["stack", "row", "card"] {
            if let children = block[containerKey]?.items {
                for child in children {
                    walkRawBoardBlock(child, commands: &commands, externalRefs: &externalRefs)
                }
            }
        }
    }

    private static func buildReport(
        slot: String,
        spriteName: String,
        commands: [AuditedCommand],
        files: [AuditedFile],
        externalRefs: [AuditedExternalRef],
        readingIDs: [String],
        declaredRequires: [String],
        knownReading: (String) -> Bool,
        toolExists: ((String) -> Bool)?
    ) -> SpriteAuditReport {
        let tier: TrustTier = (commands.isEmpty && files.isEmpty) ? .safe : .scripted
        let missingReadings = readingIDs.filter { !knownReading($0) }

        var permissions: [String] = []
        if readingIDs.contains(where: { $0.hasPrefix("ai.") }) { permissions.append("AI Accounts (Claude / Codex / Antigravity)") }
        if readingIDs.contains(where: { $0.hasPrefix("wifi.") }) { permissions.append("Location (Wi-Fi network name)") }
        if readingIDs.contains(where: { $0.hasPrefix("bluetooth.") }) { permissions.append("Bluetooth devices") }

        var tools: [String] = []
        var seenTools: Set<String> = []
        func addTool(_ name: String) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("permission:"), seenTools.insert(trimmed).inserted else { return }
            tools.append(trimmed)
        }
        for req in declaredRequires { addTool(req) }
        for cmd in commands {
            for inferred in inferTools(from: cmd.command) { addTool(inferred) }
        }
        let missingTools = toolExists.map { check in tools.filter { !check($0) } } ?? []

        var warnings: [SecurityWarning] = []
        for cmd in commands {
            warnings.append(contentsOf: scanText(cmd.command, source: "command:\(cmd.label)"))
        }
        for file in files {
            warnings.append(contentsOf: scanText(file.content, source: "file:\(file.name)"))
        }
        for ref in externalRefs where !ref.isSecureHTTPS {
            warnings.append(SecurityWarning(
                severity: .caution,
                title: "Non-HTTPS link or image",
                detail: "References \(ref.target) without HTTPS encryption.",
                source: ref.kind.rawValue
            ))
        }

        return SpriteAuditReport(
            slot: slot,
            spriteName: spriteName,
            tier: tier,
            commands: commands,
            files: files,
            externalRefs: externalRefs,
            readingIDs: readingIDs,
            sensitivePermissions: permissions,
            missingReadings: missingReadings,
            requiredTools: tools,
            missingTools: missingTools,
            warnings: deduplicate(warnings)
        )
    }

    private static let notableTools: Set<String> = [
        "gh", "docker", "brew", "git", "tailscale", "python3", "node", "bun", "jq", "curl", "kubectl", "aws", "gcloud", "agy"
    ]

    private static func inferTools(from command: String) -> [String] {
        var found: [String] = []
        let tokens = command.split { $0.isWhitespace || $0 == "|" || $0 == ";" || $0 == "&" }
        for token in tokens {
            let word = String(token)
            if notableTools.contains(word) { found.append(word) }
        }
        return found
    }

    private static func scanText(_ text: String, source: String) -> [SecurityWarning] {
        var warnings: [SecurityWarning] = []
        let lowered = text.lowercased()

        if (lowered.contains("curl ") || lowered.contains("wget ")) &&
            (lowered.contains("| sh") || lowered.contains("| bash") || lowered.contains("| zsh") || lowered.contains("|sh") || lowered.contains("|bash") || lowered.contains("|zsh")) {
            warnings.append(SecurityWarning(
                severity: .high,
                title: "Downloads and pipes code to a shell",
                detail: "Fetches remote content and pipes it directly into a shell interpreter.",
                source: source
            ))
        }
        if lowered.range(of: #"(?:^|[\s;|&])sudo\s"#, options: .regularExpression) != nil {
            warnings.append(SecurityWarning(
                severity: .high,
                title: "Uses sudo",
                detail: "Requests elevated administrator privileges.",
                source: source
            ))
        }
        if lowered.range(of: #"rm\s+-[a-z]*r[a-z]*f|rm\s+-[a-z]*f[a-z]*r"#, options: .regularExpression) != nil {
            warnings.append(SecurityWarning(
                severity: .high,
                title: "Recursive forced file deletion (rm -rf)",
                detail: "Contains a recursive forced delete command; review target paths carefully.",
                source: source
            ))
        }
        let secretMarkers = ["~/.ssh", "$home/.ssh", "~/.aws", "$home/.aws", "~/.gnupg", "find-generic-password", "find-internet-password"]
        if secretMarkers.contains(where: { lowered.contains($0) }) {
            warnings.append(SecurityWarning(
                severity: .high,
                title: "References credentials or Keychain",
                detail: "Mentions SSH keys, cloud credentials, or macOS Keychain lookup commands.",
                source: source
            ))
        }
        if lowered.contains("osascript") {
            warnings.append(SecurityWarning(
                severity: .caution,
                title: "Runs AppleScript / osascript",
                detail: "May control other apps or trigger macOS Automation prompts.",
                source: source
            ))
        }
        if lowered.contains("defaults write") || lowered.contains("networksetup") {
            warnings.append(SecurityWarning(
                severity: .caution,
                title: "Modifies macOS settings",
                detail: "Runs a system configuration command (defaults write or networksetup).",
                source: source
            ))
        }
        return warnings
    }

    private static func deduplicate(_ warnings: [SecurityWarning]) -> [SecurityWarning] {
        var seen: Set<SecurityWarning> = []
        return warnings.filter { seen.insert($0).inserted }
    }

    private static func parseDurationSeconds(_ value: JSONValue?) -> Double? {
        guard let value else { return nil }
        if let number = value.number { return number }
        guard let text = value.string?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !text.isEmpty else { return nil }
        if text.hasSuffix("s"), let n = Double(text.dropLast()) { return n }
        if text.hasSuffix("m"), let n = Double(text.dropLast()) { return n * 60 }
        if text.hasSuffix("h"), let n = Double(text.dropLast()) { return n * 3600 }
        if text.hasSuffix("d"), let n = Double(text.dropLast()) { return n * 86400 }
        return Double(text)
    }
}
