import AgentProtocol
import AppKit
import Combine
import Foundation
import SpriteSharing
import SpriteSpec
import SwiftUI
import SystemMonitoring
import UniformTypeIdentifiers

extension UTType {
    /// MenuSprite's exported portable document type (`.menusprite`).
    static let menuspriteDocument = UTType(exportedAs: SpriteBundleFormat.utTypeIdentifier, conformingTo: .json)
}

/// Manages every `.menusprite` import, export, Finder open, drag-and-drop, clipboard, URL, and Share/AirDrop flow.
@MainActor
final class SpriteImportController: ObservableObject {
    enum CollisionResolution: String, CaseIterable, Identifiable {
        case keepBoth = "Keep both"
        case replaceExisting = "Replace existing"
        var id: String { rawValue }
    }

    enum ProfileInstallMode: String, CaseIterable, Identifiable {
        case newProfile = "Add as new profile"
        case mergeIntoCurrent = "Merge into current menu bar"
        var id: String { rawValue }
    }

    struct ImportReviewSession: Identifiable {
        let id = UUID()
        let bundle: SpriteBundle
        let sourceLabel: String
        let audit: BundleAuditReport
        let compiledSprites: [CompiledBundleSprite]
        let diagnostics: [SpecDiagnostic]
        var selectedSlots: Set<String>
        var collisionModes: [String: CollisionResolution]
        var profileInstallMode: ProfileInstallMode
        var existingMatchesBySlot: [String: SpriteConfiguration]
    }

    enum ExportTarget: Identifiable {
        case sprite(SpriteConfiguration)
        case profile(MenuBarProfile)

        var id: UUID {
            switch self {
            case .sprite(let s): s.id
            case .profile(let p): p.id
            }
        }
    }

    let store: MonitoringStore

    @Published var importReview: ImportReviewSession?
    @Published var exportTarget: ExportTarget?
    @Published var isShowingURLImportSheet = false
    @Published var urlInput = ""
    @Published var isFetchingRemote = false
    @Published var errorMessage: String?
    @Published var focusedDiscoverSlug: String?

    private var onOpenWindow: (() -> Void)?
    private var onOpenDiscover: ((String?) -> Void)?
    private var pendingURLs: [URL] = []
    private var isConfigured = false

    init(store: MonitoringStore) {
        self.store = store
    }

    func configure(onOpenWindow: @escaping () -> Void, onOpenDiscover: @escaping (String?) -> Void) {
        self.onOpenWindow = onOpenWindow
        self.onOpenDiscover = onOpenDiscover
        self.isConfigured = true
        processPendingIfReady()
    }

    // MARK: - Finder & Deep-Link Entry Points

    /// Queues URLs delivered via `application(_:open:)` (Finder double-click, Dock drop, or `menusprite://` deep links).
    func enqueueIncomingURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingURLs.append(contentsOf: urls)
        processPendingIfReady()
    }

    /// Processes any queued incoming URLs once the window callbacks are configured.
    func processPendingIfReady() {
        guard isConfigured, !pendingURLs.isEmpty else { return }
        let queued = pendingURLs
        pendingURLs.removeAll()
        for url in queued {
            handleIncomingURL(url)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if url.isFileURL {
            importFromFileURL(url)
            return
        }
        guard url.scheme?.lowercased() == "menusprite" else {
            errorMessage = "Unsupported link: \(url.absoluteString)"
            return
        }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "import":
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let remote = components?.queryItems?.first(where: { $0.name == "url" })?.value {
                onOpenWindow?()
                importFromRemoteURL(remote)
            } else {
                errorMessage = "The menusprite://import link is missing a ?url= parameter."
            }
        case "discover":
            let slug = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let targetSlug = slug.isEmpty ? nil : slug
            focusedDiscoverSlug = targetSlug
            onOpenDiscover?(targetSlug)
        default:
            onOpenDiscover?(nil)
        }
    }

    // MARK: - User Import Actions

    func promptImportFromFile() {
        let panel = NSOpenPanel()
        panel.title = "Import MenuSprite File"
        panel.message = "Choose a .menusprite or SpriteSpec JSON file to review before installing."
        panel.allowedContentTypes = [.menuspriteDocument, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            importFromFileURL(url)
        }
    }

    func promptImportFromURL() {
        urlInput = ""
        isShowingURLImportSheet = true
    }

    func importFromClipboard() {
        guard let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            errorMessage = "Your clipboard is empty. Copy a .menusprite JSON snippet or an https:// link first."
            return
        }
        if raw.lowercased().hasPrefix("https://") || raw.lowercased().hasPrefix("http://") {
            importFromRemoteURL(raw)
            return
        }
        let cleaned = Self.stripCodeFences(raw)
        do {
            let bundle = try SpriteBundle.decode(cleaned)
            presentImport(bundle: bundle, sourceLabel: "Clipboard")
        } catch {
            errorMessage = "Clipboard does not contain a valid .menusprite document: \(error)"
        }
    }

    func importFromFileURL(_ url: URL) {
        onOpenWindow?()
        do {
            let data = try Data(contentsOf: url)
            let bundle = try SpriteBundle.decode(data)
            presentImport(bundle: bundle, sourceLabel: url.lastPathComponent)
        } catch {
            errorMessage = "Could not open \(url.lastPathComponent): \(error)"
        }
    }

    func importFromRemoteURL(_ rawURL: String, expectedSHA256: String? = nil) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try CommunityCatalogClient.validateRemoteURL(trimmed)
        } catch {
            errorMessage = "\(error)"
            return
        }
        isFetchingRemote = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isFetchingRemote = false }
            let client = CommunityCatalogClient()
            do {
                let bundle = try await client.fetchBundle(
                    from: trimmed,
                    expectedSHA256: expectedSHA256,
                    allowNetwork: CommunityCatalogGating.allowsNetwork()
                )
                self.isShowingURLImportSheet = false
                let host = URL(string: trimmed)?.host ?? trimmed
                self.presentImport(bundle: bundle, sourceLabel: host)
            } catch {
                self.errorMessage = "Could not download sprite: \(error)"
            }
        }
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.menuspriteDocument.identifier) {
                loadDroppedFile(provider, typeIdentifier: UTType.menuspriteDocument.identifier)
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let direct = item as? URL {
                        url = direct
                    } else {
                        url = nil
                    }
                    guard let url else { return }
                    Task { @MainActor in
                        self?.importFromFileURL(url)
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.json.identifier) {
                loadDroppedFile(provider, typeIdentifier: UTType.json.identifier)
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.utf8PlainText.identifier, options: nil) { [weak self] item, _ in
                    let text: String?
                    if let str = item as? String { text = str }
                    else if let data = item as? Data { text = String(data: data, encoding: .utf8) }
                    else { text = nil }
                    guard let text else { return }
                    Task { @MainActor in
                        let cleaned = Self.stripCodeFences(text)
                        if let bundle = try? SpriteBundle.decode(cleaned) {
                            self?.presentImport(bundle: bundle, sourceLabel: "Dropped snippet")
                        }
                    }
                }
                return true
            }
        }
        return false
    }

    private func loadDroppedFile(_ provider: NSItemProvider, typeIdentifier: String) {
        provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { [weak self] data, error in
            Task { @MainActor in
                guard let self else { return }
                if let data {
                    do {
                        let bundle = try SpriteBundle.decode(data)
                        self.presentImport(bundle: bundle, sourceLabel: "Dropped file")
                    } catch {
                        self.errorMessage = "Dropped file is not a valid .menusprite document: \(error)"
                    }
                } else if let error {
                    self.errorMessage = "Could not read dropped file: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Presenting Import & Export Sheets

    func presentExport(sprite: SpriteConfiguration) {
        exportTarget = .sprite(sprite)
    }

    func presentExport(profile: MenuBarProfile) {
        exportTarget = .profile(profile)
    }

    /// Prepares a safe, zero-execution review session and opens `SpriteImportSheet`.
    func presentImport(bundle: SpriteBundle, sourceLabel: String) {
        onOpenWindow?()
        let session = makeImportSession(bundle: bundle, sourceLabel: sourceLabel)
        importReview = session
    }

    /// Pure builder used by both live imports and off-screen `--sharing-render` harnesses (0 commands executed).
    func makeImportSession(bundle: SpriteBundle, sourceLabel: String) -> ImportReviewSession {
        let env = specEnvironment()
        let (audit, auditDiags) = SpriteSecurityAudit.audit(
            bundle: bundle,
            environment: env,
            toolExists: SpriteSecurityAudit.defaultToolExists
        )
        let (compiled, compileDiags) = bundle.compileAll(environment: env)
        var mergedDiags = auditDiags
        for diag in compileDiags where !mergedDiags.contains(diag) { mergedDiags.append(diag) }

        var matches: [String: SpriteConfiguration] = [:]
        var modes: [String: CollisionResolution] = [:]
        for item in compiled {
            let name = item.compiled.config.name
            if let existing = store.sprites.first(where: {
                $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }) {
                matches[item.slot] = existing
                modes[item.slot] = .keepBoth
            }
        }

        return ImportReviewSession(
            bundle: bundle,
            sourceLabel: sourceLabel,
            audit: audit,
            compiledSprites: compiled,
            diagnostics: mergedDiags,
            selectedSlots: Set(compiled.map(\.slot)),
            collisionModes: modes,
            profileInstallMode: .newProfile,
            existingMatchesBySlot: matches
        )
    }

    // MARK: - Committing Approved Imports

    /// Installs the user-approved sprites/profile into `MonitoringStore`, `SpriteFolders`, and `SpritePlacement`.
    /// When `paused` is true, imported sprites are saved with `enabled = false` so zero commands run until enabled.
    @discardableResult
    func commitImport(_ session: ImportReviewSession, paused: Bool) -> [SpriteConfiguration] {
        let selected = session.compiledSprites.filter { session.selectedSlots.contains($0.slot) }
        guard !selected.isEmpty else {
            importReview = nil
            return []
        }

        let profileLeftSlots = Set(session.bundle.profile?.leftOrder ?? [])
        let profileRightSlots = Set(session.bundle.profile?.rightOrder ?? [])
        let profileBackgroundSlots = Set(session.bundle.profile?.backgroundOrder ?? [])

        var installedBySlot: [String: SpriteConfiguration] = [:]
        var installedList: [SpriteConfiguration] = []

        for entry in selected {
            var config = entry.compiled.config
            let collision = session.collisionModes[entry.slot] ?? .keepBoth
            if collision == .replaceExisting, let existing = session.existingMatchesBySlot[entry.slot] {
                config.id = existing.id
            } else {
                config.id = UUID()
                config.name = uniqueSpriteName(for: config.name, excludingID: nil)
            }

            if paused {
                config.enabled = false
            }

            // Record provenance metadata for attribution and future community updates.
            config.sourceMeta = SpriteSourceMeta(
                id: session.bundle.meta?.id,
                title: session.bundle.displayTitle,
                author: session.bundle.meta?.author?.name,
                version: session.bundle.meta?.version,
                sourceURL: session.bundle.meta?.homepage,
                importedAt: Date()
            )

            // Write embedded files (if any) and retarget CommandSource.directory to this sprite's UUID folder.
            if let files = entry.compiled.files, !files.isEmpty {
                let dir = SpriteFolders.directory(for: config.id)
                do {
                    try writeSpriteFiles(files, to: dir)
                    config.design?.setCommandDirectory(dir.path)
                } catch {
                    errorMessage = "Failed to write files for \(config.name): \(error.localizedDescription)"
                }
            }

            let saved = store.save(config)
            installedBySlot[entry.slot] = saved
            installedList.append(saved)

            if session.bundle.kind != .profile || session.profileInstallMode == .mergeIntoCurrent {
                let side: SpriteSide = profileLeftSlots.contains(entry.slot) ? .left : (entry.compiled.side ?? .right)
                SpritePlacement.shared.setLeft(saved.id, side == .left)
            }
        }

        if session.bundle.kind == .profile, let payload = session.bundle.profile, session.profileInstallMode == .newProfile {
            var leftIDs: [UUID] = payload.leftOrder.compactMap { installedBySlot[$0]?.id }
            var rightIDs: [UUID] = payload.rightOrder.compactMap { installedBySlot[$0]?.id }
            let backgroundIDs: [UUID] = (payload.backgroundOrder ?? []).compactMap { installedBySlot[$0]?.id }

            // Place any selected sprites not explicitly listed in leftOrder/rightOrder/backgroundOrder.
            let placed = Set(leftIDs + rightIDs + backgroundIDs)
            for entry in selected {
                guard let sprite = installedBySlot[entry.slot], !placed.contains(sprite.id) else { continue }
                if profileLeftSlots.contains(entry.slot) || entry.compiled.side == .left {
                    leftIDs.append(sprite.id)
                } else if !profileBackgroundSlots.contains(entry.slot) && (profileRightSlots.contains(entry.slot) || entry.compiled.side != .left) {
                    rightIDs.append(sprite.id)
                }
            }

            store.createProfile(
                name: payload.name,
                symbol: payload.icon ?? "menubar.rectangle",
                summary: session.bundle.meta?.summary ?? "",
                leftSpriteIDs: leftIDs,
                rightSpriteIDs: rightIDs,
                backgroundSpriteIDs: backgroundIDs,
                leftStripEnabled: payload.leftStripEnabled,
                leftStripBackground: payload.leftStripBackground,
                spacingPreset: payload.menuBarSpacing,
                activate: !paused
            )
            store.notice = "Imported profile “\(payload.name)” with \(installedList.count) sprite\(installedList.count == 1 ? "" : "s")."
        } else {
            let noun = installedList.count == 1 ? "“\(installedList[0].name)”" : "\(installedList.count) sprites"
            store.notice = paused
                ? "Imported \(noun) paused. Review and enable in Sprite Studio."
                : "Imported \(noun) into your menu bar."
        }

        importReview = nil
        return installedList
    }

    // MARK: - Building & Exporting `.menusprite` Bundles

    func buildExportBundle(
        target: ExportTarget,
        title: String,
        summary: String,
        authorName: String,
        authorHandle: String,
        category: String,
        tags: [String],
        includePreviewValues: Bool
    ) -> SpriteBundle {
        let env = specEnvironment()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthor = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHandle = authorHandle.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = cleanAuthor.isEmpty ? nil : SpriteBundleAuthor(
            name: cleanAuthor,
            handle: cleanHandle.isEmpty ? nil : cleanHandle
        )
        let meta = SpriteBundleMeta(
            title: cleanTitle.isEmpty ? nil : cleanTitle,
            summary: cleanSummary.isEmpty ? nil : cleanSummary,
            author: author,
            version: "1.0.0",
            category: category.isEmpty ? nil : category,
            tags: tags.isEmpty ? nil : tags,
            license: "MIT",
            minAppVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.6.3"
        )

        switch target {
        case .sprite(let sprite):
            let files = SpriteFolders.files(in: SpriteFolders.directory(for: sprite.id))
            let side: SpriteSide = SpritePlacement.shared.isLeft(sprite.id) ? .left : .right
            let preview = includePreviewValues ? capturePreviewSnapshot(for: sprite) : nil
            return SpriteBundle.exportSprite(
                sprite,
                side: side,
                files: files,
                environment: env,
                meta: meta,
                preview: preview
            )

        case .profile(let profile):
            let byID = Dictionary(store.sprites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var slotByID: [UUID: String] = [:]
            var usedSlots: Set<String> = []
            var entries: [(slot: String, config: SpriteConfiguration, side: SpriteSide, files: [String: String], preview: SpritePreviewSnapshot?)] = []

            func register(_ id: UUID, side: SpriteSide) {
                guard slotByID[id] == nil, let sprite = byID[id] else { return }
                let base = SpriteBundle.slug(from: sprite.name)
                var candidate = base
                var index = 2
                while !usedSlots.insert(candidate).inserted {
                    candidate = "\(base)-\(index)"
                    index += 1
                }
                slotByID[id] = candidate
                let files = SpriteFolders.files(in: SpriteFolders.directory(for: sprite.id))
                let preview = includePreviewValues ? capturePreviewSnapshot(for: sprite) : nil
                entries.append((slot: candidate, config: sprite, side: side, files: files, preview: preview))
            }

            for id in profile.leftSpriteIDs { register(id, side: .left) }
            for id in profile.rightSpriteIDs { register(id, side: .right) }
            for id in profile.backgroundSpriteIDs { register(id, side: .right) }

            let payload = SpriteProfilePayload(
                name: cleanTitle.isEmpty ? profile.name : cleanTitle,
                icon: profile.symbol,
                leftStripEnabled: profile.leftStripEnabled,
                leftStripBackground: profile.leftStripBackground,
                leftStripReveal: SpritePlacement.shared.reveal.rawValue,
                menuBarSpacing: profile.spacingPreset,
                leftOrder: profile.leftSpriteIDs.compactMap { slotByID[$0] },
                rightOrder: profile.rightSpriteIDs.compactMap { slotByID[$0] },
                backgroundOrder: profile.backgroundSpriteIDs.isEmpty ? nil : profile.backgroundSpriteIDs.compactMap { slotByID[$0] }
            )
            return SpriteBundle.exportProfile(profile: payload, sprites: entries, environment: env, meta: meta)
        }
    }

    func saveBundleToDisk(_ bundle: SpriteBundle) {
        let panel = NSSavePanel()
        panel.title = "Export MenuSprite File"
        panel.allowedContentTypes = [.menuspriteDocument]
        panel.nameFieldStringValue = bundle.suggestedFilename
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try bundle.encode(pretty: true)
            try data.write(to: url, options: .atomic)
            store.notice = "Exported “\(url.lastPathComponent)”."
            exportTarget = nil
        } catch {
            errorMessage = "Could not save \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func shareBundleViaPicker(_ bundle: SpriteBundle, anchorView: NSView?) {
        do {
            let data = try bundle.encode(pretty: true)
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MenuSprite-Share-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let fileURL = tempDir.appendingPathComponent(bundle.suggestedFilename)
            try data.write(to: fileURL, options: .atomic)

            let picker = NSSharingServicePicker(items: [fileURL])
            if let view = anchorView ?? NSApp.keyWindow?.contentView {
                let rect = NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
            }
        } catch {
            errorMessage = "Could not prepare share file: \(error.localizedDescription)"
        }
    }

    func copyBundleJSON(_ bundle: SpriteBundle) {
        do {
            let data = try bundle.encode(pretty: true)
            let text = String(decoding: data, as: UTF8.self)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            store.notice = "Copied .menusprite JSON to clipboard."
        } catch {
            errorMessage = "Could not serialize bundle: \(error.localizedDescription)"
        }
    }

    func openCommunitySubmission(for bundle: SpriteBundle? = nil) {
        let title = bundle?.displayTitle ?? "New Sprite"
        let encodedTitle = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "New%20Sprite"
        let urlString = "https://github.com/PrerakGada/MenuSprite/issues/new?title=Community+Sprite:+\(encodedTitle)&labels=community-sprite"
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Safe Static Preview Rendering (ZERO Command Execution)

    /// Renders a crisp Retina menu-bar preview of `config` using only `preview` stand-ins and read-only live readings.
    /// Never executes any shell command.
    static func staticPreviewImage(
        for config: SpriteConfiguration,
        preview: SpritePreviewSnapshot?,
        store: MonitoringStore,
        dark: Bool,
        zoom: CGFloat = 1.5
    ) -> NSImage? {
        let design = config.design ?? SpriteDesign.migrated(from: config, metric: store.knownMetric)
        let overrides = staticOverrides(for: design, preview: preview)
        let values = store.designValues(design, overrides: overrides)
        var glyph: BatteryGlyph?
        if design.root.flattened.contains(where: { $0.kind == .battery }) {
            glyph = store.batteryGlyph(ceiling: nil, for: config)
        }
        let output = DesignRenderer.renderRetina(
            design,
            values: values,
            height: NSStatusBar.system.thickness,
            zoom: zoom,
            dark: dark,
            battery: glyph
        )
        return output.image
    }

    /// Converts `preview.values` into `ValueOverride`s and supplies safe static fallbacks for any
    /// command variable not covered by `preview`, guaranteeing zero command execution.
    static func staticOverrides(for design: SpriteDesign, preview: SpritePreviewSnapshot?) -> [String: ValueOverride] {
        var result: [String: ValueOverride] = [:]
        if let values = preview?.values {
            for (key, value) in values {
                if key.hasSuffix(".pace") {
                    if let text = value.string { result[key] = ValueOverride(pace: text) }
                    continue
                }
                switch value {
                case .number(let n): result[key] = ValueOverride(number: n)
                case .string(let s): result[key] = ValueOverride(text: s)
                case .bool(let b): result[key] = ValueOverride(text: b ? "true" : "false", number: b ? 1 : 0)
                case .null: result[key] = ValueOverride(missing: true)
                case .array, .object: break
                }
            }
        }
        for variable in design.variables where result[variable.id] == nil {
            if case .command(let cmd) = variable.source {
                switch cmd.output {
                case .number: result[variable.id] = ValueOverride(number: 3)
                case .text, .json: result[variable.id] = ValueOverride(text: "42", number: 42)
                }
            }
        }
        return result
    }

    // MARK: - Helpers

    func specEnvironment() -> SpecEnvironment {
        let catalog = Dictionary(store.catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = store.catalog.map(\.id)
        return SpecEnvironment(
            metric: { catalog[$0] },
            readingIDs: { ids },
            symbolExists: { SpriteSymbols.exists($0) },
            spriteDirectory: { SpriteFolders.directory(for: $0).path },
            hasFiles: { SpriteFolders.hasFiles(in: SpriteFolders.directory(for: $0)) }
        )
    }

    private func capturePreviewSnapshot(for sprite: SpriteConfiguration) -> SpritePreviewSnapshot? {
        guard let design = sprite.design else { return nil }
        var values: [String: JSONValue] = [:]
        for variable in design.variables {
            switch variable.source {
            case .reading(let id):
                if let reading = store.readings[id] {
                    if let number = reading.number { values[variable.id] = .number((number * 10).rounded() / 10) }
                    else if let text = reading.text { values[variable.id] = .string(text) }
                }
            case .command(let source):
                if let result = store.commands.result(for: source.normalized), result.available {
                    if let number = result.number { values[variable.id] = .number(number) }
                    else if let text = result.text { values[variable.id] = .string(text) }
                }
            case .constant(let text):
                values[variable.id] = .string(text)
            }
        }
        return values.isEmpty ? nil : SpritePreviewSnapshot(values: values)
    }

    private func uniqueSpriteName(for desired: String, excludingID: UUID?) -> String {
        let base = String(desired.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = base.isEmpty ? "Imported Sprite" : base
        let existing = Set(store.sprites.filter { $0.id != excludingID }.map { $0.name.lowercased() })
        guard existing.contains(fallback.lowercased()) else { return fallback }
        var index = 2
        while true {
            let suffix = " (\(index))"
            let prefix = String(fallback.prefix(max(1, 40 - suffix.count))).trimmingCharacters(in: .whitespacesAndNewlines)
            let candidate = "\(prefix)\(suffix)"
            if !existing.contains(candidate.lowercased()) { return candidate }
            index += 1
        }
    }

    private func writeSpriteFiles(_ files: [String: String], to directory: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        for (name, content) in files where SpriteFolders.isValidName(name) {
            let fileURL = directory.appendingPathComponent(name)
            try Data(content.utf8).write(to: fileURL, options: .atomic)
            try manager.setAttributes([.posixPermissions: content.hasPrefix("#!") ? 0o755 : 0o644], ofItemAtPath: fileURL.path)
        }
        try SpriteFolders.writeManifest(Array(files.keys), in: directory)
    }

    private static func stripCodeFences(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: .newlines)
        if !lines.isEmpty { lines.removeFirst() }
        if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true { lines.removeLast() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
