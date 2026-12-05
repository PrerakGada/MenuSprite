import AppKit
import SpriteSharing
import SpriteSpec
import SwiftUI
import SystemMonitoring

// MARK: - Window Root Modifier

/// Attaches MenuSprite's Import Review Sheet, Export Sheet, URL Import prompt, and error alerts to any window root.
struct SpriteSharingSheetsModifier: ViewModifier {
    @ObservedObject var controller: SpriteImportController

    init(controller: SpriteImportController) {
        self.controller = controller
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $controller.importReview) { session in
                SpriteImportSheet(session: session, controller: controller)
            }
            .sheet(item: $controller.exportTarget) { target in
                SpriteExportSheet(target: target, controller: controller)
            }
            .sheet(isPresented: $controller.isShowingURLImportSheet) {
                SpriteImportURLSheet(controller: controller)
            }
            .alert("Import / Export Notice", isPresented: Binding(
                get: { controller.errorMessage != nil },
                set: { if !$0 { controller.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { controller.errorMessage = nil }
            } message: {
                Text(controller.errorMessage ?? "")
            }
    }
}

// MARK: - Import Review Sheet

/// Safe static preview & security review sheet shown before ANY `.menusprite` file, URL, or community item is installed.
/// Never executes shell commands or writes files while displayed.
struct SpriteImportSheet: View {
    @State var session: SpriteImportController.ImportReviewSession
    @ObservedObject var controller: SpriteImportController
    @State private var expandedFiles: Set<String> = []
    @State private var showAuditDetails = false

    init(session: SpriteImportController.ImportReviewSession, controller: SpriteImportController) {
        _session = State(initialValue: session)
        self.controller = controller
        _showAuditDetails = State(initialValue: session.audit.containsExecutableCode || !session.audit.allWarnings.isEmpty)
    }

    private var hasErrors: Bool {
        session.diagnostics.contains { $0.severity == .error } || session.compiledSprites.isEmpty
    }

    private var selectedAuditHasCode: Bool {
        session.audit.sprites.contains { session.selectedSlots.contains($0.slot) && $0.hasExecutableCode }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let summary = session.bundle.meta?.summary, !summary.isEmpty {
                        Text(summary).font(.callout).foregroundStyle(.secondary)
                    }

                    previewStrip

                    if session.bundle.kind == .profile {
                        profileModeSection
                    }

                    if session.compiledSprites.count > 1 {
                        spriteChecklistSection
                    }

                    if !session.existingMatchesBySlot.isEmpty {
                        collisionSection
                    }

                    securityAuditSection

                    if !session.diagnostics.isEmpty {
                        diagnosticsSection
                    }
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: 640, height: min(760, max(540, estimatedHeight)))
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var estimatedHeight: CGFloat {
        var h: CGFloat = 460
        if session.compiledSprites.count > 1 { h += 140 }
        if session.audit.containsExecutableCode { h += 160 }
        if !session.audit.allWarnings.isEmpty { h += 70 }
        return h
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 42, height: 42)
                SymbolImage(name: session.bundle.profile?.icon ?? session.bundle.sprites.first?.icon ?? "sparkles")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(session.bundle.displayTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    kindBadge
                }
                HStack(spacing: 6) {
                    if let author = session.bundle.meta?.author?.name {
                        Text("by \(author)")
                    }
                    if let version = session.bundle.meta?.version {
                        Text("· v\(version)")
                    }
                    Text("· from \(session.sourceLabel)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            trustBadge(for: session.audit)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var kindBadge: some View {
        let label = switch session.bundle.kind {
        case .sprite: "Sprite"
        case .pack: "Pack · \(session.compiledSprites.count)"
        case .profile: "Profile · \(session.compiledSprites.count)"
        }
        return Text(label)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .foregroundStyle(.secondary)
    }

    private func trustBadge(for audit: BundleAuditReport) -> some View {
        let (title, icon, color): (String, String, Color) = {
            if !audit.containsExecutableCode {
                return ("Readings only · Safe", "checkmark.shield.fill", .green)
            }
            let cmdCount = audit.allCommands.count
            let fileCount = audit.allFiles.count
            var parts: [String] = []
            if cmdCount > 0 { parts.append("\(cmdCount) cmd\(cmdCount == 1 ? "" : "s")") }
            if fileCount > 0 { parts.append("\(fileCount) file\(fileCount == 1 ? "" : "s")") }
            return ("Runs " + parts.joined(separator: " · "), "exclamationmark.shield.fill", .orange)
        }()
        return Label(title, systemImage: icon)
            .font(.system(size: 11.5, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: Safe Static Preview Strip

    private var previewStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Static Preview", systemImage: "eye")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Zero commands run during preview")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 12) {
                previewBar(dark: true)
                previewBar(dark: false)
            }
        }
    }

    private func previewBar(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(dark ? "Dark Menu Bar" : "Light Menu Bar")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(session.compiledSprites.filter { session.selectedSlots.contains($0.slot) }, id: \.slot) { entry in
                        if let img = SpriteImportController.staticPreviewImage(
                            for: entry.compiled.config,
                            preview: entry.preview,
                            store: controller.store,
                            dark: dark,
                            zoom: 1.35
                        ) {
                            Image(nsImage: img)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    (dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)),
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .background(
                dark ? Color(white: 0.11) : Color(white: 0.92),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.10))
            )
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Profile Install Mode

    private var profileModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("How to install this profile", systemImage: "menubar.rectangle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Picker("Profile mode", selection: $session.profileInstallMode) {
                ForEach(SpriteImportController.ProfileInstallMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(session.profileInstallMode == .newProfile
                 ? "Adds a separate switchable profile so your current menu bar stays untouched."
                 : "Adds the selected sprites into your currently active menu bar layout.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }

    // MARK: Pack / Profile Sprite Checklist

    private var spriteChecklistSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Included Sprites (\(session.selectedSlots.count) of \(session.compiledSprites.count))", systemImage: "checklist")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(session.selectedSlots.count == session.compiledSprites.count ? "Deselect All" : "Select All") {
                    if session.selectedSlots.count == session.compiledSprites.count {
                        session.selectedSlots.removeAll()
                    } else {
                        session.selectedSlots = Set(session.compiledSprites.map(\.slot))
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            }

            VStack(spacing: 6) {
                ForEach(session.compiledSprites, id: \.slot) { entry in
                    let spriteAudit = session.audit.sprites.first { $0.slot == entry.slot }
                    let isSelected = session.selectedSlots.contains(entry.slot)
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { isSelected },
                            set: { checked in
                                if checked { session.selectedSlots.insert(entry.slot) }
                                else { session.selectedSlots.remove(entry.slot) }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)

                        SymbolImage(name: entry.compiled.config.symbol)
                            .frame(width: 18)
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.compiled.config.name)
                                .font(.system(size: 12.5, weight: .medium))
                            if let side = entry.compiled.side {
                                Text(side == .left ? "Left strip" : "Right menu bar")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        if let spriteAudit {
                            Label(
                                spriteAudit.hasExecutableCode ? "\(spriteAudit.commands.count) cmd" : "Readings only",
                                systemImage: spriteAudit.hasExecutableCode ? "terminal" : "checkmark.circle.fill"
                            )
                            .font(.caption2)
                            .foregroundStyle(spriteAudit.hasExecutableCode ? .orange : .green)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
    }

    // MARK: Collision Resolution

    private var collisionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Name Conflicts", systemImage: "doc.on.doc")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(session.existingMatchesBySlot.keys.sorted(), id: \.self) { slot in
                if let existing = session.existingMatchesBySlot[slot] {
                    HStack {
                        Text("“\(existing.name)” already exists")
                            .font(.caption)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { session.collisionModes[slot] ?? .keepBoth },
                            set: { session.collisionModes[slot] = $0 }
                        )) {
                            ForEach(SpriteImportController.CollisionResolution.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 155)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }

    // MARK: Security & Command Audit

    private var securityAuditSection: some View {
        let audit = session.audit
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showAuditDetails.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: showAuditDetails ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Label(
                        audit.containsExecutableCode ? "Commands & Scripts Review" : "Security & Permissions Summary",
                        systemImage: audit.containsExecutableCode ? "terminal" : "shield"
                    )
                    .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    if !audit.missingTools.isEmpty {
                        Label("Missing \(audit.missingTools.joined(separator: ", "))", systemImage: "wrench.and.screwdriver")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAuditDetails {
                if !audit.allWarnings.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(audit.allWarnings, id: \.self) { warning in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: warning.severity == .high ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill")
                                    .foregroundStyle(warning.severity == .high ? .red : .orange)
                                    .padding(.top, 1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(warning.title)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("\(warning.detail) (\(warning.source))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                (warning.severity == .high ? Color.red : Color.orange).opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        }
                    }
                }

                if !audit.requiredTools.isEmpty {
                    HStack(spacing: 6) {
                        Text("Requires CLIs:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(audit.requiredTools, id: \.self) { tool in
                            let missing = audit.missingTools.contains(tool)
                            Label(tool, systemImage: missing ? "xmark.circle" : "checkmark.circle")
                                .font(.system(size: 11, design: .monospaced))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((missing ? Color.orange : Color.green).opacity(0.12), in: Capsule())
                                .foregroundStyle(missing ? .orange : .green)
                        }
                    }
                }

                let permissions = Array(Set(audit.sprites.flatMap(\.sensitivePermissions))).sorted()
                if !permissions.isEmpty {
                    HStack(spacing: 6) {
                        Text("Uses:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(permissions, id: \.self) { perm in
                            Text(perm)
                                .font(.caption2)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                    }
                }

                if !audit.allCommands.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shell commands (verbatim):")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(Array(audit.allCommands.enumerated()), id: \.offset) { _, cmd in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(cmd.label)
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                    Text(cmd.surface.label + (cmd.background ? " · Background" : ""))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(cmd.command)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding(7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                    }
                }

                if !audit.allFiles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Embedded files:")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(audit.allFiles, id: \.name) { file in
                            let expanded = expandedFiles.contains(file.name)
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    if expanded { expandedFiles.remove(file.name) } else { expandedFiles.insert(file.name) }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                        Image(systemName: file.isExecutable ? "terminal" : "doc.text")
                                            .foregroundStyle(file.isExecutable ? .orange : .secondary)
                                        Text(file.name)
                                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                                        Text("· \(file.bytes) B\(file.isExecutable ? " · executable" : "")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(expanded ? "Hide source" : "Inspect source")
                                            .font(.caption2)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if expanded {
                                    ScrollView([.horizontal, .vertical]) {
                                        Text(file.content)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(8)
                                    }
                                    .frame(maxHeight: 160)
                                    .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }

                if !audit.containsExecutableCode {
                    Text("This bundle only uses MenuSprite's built-in readings and panels. No shell commands or scripts will run.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(
            (audit.containsExecutableCode ? Color.orange.opacity(0.05) : Color.green.opacity(0.05)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke((audit.containsExecutableCode ? Color.orange : Color.green).opacity(0.22))
        )
    }

    // MARK: Diagnostics

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Validation Diagnostics", systemImage: "exclamationmark.bubble")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(session.diagnostics.prefix(6).enumerated()), id: \.offset) { _, diag in
                Text(diag.description)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(diag.severity == .error ? .red : .orange)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Cancel") { controller.importReview = nil }
                .keyboardShortcut(.cancelAction)
            Spacer()
            if selectedAuditHasCode {
                Button("Import Paused") {
                    controller.commitImport(session, paused: true)
                }
                .disabled(hasErrors || session.selectedSlots.isEmpty)
                .help("Install disabled so you can inspect and edit commands in Sprite Studio first")
            }
            Button(primaryActionTitle) {
                controller.commitImport(session, paused: false)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(hasErrors || session.selectedSlots.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var primaryActionTitle: String {
        if session.bundle.kind == .profile && session.profileInstallMode == .newProfile {
            return selectedAuditHasCode ? "Import & Create Profile" : "Add as New Profile"
        }
        if selectedAuditHasCode {
            return "Import & Enable"
        }
        return session.selectedSlots.count == 1 ? "Add to Menu Bar" : "Add \(session.selectedSlots.count) Sprites"
    }
}

// MARK: - Export & Share Sheet

struct SpriteExportSheet: View {
    let target: SpriteImportController.ExportTarget
    @ObservedObject var controller: SpriteImportController

    @State private var title: String
    @State private var summary: String
    @State private var authorName: String
    @State private var authorHandle: String
    @State private var category: String
    @State private var tagsText: String
    @State private var includePreviewValues = true
    @State private var copiedFeedback = false
    @State private var shareAnchorView: NSView?

    private static let categories = ["system", "developer", "ai", "network", "productivity", "fun", "other"]

    init(target: SpriteImportController.ExportTarget, controller: SpriteImportController) {
        self.target = target
        self.controller = controller
        switch target {
        case .sprite(let sprite):
            _title = State(initialValue: sprite.name)
            _summary = State(initialValue: sprite.sourceMeta?.title ?? "")
            _authorName = State(initialValue: sprite.sourceMeta?.author ?? NSFullUserName())
            _authorHandle = State(initialValue: "")
            _category = State(initialValue: "system")
            _tagsText = State(initialValue: "")
        case .profile(let profile):
            _title = State(initialValue: profile.name)
            _summary = State(initialValue: profile.summary)
            _authorName = State(initialValue: NSFullUserName())
            _authorHandle = State(initialValue: "")
            _category = State(initialValue: "system")
            _tagsText = State(initialValue: "profile")
        }
    }

    private var parsedTags: [String] {
        tagsText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func currentBundle() -> SpriteBundle {
        controller.buildExportBundle(
            target: target,
            title: title,
            summary: summary,
            authorName: authorName,
            authorHandle: authorHandle,
            category: category,
            tags: parsedTags,
            includePreviewValues: includePreviewValues
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "square.and.arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isProfile ? "Export Menu Bar Profile" : "Export & Share Sprite")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Creates a portable .menusprite file — local machine IDs and folder paths are stripped.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Button {
                    controller.openCommunitySubmission(for: currentBundle())
                } label: {
                    Label("Submit to Community…", systemImage: "globe")
                }
                .buttonStyle(.link)
                .font(.caption)
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    exportPreviewBanner

                    Form {
                        TextField("Title", text: $title)
                        TextField("Short summary", text: $summary, prompt: Text("What does it show or do?"))
                        HStack {
                            TextField("Author", text: $authorName)
                            TextField("Handle (optional)", text: $authorHandle, prompt: Text("@handle"))
                        }
                        HStack {
                            Picker("Category", selection: $category) {
                                ForEach(Self.categories, id: \.self) { cat in
                                    Text(cat == "ai" ? "AI" : cat.capitalized).tag(cat)
                                }
                            }
                            TextField("Tags", text: $tagsText, prompt: Text("cpu, battery, minimal"))
                        }
                        Toggle(isOn: $includePreviewValues) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Include sample preview values")
                                Text("Embeds static snapshot values so recipients see a live-looking preview without running scripts.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .formStyle(.grouped)
                    .scrollDisabled(true)
                }
                .padding(16)
            }

            Divider()

            HStack(spacing: 10) {
                Button("Close") { controller.exportTarget = nil }
                    .keyboardShortcut(.cancelAction)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer()

                Button {
                    controller.copyBundleJSON(currentBundle())
                    copiedFeedback = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedFeedback = false }
                } label: {
                    Label(copiedFeedback ? "Copied!" : "Copy JSON", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                }
                .fixedSize(horizontal: true, vertical: false)

                Button {
                    controller.shareBundleViaPicker(currentBundle(), anchorView: shareAnchorView)
                } label: {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
                .fixedSize(horizontal: true, vertical: false)
                .background(SharingAnchorBridge(view: $shareAnchorView))

                Button {
                    controller.saveBundleToDisk(currentBundle())
                } label: {
                    Label("Save .menusprite…", systemImage: "arrow.down.doc.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 620, height: 610)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var isProfile: Bool {
        if case .profile = target { return true }
        return false
    }

    private var exportPreviewBanner: some View {
        let previewSprites: [SpriteConfiguration] = {
            switch target {
            case .sprite(let s): return [s]
            case .profile(let p):
                let byID = Dictionary(controller.store.sprites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                return (p.leftSpriteIDs + p.rightSpriteIDs).compactMap { byID[$0] }
            }
        }()
        return HStack(spacing: 10) {
            ForEach([true, false], id: \.self) { dark in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(previewSprites) { sprite in
                            if let img = SpriteImportController.staticPreviewImage(
                                for: sprite,
                                preview: nil,
                                store: controller.store,
                                dark: dark,
                                zoom: 1.25
                            ) {
                                Image(nsImage: img)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        (dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)),
                                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    )
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                }
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .background(
                    dark ? Color(white: 0.11) : Color(white: 0.92),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }
        }
    }
}

/// Captures an underlying `NSView` so `NSSharingServicePicker` anchors directly to the Share button.
private struct SharingAnchorBridge: NSViewRepresentable {
    @Binding var view: NSView?
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { view = v }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Import from URL Sheet

struct SpriteImportURLSheet: View {
    @ObservedObject var controller: SpriteImportController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Import from HTTPS URL", systemImage: "link.badge.plus")
                .font(.headline)
            Text("Paste a direct https:// link to a .menusprite or SpriteSpec JSON file (for example a GitHub raw or Gist link). You will review all commands before anything is installed.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("https://example.com/my-sprite.menusprite", text: $controller.urlInput)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { controller.isShowingURLImportSheet = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if controller.isFetchingRemote {
                    ProgressView().controlSize(.small)
                }
                Button("Fetch & Review") {
                    controller.importFromRemoteURL(controller.urlInput)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(controller.isFetchingRemote || controller.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
