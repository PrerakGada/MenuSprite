import AppKit
import SpriteSharing
import SpriteSpec
import SwiftUI
import SystemMonitoring

enum DiscoverSegment: String, CaseIterable, Identifiable {
    case community
    case readings

    var id: String { rawValue }
    var title: String {
        switch self {
        case .community: "Community & Gallery"
        case .readings: "Readings"
        }
    }
}

/// Unified Discover & Community destination: Starter Profiles, Community Sprites & Packs (offline-first + lazy HTTPS),
/// Curated Built-in Sprites, Build with AI Agent CTA, and the full Readings Catalog.
struct DiscoverView: View {
    @ObservedObject var store: MonitoringStore
    let sharing: SpriteImportController?
    let onOpenSprite: ((UUID) -> Void)?
    let onOpenMenuBar: (() -> Void)?

    @State private var segment: DiscoverSegment
    @State private var search = ""
    @State private var selectedCategory = ""
    @State private var safeOnly = false
    @State private var communityIndex: CommunityIndex
    @State private var communitySource: CommunityCatalogSource = .bundled
    @State private var isRefreshingCommunity = false
    @State private var communityError: String?
    @State private var templatePreviews: [String: SpriteConfiguration] = [:]
    @State private var communityPreviewConfigs: [String: (SpriteConfiguration, SpritePreviewSnapshot?)] = [:]
    @State private var copiedPrompt = false
    @State private var copiedSetup = false
    @AppStorage("MenuSprite.OpenReadingGroups") private var openGroupsStored = "CPU|Memory"
    @Environment(\.colorScheme) private var colorScheme

    init(
        store: MonitoringStore,
        sharing: SpriteImportController? = nil,
        initialSegment: DiscoverSegment = .community,
        onOpenSprite: ((UUID) -> Void)? = nil,
        onOpenMenuBar: (() -> Void)? = nil
    ) {
        self.store = store
        self.sharing = sharing
        self.onOpenSprite = onOpenSprite
        self.onOpenMenuBar = onOpenMenuBar
        _segment = State(initialValue: initialSegment)
        _communityIndex = State(initialValue: Self.loadStarterCatalog())
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searching: Bool { !query.isEmpty }
    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            Divider()
            switch segment {
            case .community:
                communityContent
            case .readings:
                readingsContent
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            preparePreviews()
            store.setSurfaceMetrics("discover", Set(SpriteTemplates.all.flatMap(\.readingIDs)))
            if segment == .readings { store.setLibraryOpen(true) }
            refreshCommunity(force: false)
        }
        .onChange(of: segment) { _, next in
            store.setLibraryOpen(next == .readings)
        }
        .onDisappear {
            store.setSurfaceMetrics("discover", [])
            store.setLibraryOpen(false)
        }
        .accessibilityIdentifier("discover-view")
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Picker("Section", selection: $segment) {
                ForEach(DiscoverSegment.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 260)
            .accessibilityIdentifier("discover-segment")

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField(
                    segment == .community ? "Search sprites, profiles, packs…" : "Search all macOS readings…",
                    text: $search
                )
                .textFieldStyle(.plain)
                .accessibilityIdentifier("discover-search")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: 280)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.primary.opacity(0.10)))

            Spacer()

            if let sharing {
                Menu {
                    Button { sharing.promptImportFromFile() } label: {
                        Label("Import .menusprite File…", systemImage: "doc.badge.plus")
                    }
                    Button { sharing.promptImportFromURL() } label: {
                        Label("Import from HTTPS URL…", systemImage: "link.badge.plus")
                    }
                    Button { sharing.importFromClipboard() } label: {
                        Label("Import from Clipboard", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    Label("Import…", systemImage: "square.and.arrow.down")
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)

                Button {
                    sharing.openCommunitySubmission()
                } label: {
                    Label("Submit", systemImage: "arrow.up.right.square")
                }
                .controlSize(.small)
                .help("Share a .menusprite sprite or profile with the MenuSprite community")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Community & Gallery Content

    private var communityContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if !searching && selectedCategory.isEmpty {
                    starterProfilesSection
                }

                communitySection

                if !searching && selectedCategory.isEmpty {
                    aiAgentBanner
                }

                curatedBuiltInsSection
            }
            .padding(20)
        }
    }

    // MARK: 1. Starter Profiles (fixes broken Sets counts via semantic SpriteTemplate.matches)

    private var starterProfilesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Starter Menu Bar Profiles", systemImage: "menubar.rectangle")
                    .font(.system(size: 14, weight: .semibold))
                Text("Switch whole layouts in one click")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(StarterProfilePreset.all) { preset in
                    starterProfileCard(preset)
                }
            }
        }
    }

    private func starterProfileCard(_ preset: StarterProfilePreset) -> some View {
        let matchedCount = preset.allTemplateIDs.filter { !store.sprites(matching: $0, includeVariants: true).isEmpty }.count
        let total = preset.allTemplateIDs.count
        let existingProfile = store.profiles.first { $0.presetID == preset.id }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SymbolImage(name: preset.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(preset.name).font(.system(size: 13.5, weight: .semibold))
                    Text("\(total) sprites · \(preset.leftStripEnabled ? "Left & Right" : "Right side only")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if existingProfile?.id == store.activeProfileID {
                    Text("Active")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }

            Text(preset.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            // Cohesive menu-bar preview strip (Left | notch divider | Right) with trailing fade
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if !preset.leftTemplateIDs.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(preset.leftTemplateIDs, id: \.self) { id in
                                if let cfg = templatePreviews[id] {
                                    retinaPreviewChip(config: cfg, preview: nil, zoom: 0.92)
                                }
                            }
                        }
                        Image(systemName: "capsule.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 2)
                    }
                    HStack(spacing: 4) {
                        ForEach(preset.rightTemplateIDs, id: \.self) { id in
                            if let cfg = templatePreviews[id] {
                                retinaPreviewChip(config: cfg, preview: nil, zoom: 0.92)
                            }
                        }
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 18)
                .padding(.vertical, 6)
            }
            .mask(
                HStack(spacing: 0) {
                    Rectangle().fill(Color.black)
                    LinearGradient(colors: [Color.black, Color.clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 18)
                }
            )
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(
                dark ? Color(white: 0.11) : Color(white: 0.90),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )

            HStack {
                Text(matchedCount == total ? "All \(total) already in your library" : "\(matchedCount) of \(total) already in your library")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if let existingProfile {
                    Button(existingProfile.id == store.activeProfileID ? "Open Menu Bar" : "Switch") {
                        store.switchProfile(to: existingProfile.id)
                        onOpenMenuBar?()
                    }
                    .controlSize(.small)
                } else {
                    Button("Create Profile") {
                        store.createProfile(from: preset, activate: true)
                        onOpenMenuBar?()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("create-profile-\(preset.id)")
                }
            }
        }
        .padding(13)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(existingProfile?.id == store.activeProfileID ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08))
        )
    }

    // MARK: 2. Community Sprites & Packs

    private var communitySection: some View {
        let filtered = communityIndex.filter(
            query: query,
            category: selectedCategory.isEmpty ? nil : selectedCategory,
            kind: nil,
            safeOnly: safeOnly
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label("Community Sprites & Packs", systemImage: "globe")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(filtered.count)")
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .foregroundStyle(.secondary)

                Text(communitySourceLabel)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Spacer()

                Toggle("Readings only", isOn: $safeOnly)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                Button {
                    refreshCommunity(force: true)
                } label: {
                    if isRefreshingCommunity {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help("Refresh community catalog")
                .disabled(isRefreshingCommunity || !CommunityCatalogGating.allowsNetwork())
            }

            // Category filter pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip("All", selected: selectedCategory.isEmpty) { selectedCategory = "" }
                    ForEach(communityIndex.categories, id: \.self) { cat in
                        filterChip(Self.formatCategory(cat), selected: selectedCategory == cat) { selectedCategory = cat }
                    }
                }
            }

            if filtered.isEmpty {
                ContentUnavailableView(
                    "No matching community items",
                    systemImage: "sparkles.rectangle.stack",
                    description: Text("Try clearing filters, importing a .menusprite file, or building one with an AI agent.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 265), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(filtered) { entry in
                        communityCard(entry)
                    }
                }
            }
        }
    }

    private var communitySourceLabel: String {
        switch communitySource {
        case .remote: "Live catalog"
        case .cache: "Cached"
        case .bundled: "Starter catalog (offline-ready)"
        }
    }

    private func communityCard(_ entry: CommunityEntry) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                if let (cfg, preview) = communityPreviewConfigs[entry.id] {
                    retinaPreviewChip(config: cfg, preview: preview, zoom: 1.05)
                } else {
                    HStack(spacing: 5) {
                        SymbolImage(name: entry.icon).font(.system(size: 12))
                        Text(entry.title).font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(dark ? Color(white: 0.12) : Color(white: 0.90), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Spacer(minLength: 4)
                trustPill(hasCommands: entry.hasCommands, kind: entry.kind)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Text("by \(entry.author.name) · v\(entry.version)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(entry.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            if !entry.requires.isEmpty {
                HStack(spacing: 4) {
                    Text("Needs:")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    ForEach(entry.requires.prefix(4), id: \.self) { req in
                        Text(req)
                            .font(.system(size: 10, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 0)

            HStack {
                Text(Self.formatCategory(entry.category))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(entry.kind == .profile ? "Review Profile…" : "Review & Install…") {
                    installCommunityEntry(entry)
                }
                .controlSize(.small)
                .accessibilityIdentifier("install-community-\(entry.id)")
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }

    private func trustPill(hasCommands: Bool, kind: SpriteBundleKind) -> some View {
        let (text, icon, color): (String, String, Color) = {
            if kind == .profile { return ("Profile", "menubar.rectangle", .blue) }
            if kind == .pack { return ("Pack", "square.stack.3d.up", .purple) }
            return hasCommands
                ? ("Scripts", "terminal", .orange)
                : ("Safe", "checkmark.shield.fill", .green)
        }()
        return Label(text, systemImage: icon)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: 3. Build with AI Agent CTA

    private var aiAgentBanner: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor.opacity(0.28), Color.purple.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Build any sprite with your AI coding agent")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("Describe a custom menu bar readout and interactive board to Claude Code, Codex, Antigravity, or Cursor. MenuSprite exports it as a shareable .menusprite file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        "Use the MenuSprite MCP server (read menusprite://guide first) to build a custom menu bar sprite and click-open board for: ",
                        forType: .string
                    )
                    copiedPrompt = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedPrompt = false }
                } label: {
                    Label(copiedPrompt ? "Prompt Copied" : "Copy Prompt", systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
                }
                .controlSize(.small)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("menusprite setup all", forType: .string)
                    copiedSetup = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedSetup = false }
                } label: {
                    Label(copiedSetup ? "Command Copied" : "Copy MCP Setup", systemImage: copiedSetup ? "checkmark" : "terminal")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.accentColor.opacity(0.22)))
    }

    // MARK: 4. Curated Built-in Sprites

    private var curatedBuiltInsSection: some View {
        let shown = SpriteTemplates.all.filter { template in
            guard searching else { return true }
            return "\(template.name) \(template.summary) \(template.category.rawValue) \(template.readingIDs.joined(separator: " "))"
                .localizedStandardContains(query)
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Built-in Sprites", systemImage: "square.grid.2x2")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(shown.count) · Zero scripts")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if shown.isEmpty {
                Text("No built-in sprites match “\(query)”.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(SpriteTemplate.Category.allCases.filter { cat in shown.contains { $0.category == cat } }, id: \.self) { cat in
                    VStack(alignment: .leading, spacing: 10) {
                        Label(cat.rawValue, systemImage: cat.icon)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                            ForEach(shown.filter { $0.category == cat }) { template in
                                builtInTemplateTile(template)
                            }
                        }
                    }
                }
            }
        }
    }

    private func builtInTemplateTile(_ template: SpriteTemplate) -> some View {
        let matched = store.sprites(matching: template.id, includeVariants: true)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                if let preview = templatePreviews[template.id] {
                    retinaPreviewChip(config: preview, preview: nil, zoom: 1.05)
                }
                Spacer(minLength: 0)
            }
            Text(template.name).font(.system(size: 13, weight: .semibold))
            Text(template.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if let first = matched.first {
                    let live = matched.contains { $0.enabled && $0.showInMenuBar }
                    Label(live ? "In menu bar" : "In library", systemImage: live ? "checkmark.circle.fill" : "circle.inset.filled")
                        .font(.caption2)
                        .foregroundStyle(live ? .green : .secondary)
                    Spacer()
                    Button("Edit") {
                        onOpenSprite?(first.id)
                    }
                    Button {
                        let added = store.add(template)
                        onOpenSprite?(added.id)
                    } label: { Image(systemName: "plus") }
                    .help("Add another copy")
                } else {
                    Spacer()
                    Button("Add") {
                        _ = store.add(template)
                    }
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(matched.isEmpty ? Color.primary.opacity(0.08) : Color.accentColor.opacity(0.35))
        )
    }

    // MARK: - Readings Catalog Segment

    private var readingsContent: some View {
        ReadingGroupList(store: store, search: search, expanded: openGroupsBinding) { metric in
            Menu {
                Button {
                    let created = SpriteConfiguration(name: metric.name, symbol: metric.group.icon, metricIDs: [metric.id])
                    let saved = store.save(created)
                    onOpenSprite?(saved.id)
                } label: {
                    Label("New sprite with \(metric.shortName)", systemImage: "plus.square")
                }
                if !store.sprites.isEmpty {
                    Divider()
                    ForEach(store.sprites) { sprite in
                        Button("Add to \(sprite.name)") {
                            addReading(metric, to: sprite)
                        }
                    }
                }
            } label: {
                Image(systemName: "plus.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22)
            .help("Create a sprite or add this reading to an existing sprite")
        }
        .accessibilityIdentifier("discover-readings")
    }

    private var openGroupsBinding: Binding<Set<MetricGroup>> {
        Binding(
            get: { Set(openGroupsStored.split(separator: "|").compactMap { MetricGroup(rawValue: String($0)) }) },
            set: { openGroupsStored = $0.map(\.rawValue).sorted().joined(separator: "|") }
        )
    }

    private func addReading(_ metric: Metric, to config: SpriteConfiguration) {
        var updated = store.sprites.first(where: { $0.id == config.id }) ?? config
        var design = updated.design ?? SpriteDesign.migrated(from: updated, metric: store.knownMetric)
        guard !design.variables.contains(where: { $0.readingID == metric.id }) else { return }
        var format = ValueFormat()
        format.decimals = metric.unit == .watts || metric.unit == .celsius ? 1 : 0
        let stem = metric.shortName.count > 1 && metric.shortName.allSatisfy(\.isLetter) ? metric.shortName : metric.name
        let id = design.freshVariableID(stem)
        design.variables.append(SpriteVariable(id: id, name: metric.name, source: .reading(metric: metric.id), format: format))
        var text = DesignNode.text([.value(id)], size: 12, name: "Value")
        text.style.align = .trailing
        if !design.insert(text, at: .right, of: design.root.id) { design.root.children.append(text) }
        updated.design = design
        store.save(updated)
        store.notice = "Added \(metric.name) to \(updated.name)."
    }

    // MARK: - Helpers

    private static func formatCategory(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ai": "AI"
        case "cli": "CLI"
        default: raw.capitalized
        }
    }

    private func filterChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06), in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
    }

    private func retinaPreviewChip(config: SpriteConfiguration, preview: SpritePreviewSnapshot?, zoom: CGFloat) -> some View {
        Group {
            if let img = SpriteImportController.staticPreviewImage(for: config, preview: preview, store: store, dark: dark, zoom: zoom) {
                Image(nsImage: img)
            } else {
                SymbolImage(name: config.symbol).font(.system(size: 12))
            }
        }
        .padding(.horizontal, 7)
        .frame(height: NSStatusBar.system.thickness + 4)
        .background(dark ? Color(white: 0.13) : Color(white: 0.90), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }

    private func preparePreviews() {
        templatePreviews = Dictionary(uniqueKeysWithValues: SpriteTemplates.all.map { ($0.id, $0.make(metric: store.knownMetric)) })
        rebuildCommunityPreviews(for: communityIndex)
    }

    private func rebuildCommunityPreviews(for index: CommunityIndex) {
        let catalog = Dictionary(store.catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = store.catalog.map(\.id)
        let env = SpecEnvironment(
            metric: { catalog[$0] },
            readingIDs: { ids },
            symbolExists: { SpriteSymbols.exists($0) },
            spriteDirectory: { SpriteFolders.directory(for: $0).path },
            hasFiles: { _ in false }
        )
        var built: [String: (SpriteConfiguration, SpritePreviewSnapshot?)] = [:]
        for entry in index.items {
            guard let embedded = entry.embeddedBundle,
                  let bundle = try? SpriteBundle.decode(embedded) else { continue }
            let (compiled, _) = bundle.compileAll(environment: env)
            if let first = compiled.first {
                let preview = entry.previewValues.map { SpritePreviewSnapshot(values: $0) } ?? first.preview
                built[entry.id] = (first.compiled.config, preview)
            }
        }
        communityPreviewConfigs = built
    }

    private func refreshCommunity(force: Bool) {
        let allowNetwork = CommunityCatalogGating.allowsNetwork()
        guard allowNetwork else { return }
        isRefreshingCommunity = true
        let fallback = communityIndex
        Task { @MainActor in
            defer { isRefreshingCommunity = false }
            let client = CommunityCatalogClient()
            let result = await client.loadIndex(forceRefresh: force, allowNetwork: allowNetwork, bundledFallback: fallback)
            if !result.index.items.isEmpty {
                communityIndex = result.index
                communitySource = result.source
                rebuildCommunityPreviews(for: result.index)
            }
            communityError = result.error
        }
    }

    private func installCommunityEntry(_ entry: CommunityEntry) {
        Task { @MainActor in
            let client = CommunityCatalogClient()
            do {
                let bundle = try await client.fetchBundle(for: entry, allowNetwork: CommunityCatalogGating.allowsNetwork())
                sharing?.presentImport(bundle: bundle, sourceLabel: "Community · \(entry.author.name)")
            } catch {
                sharing?.errorMessage = "Could not load “\(entry.title)”: \(error)"
            }
        }
    }

    /// Loads `StarterCommunityCatalog.json` from the app bundle, falling back to `native/Resources/` during development runs.
    static func loadStarterCatalog() -> CommunityIndex {
        if let bundled = try? CommunityCatalogClient.loadBundledCatalog(bundle: .main) {
            return bundled
        }
        let devURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MenuSprite
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // native
            .appendingPathComponent("Resources/StarterCommunityCatalog.json")
        if let dev = try? CommunityCatalogClient.loadBundledCatalog(explicitURL: devURL) {
            return dev
        }
        return CommunityIndex()
    }
}
