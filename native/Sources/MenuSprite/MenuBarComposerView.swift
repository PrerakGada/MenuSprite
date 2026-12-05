import AppKit
import SwiftUI
import SystemMonitoring
import UniformTypeIdentifiers

/// Live visual workbench for planning the entire macOS menu bar: switchable Profiles, a 3-zone
/// interactive menu bar canvas (Left Strip | Notch | Right Menu Bar) with Retina-rendered sprites,
/// drag-and-drop reordering across zones and a Hidden/Paused tray, width/overflow metering, and
/// backdrop previews (Dark, Light, Wallpaper).
struct MenuBarComposerView: View {
    @ObservedObject var store: MonitoringStore
    @ObservedObject private var placement = SpritePlacement.shared
    var sharing: SpriteImportController? = nil
    @Binding var selectedSpriteID: UUID?
    let onEdit: (SpriteConfiguration) -> Void
    let onNewSprite: () -> Void
    var onOpenDiscover: (() -> Void)? = nil
    var onOpenStripSettings: (() -> Void)? = nil

    @AppStorage("MenuSprite.ComposerBackdrop") private var backdropRaw = ComposerBackdrop.dark.rawValue
    @AppStorage("MenuSprite.ComposerNotched") private var notchedPreview = true
    @State private var dropHighlight: DropZoneTarget?
    @State private var showingProfileSheet: ProfileDialogMode?
    @State private var showingStripPopover = false
    @State private var spacingSaved = MenuBarSpacing.current()
    @State private var spacingFailed = false

    private var backdrop: ComposerBackdrop {
        get { ComposerBackdrop(rawValue: backdropRaw) ?? .dark }
        nonmutating set { backdropRaw = newValue.rawValue }
    }

    private var backdropBinding: Binding<ComposerBackdrop> {
        Binding(get: { backdrop }, set: { backdrop = $0 })
    }

    /// Sprites currently placed on the Left Strip in exact display order.
    private var leftSprites: [SpriteConfiguration] {
        store.sprites.filter { $0.showInMenuBar && placement.isLeft($0.id) }
    }

    /// Sprites currently placed on the Right Menu Bar in exact display order.
    private var rightSprites: [SpriteConfiguration] {
        store.sprites.filter { $0.showInMenuBar && !placement.isLeft($0.id) }
    }

    /// Sprites stored in the library but not currently shown in the active profile's menu bar.
    private var hiddenSprites: [SpriteConfiguration] {
        store.sprites.filter { !$0.showInMenuBar }
    }

    private var selectedSprite: SpriteConfiguration? {
        selectedSpriteID.flatMap { id in store.sprites.first { $0.id == id } }
    }

    var body: some View {
        VStack(spacing: 0) {
            profileHeader
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    menuBarCanvasCard
                    if let selected = selectedSprite {
                        selectedActionBar(for: selected)
                    }
                    activeZonesGrid
                    hiddenTraySection
                }
                .padding(20)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            spacingSaved = MenuBarSpacing.current()
            if let selectedSpriteID, !store.sprites.contains(where: { $0.id == selectedSpriteID }) {
                self.selectedSpriteID = nil
            }
        }
        .sheet(item: $showingProfileSheet) { mode in
            ProfileNameSheet(mode: mode, store: store)
        }
        .accessibilityIdentifier("menubar-composer")
    }

    // MARK: - Profile Header

    private var profileHeader: some View {
        HStack(spacing: 10) {
            profileSwitcherMenu
            if store.profiles.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(store.profiles.prefix(5)) { profile in
                            let active = profile.id == store.activeProfileID
                            Button {
                                store.switchProfile(to: profile.id)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: profile.symbol)
                                        .font(.system(size: 10.5, weight: .medium))
                                    Text(profile.name)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(
                                    active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(active ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                                .foregroundStyle(active ? Color.accentColor : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("profile-pill-\(profile.name.lowercased())")
                        }
                    }
                }
                .frame(maxWidth: 380)
            }

            Spacer(minLength: 8)

            Button {
                onNewSprite()
            } label: {
                Label("New Sprite", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("composer-new-sprite")

            if let onOpenDiscover {
                Button {
                    onOpenDiscover()
                } label: {
                    Label("Discover", systemImage: "sparkles.rectangle.stack")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("composer-discover")
            }

            if let sharing {
                Menu {
                    Button { sharing.promptImportFromFile() } label: {
                        Label("Import .menusprite File…", systemImage: "doc.badge.plus")
                    }
                    Button { sharing.promptImportFromURL() } label: {
                        Label("Import from URL…", systemImage: "link.badge.plus")
                    }
                    Button { sharing.importFromClipboard() } label: {
                        Label("Paste JSON from Clipboard", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Import sprite or profile")
                .accessibilityLabel("Import sprite or profile")
                .accessibilityIdentifier("composer-import")
            }

            Button { store.refresh() } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("r", modifiers: .command)
            .help("Refresh readings (⌘R)")
            .accessibilityLabel("Refresh readings")
            .accessibilityIdentifier("refresh-monitoring")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
    }

    private var profileSwitcherMenu: some View {
        let active = store.activeProfile
        return Menu {
            Section("Profiles") {
                ForEach(store.profiles) { profile in
                    let isActive = profile.id == store.activeProfileID
                    Button {
                        store.switchProfile(to: profile.id)
                    } label: {
                        Label(
                            isActive ? "\(profile.name) · Active" : "\(profile.name) (\(profile.visibleCount))",
                            systemImage: isActive ? "checkmark" : profile.symbol
                        )
                    }
                }
            }
            Divider()
            Button {
                showingProfileSheet = .create
            } label: {
                Label("New Blank Profile…", systemImage: "plus.rectangle.on.rectangle")
            }
            Menu {
                ForEach(StarterProfilePreset.all) { preset in
                    Button {
                        store.createProfile(from: preset)
                    } label: {
                        Label(preset.name, systemImage: preset.symbol)
                    }
                }
            } label: {
                Label("New from Starter Preset", systemImage: "wand.and.stars")
            }
            if let active {
                Divider()
                Button {
                    store.duplicateProfile(active.id)
                } label: {
                    Label("Duplicate “\(active.name)”", systemImage: "doc.on.doc")
                }
                Button {
                    showingProfileSheet = .rename(active)
                } label: {
                    Label("Rename “\(active.name)”…", systemImage: "pencil")
                }
                if let sharing {
                    Button {
                        sharing.presentExport(profile: active)
                    } label: {
                        Label("Export Profile (.menusprite)…", systemImage: "square.and.arrow.up")
                    }
                }
                Divider()
                Button(role: .destructive) {
                    store.deleteProfile(active.id)
                } label: {
                    Label("Delete “\(active.name)”", systemImage: "trash")
                }
                .disabled(store.profiles.count <= 1)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: active?.symbol ?? "menubar.rectangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(active?.name ?? "Default")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("· \(leftSprites.count + rightSprites.count)")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch or manage menu bar profiles")
        .accessibilityIdentifier("profile-switcher")
    }

    // MARK: - Live 3-Zone Menu Bar Canvas

    private var menuBarCanvasCard: some View {
        let budget = computeWidthBudget()
        let isDarkBar = backdrop.usesLightInk
        return VStack(spacing: 0) {
            ZStack {
                backdrop.backgroundView
                VStack(spacing: 0) {
                    // Simulated macOS menu bar strip
                    let leftIsActive = placement.enabled && !leftSprites.isEmpty
                    HStack(spacing: 0) {
                        leftBarZone(isDarkBar: isDarkBar)
                            .frame(
                                minWidth: leftIsActive ? 160 : 175,
                                maxWidth: leftIsActive ? .infinity : 225,
                                alignment: .leading
                            )
                            .layoutPriority(leftIsActive ? 1 : 0)
                        if notchedPreview {
                            notchCutout
                                .padding(.horizontal, 6)
                        } else {
                            Spacer(minLength: 14)
                        }
                        rightBarZone(isDarkBar: isDarkBar)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .layoutPriority(1)
                    }
                    .frame(height: notchedPreview ? 34 : 28)
                    .padding(.horizontal, 10)
                    .background(backdrop.barOverlay)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(isDarkBar ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                            .frame(height: 0.5)
                    }

                    // Subtle desktop hint strip below the bar so it reads unmistakably as a live macOS menu bar
                    HStack {
                        Label("Drag sprites to reorder or move between Left Strip & Right Bar · Double-click to edit",
                              systemImage: "hand.draw")
                            .font(.system(size: 11))
                            .foregroundStyle(isDarkBar ? Color.white.opacity(0.68) : Color.black.opacity(0.58))
                        Spacer()
                        if !placement.enabled && !leftSprites.isEmpty {
                            Button("Enable Left Strip") {
                                placement.enabled = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 12))

            Divider()

            // Canvas toolbar: Width/Overflow budget + Backdrop + Display + Strip/Spacing popover
            HStack(spacing: 12) {
                budgetBadge(label: "Left", used: budget.leftUsed, limit: budget.leftBudget, enabled: placement.enabled)
                budgetBadge(label: "Right", used: budget.rightUsed, limit: budget.rightBudget, enabled: true)

                Spacer(minLength: 8)

                Picker("Backdrop", selection: backdropBinding) {
                    ForEach(ComposerBackdrop.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 196)
                .controlSize(.small)
                .help("Preview sprites on a dark, light, or wallpaper menu bar")
                .accessibilityIdentifier("composer-backdrop")

                Button {
                    notchedPreview.toggle()
                } label: {
                    Label(notchedPreview ? "Notch" : "Wide", systemImage: notchedPreview ? "laptopcomputer" : "display")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Toggle notched MacBook vs external display preview")
                .accessibilityIdentifier("composer-notch-toggle")

                Button {
                    spacingSaved = MenuBarSpacing.current()
                    showingStripPopover.toggle()
                } label: {
                    Label("Bar & Strip", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .popover(isPresented: $showingStripPopover, arrowEdge: .bottom) {
                    barAndStripPopover
                }
                .accessibilityIdentifier("composer-strip-settings")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 12, bottomTrailingRadius: 12, topTrailingRadius: 0))
        }
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        .accessibilityIdentifier("menubar-canvas")
    }

    private var notchCutout: some View {
        UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 7, bottomTrailingRadius: 7, topTrailingRadius: 0)
            .fill(Color.black)
            .frame(width: 84, height: 21)
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay(
                Circle()
                    .fill(Color(white: 0.16))
                    .frame(width: 4.5, height: 4.5)
                    .offset(y: -2)
            )
    }

    private func leftBarZone(isDarkBar: Bool) -> some View {
        let stripDark = placement.background == .black || placement.background == .glass ? true : isDarkBar
        let isZoneDrop = dropHighlight == .leftZone
        let ink = isDarkBar ? Color.white : Color.black

        return HStack(spacing: 8) {
            Image(systemName: "apple.logo")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ink.opacity(0.9))
            Text("Finder")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(ink.opacity(0.9))

            // Left Strip pill / drop surface
            ZStack(alignment: .leading) {
                if leftSprites.isEmpty || !placement.enabled {
                    HStack(spacing: 10) {
                        Text("File").opacity(0.35)
                        Text("Edit").opacity(0.35)
                        Text("View").opacity(0.35)
                        if isZoneDrop {
                            Text("Drop here for Left Strip")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 6)
                }

                if !leftSprites.isEmpty && placement.enabled {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(leftSprites) { sprite in
                                canvasSpritePill(sprite, side: .left, darkInk: stripDark)
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                    }
                    .background(leftStripSurface(isDarkBar: isDarkBar))
                    .clipShape(Capsule())
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .padding(.horizontal, 2)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isZoneDrop ? Color.accentColor.opacity(0.16) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isZoneDrop ? Color.accentColor : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            )
            .onDrop(of: [.plainText], delegate: ComposerZoneDropDelegate(
                target: .leftZone,
                highlight: $dropHighlight,
                onDropID: { id in moveSprite(id, toSide: .left, before: nil) }
            ))
        }
    }

    @ViewBuilder
    private func leftStripSurface(isDarkBar: Bool) -> some View {
        switch placement.background {
        case .black:
            Color.black.opacity(0.92)
        case .glass:
            Color.black.opacity(0.52)
                .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.75))
        case .wallpaper:
            (isDarkBar ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                .overlay(Capsule().stroke(isDarkBar ? Color.white.opacity(0.12) : Color.black.opacity(0.12), lineWidth: 0.5))
        }
    }

    private func rightBarZone(isDarkBar: Bool) -> some View {
        let isZoneDrop = dropHighlight == .rightZone
        let ink = isDarkBar ? Color.white : Color.black
        let itemSpacing: CGFloat = {
            switch spacingSaved.preset {
            case .some(.none): return 2
            case .some(.verySmall): return 4
            case .some(.small): return 6
            default: return 8
            }
        }()

        return HStack(spacing: 8) {
            ZStack(alignment: .trailing) {
                if rightSprites.isEmpty {
                    Text(isZoneDrop ? "Drop here for Right Bar" : "Right bar empty")
                        .font(.system(size: 11, weight: isZoneDrop ? .semibold : .regular))
                        .foregroundStyle(isZoneDrop ? Color.accentColor : ink.opacity(0.45))
                        .padding(.horizontal, 8)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: itemSpacing) {
                            ForEach(rightSprites) { sprite in
                                canvasSpritePill(sprite, side: .right, darkInk: isDarkBar)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: itemSpacing) {
                                ForEach(rightSprites) { sprite in
                                    canvasSpritePill(sprite, side: .right, darkInk: isDarkBar)
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                        }
                        .defaultScrollAnchor(.trailing)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .trailing)
            .padding(.trailing, 2)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isZoneDrop ? Color.accentColor.opacity(0.16) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isZoneDrop ? Color.accentColor : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            )
            .onDrop(of: [.plainText], delegate: ComposerZoneDropDelegate(
                target: .rightZone,
                highlight: $dropHighlight,
                onDropID: { id in moveSprite(id, toSide: .right, before: nil) }
            ))

            // MenuSprite's own brand Hub icon (always pinned right)
            hubBrandPreview(darkInk: isDarkBar)

            // Ghosted macOS system items for real-world context
            HStack(spacing: 7) {
                Image(systemName: "switch.2")
                    .font(.system(size: 11.5))
                Text("4:09 PM")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(ink.opacity(0.55))
            .fixedSize()
        }
    }

    private func hubBrandPreview(darkInk: Bool) -> some View {
        Group {
            if let image = MenuBarIconChoice.currentImage() {
                Image(nsImage: image)
                    .renderingMode(image.isTemplate ? .template : .original)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 16)
                    .foregroundStyle(darkInk ? Color.white : Color.black)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundStyle(darkInk ? Color.white : Color.black)
            }
        }
        .padding(.horizontal, 3)
        .help("MenuSprite Hub icon (always stays on the right)")
    }

    private func canvasSpritePill(_ sprite: SpriteConfiguration, side: BarSide, darkInk: Bool) -> some View {
        let selected = selectedSpriteID == sprite.id
        let isBeforeDrop = dropHighlight == .beforeSprite(sprite.id)
        let rendered = renderRetinaSprite(sprite, dark: darkInk, zoom: 1)

        return HStack(spacing: 0) {
            if isBeforeDrop {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 2.5, height: 18)
                    .padding(.trailing, 3)
            }
            Group {
                if let rendered {
                    Image(nsImage: rendered.image)
                        .frame(width: rendered.size.width, height: rendered.size.height)
                } else {
                    HStack(spacing: 3) {
                        SymbolImage(name: sprite.symbol).font(.system(size: 11))
                        Text(sprite.enabled ? store.menuText(sprite) : sprite.name)
                            .font(.system(size: 11))
                            .lineLimit(1)
                    }
                    .foregroundStyle(darkInk ? Color.white : Color.black)
                }
            }
            .opacity(sprite.enabled ? 1 : 0.45)
            .padding(.horizontal, 2.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(selected ? Color.accentColor.opacity(0.28) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(selected ? Color.accentColor : .clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                selectedSpriteID = sprite.id
                onEdit(sprite)
            }
            .onTapGesture {
                selectedSpriteID = selected ? nil : sprite.id
            }
            .onDrag {
                NSItemProvider(object: ComposerDragCodec.encode(sprite.id) as NSString)
            }
            .onDrop(of: [.plainText], delegate: ComposerZoneDropDelegate(
                target: .beforeSprite(sprite.id),
                highlight: $dropHighlight,
                onDropID: { draggedID in
                    guard draggedID != sprite.id else { return }
                    moveSprite(draggedID, toSide: side, before: sprite.id)
                }
            ))
            .contextMenu { spriteContextMenu(sprite) }
            .help("\(sprite.name) (\(Int(rendered?.size.width ?? 24)) pt) · Click to select, double-click to edit, drag to reorder")
            .accessibilityLabel("\(sprite.name) on \(side == .left ? "left strip" : "right menu bar")")
            .accessibilityIdentifier("canvas-sprite-\(sprite.id)")
        }
    }

    // MARK: - Width & Overflow Budget

    private struct WidthBudget {
        let leftUsed: CGFloat
        let leftBudget: CGFloat
        let rightUsed: CGFloat
        let rightBudget: CGFloat
    }

    private func computeWidthBudget() -> WidthBudget {
        let screenWidth = NSScreen.main?.frame.width ?? 1512
        let hasRealNotch = (NSScreen.main?.safeAreaInsets.top ?? 0) > 0
        let leftLimit: CGFloat
        let rightLimit: CGFloat
        if notchedPreview {
            let half = (hasRealNotch ? screenWidth : 1512) / 2 - 110
            leftLimit = max(240, half - 135) // minus Apple menu + app name
            rightLimit = max(240, half - 170) // minus Control Center + clock + hub
        } else {
            leftLimit = max(320, screenWidth * 0.44 - 135)
            rightLimit = max(320, screenWidth * 0.44 - 170)
        }

        let leftWidths = leftSprites.map { measuredWidth(of: $0) }
        let stripPadding: CGFloat = 8
        let stripSpacing: CGFloat = 10
        let leftUsed: CGFloat = leftWidths.isEmpty ? 0
            : stripPadding * 2 + leftWidths.reduce(0, +) + stripSpacing * CGFloat(max(0, leftWidths.count - 1))

        let rightSpacing = CGFloat(spacingSaved.spacing ?? MenuBarSpacing.systemDefault)
        let rightWidths = rightSprites.map { measuredWidth(of: $0) }
        let rightUsed: CGFloat = rightWidths.isEmpty ? 0
            : rightWidths.reduce(0, +) + max(4, min(14, rightSpacing)) * CGFloat(max(0, rightWidths.count - 1))

        return WidthBudget(leftUsed: leftUsed, leftBudget: leftLimit, rightUsed: rightUsed, rightBudget: rightLimit)
    }

    private func measuredWidth(of sprite: SpriteConfiguration) -> CGFloat {
        if sprite.enabled, let output = store.renderDesign(sprite) {
            return ceil(output.size.width)
        }
        return 36
    }

    private func budgetBadge(label: String, used: CGFloat, limit: CGFloat, enabled: Bool) -> some View {
        let ratio = limit > 0 ? used / limit : 0
        let overflow = enabled && ratio > 1.0
        let tight = enabled && ratio > 0.8 && !overflow
        let tint: Color = !enabled ? .secondary : (overflow ? .red : (tight ? .orange : .green))

        return HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            if !enabled {
                Text("Off")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                Text("\(Int(used)) / \(Int(limit)) pt")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(overflow ? .red : .secondary)
                if overflow {
                    Text("Overflow")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    // MARK: - Bar & Strip Quick Popover

    private var barAndStripPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Menu Bar & Left Strip")
                .font(.headline)

            LeftStripControls(compact: true)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Right-side item spacing")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Picker("Spacing", selection: Binding<MenuBarSpacing.Preset?>(
                    get: { spacingSaved.preset },
                    set: { preset in
                        guard let preset else { return }
                        spacingFailed = !MenuBarSpacing.apply(preset)
                        spacingSaved = MenuBarSpacing.current()
                        if let activeID = store.activeProfileID {
                            store.updateProfileSettings(activeID, spacingPreset: .some(preset.rawValue))
                        }
                    }
                )) {
                    ForEach(MenuBarSpacing.Preset.allCases) { preset in
                        Text(preset.title).tag(Optional(preset))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                if spacingFailed {
                    Text("macOS did not accept the spacing change.")
                        .font(.caption2).foregroundStyle(.red)
                } else if spacingSaved != MenuBarSpacing.atLaunch {
                    HStack {
                        Text("Relaunch to apply spacing to MenuSprite.")
                            .font(.caption2).foregroundStyle(.orange)
                        Spacer()
                        Button("Relaunch") { MenuBarSpacing.relaunch() }
                            .controlSize(.mini)
                    }
                }
            }

            if let onOpenStripSettings {
                Divider()
                Button {
                    showingStripPopover = false
                    onOpenStripSettings()
                } label: {
                    Label("All Menu Bar & Strip Settings…", systemImage: "gearshape")
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    // MARK: - Selected Sprite Inline Action Bar

    private func selectedActionBar(for sprite: SpriteConfiguration) -> some View {
        let onBar = sprite.showInMenuBar
        let isLeft = onBar && placement.isLeft(sprite.id)
        let sideLabel = !onBar ? (sprite.enabled ? "Background" : "Hidden") : (isLeft ? "Left Strip" : "Right Bar")
        let width = Int(measuredWidth(of: sprite))
        let sideList = isLeft ? leftSprites : rightSprites
        let idx = sideList.firstIndex { $0.id == sprite.id }

        return HStack(spacing: 10) {
            MenuBarChip(config: sprite, store: store)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(sprite.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(sideLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Text("\(width) pt wide · refreshes every \(Int(sprite.interval)) s")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if onBar, let idx {
                HStack(spacing: 2) {
                    Button {
                        nudgeSprite(sprite.id, side: isLeft ? .left : .right, delta: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(idx == 0)
                    .help("Move earlier")
                    Button {
                        nudgeSprite(sprite.id, side: isLeft ? .left : .right, delta: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(idx >= sideList.count - 1)
                    .help("Move later")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    moveSprite(sprite.id, toSide: isLeft ? .right : .left, before: nil)
                } label: {
                    Label(isLeft ? "Move Right" : "Move Left", systemImage: isLeft ? "arrow.right.to.line" : "arrow.left.to.line")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button {
                    moveSprite(sprite.id, toSide: .right, before: nil)
                } label: {
                    Label("Add to Bar", systemImage: "menubar.rectangle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                toggleShowInBar(sprite)
            } label: {
                Image(systemName: sprite.showInMenuBar ? "eye" : "eye.slash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(sprite.showInMenuBar ? "Hide from menu bar" : "Show in menu bar")

            Button {
                store.setEnabled(sprite.id, !sprite.enabled)
            } label: {
                Image(systemName: sprite.enabled ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(sprite.enabled ? "Pause readings" : "Resume readings")

            if let sharing {
                Button {
                    sharing.presentExport(sprite: sprite)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Export .menusprite")
            }

            Button {
                onEdit(sprite)
            } label: {
                Label("Edit in Studio", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("selected-edit-studio")

            Menu {
                spriteContextMenu(sprite)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor.opacity(0.28), lineWidth: 1))
        .accessibilityIdentifier("selected-sprite-bar")
    }

    // MARK: - Active Bar Columns (Left Strip | Right Menu Bar)

    private var activeZonesGrid: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) {
                zoneCard(title: "Left Strip", subtitle: "Over front app menus", icon: "menubar.dock.rectangle",
                         side: .left, sprites: leftSprites, dimmed: !placement.enabled)
                zoneCard(title: "Right Menu Bar", subtitle: "Beside Control Center & clock", icon: "menubar.arrow.up.rectangle",
                         side: .right, sprites: rightSprites, dimmed: false)
            }
            VStack(spacing: 14) {
                zoneCard(title: "Left Strip", subtitle: "Over front app menus", icon: "menubar.dock.rectangle",
                         side: .left, sprites: leftSprites, dimmed: !placement.enabled)
                zoneCard(title: "Right Menu Bar", subtitle: "Beside Control Center & clock", icon: "menubar.arrow.up.rectangle",
                         side: .right, sprites: rightSprites, dimmed: false)
            }
        }
    }

    private func zoneCard(title: String, subtitle: String, icon: String, side: BarSide,
                          sprites: [SpriteConfiguration], dimmed: Bool) -> some View {
        let dropTarget: DropZoneTarget = side == .left ? .leftCard : .rightCard
        let highlighted = dropHighlight == dropTarget

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text("\(sprites.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                Text(dimmed ? "Strip disabled" : subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if sprites.isEmpty {
                HStack {
                    Spacer()
                    VStack(spacing: 4) {
                        Text(side == .left ? "No sprites on the Left Strip" : "No sprites on the Right Menu Bar")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("Drag a sprite here to place it on this side.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 18)
                    Spacer()
                }
                .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
            } else {
                VStack(spacing: 6) {
                    ForEach(sprites) { sprite in
                        composerSpriteRow(sprite, side: side)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(highlighted ? Color.accentColor : Color.primary.opacity(0.09), lineWidth: highlighted ? 1.5 : 1)
        )
        .opacity(dimmed ? 0.72 : 1)
        .onDrop(of: [.plainText], delegate: ComposerZoneDropDelegate(
            target: dropTarget,
            highlight: $dropHighlight,
            onDropID: { id in moveSprite(id, toSide: side, before: nil) }
        ))
    }

    private func composerSpriteRow(_ sprite: SpriteConfiguration, side: BarSide) -> some View {
        let selected = selectedSpriteID == sprite.id
        let isDropBefore = dropHighlight == .beforeRow(sprite.id)

        return VStack(spacing: 0) {
            if isDropBefore {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(height: 2.5)
                    .padding(.bottom, 4)
            }
            HStack(spacing: 9) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .help("Drag to reorder or move across sides")

                MenuBarChip(config: sprite, store: store)

                VStack(alignment: .leading, spacing: 1) {
                    Text(sprite.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    if !sprite.enabled {
                        Text("Paused")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    moveSprite(sprite.id, toSide: side == .left ? .right : .left, before: nil)
                } label: {
                    Image(systemName: side == .left ? "arrow.right" : "arrow.left")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(side == .left ? "Move to Right Menu Bar" : "Move to Left Strip")

                Button {
                    toggleShowInBar(sprite)
                } label: {
                    Image(systemName: "eye")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Move to Hidden Tray")
                .accessibilityIdentifier("visible-\(sprite.id)")

                Button("Edit") {
                    selectedSpriteID = sprite.id
                    onEdit(sprite)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityIdentifier("edit-\(sprite.id)")

                Menu {
                    spriteContextMenu(sprite)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 18)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.06), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                selectedSpriteID = sprite.id
                onEdit(sprite)
            }
            .onTapGesture {
                selectedSpriteID = selected ? nil : sprite.id
            }
            .onDrag {
                NSItemProvider(object: ComposerDragCodec.encode(sprite.id) as NSString)
            }
            .onDrop(of: [.plainText], delegate: ComposerZoneDropDelegate(
                target: .beforeRow(sprite.id),
                highlight: $dropHighlight,
                onDropID: { draggedID in
                    guard draggedID != sprite.id else { return }
                    moveSprite(draggedID, toSide: side, before: sprite.id)
                }
            ))
            .contextMenu { spriteContextMenu(sprite) }
        }
    }

    // MARK: - Hidden / Paused Tray

    private var hiddenTraySection: some View {
        let highlighted = dropHighlight == .hiddenTray

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "tray")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Hidden & Paused Tray")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(hiddenSprites.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                Text("Saved in your library · paused sprites use 0% CPU · drag any sprite here to hide it")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if hiddenSprites.isEmpty {
                HStack {
                    Spacer()
                    Text(highlighted ? "Release to hide from this profile's menu bar" : "Drop a sprite here to hide it from the active profile without deleting it.")
                        .font(.caption)
                        .foregroundStyle(highlighted ? Color.accentColor : .secondary)
                        .padding(.vertical, 14)
                    Spacer()
                }
                .background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 8))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                    ForEach(hiddenSprites) { sprite in
                        hiddenTrayTile(sprite)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            highlighted ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(highlighted ? Color.accentColor : Color.primary.opacity(0.09),
                        style: StrokeStyle(lineWidth: highlighted ? 1.5 : 1, dash: highlighted ? [5, 3] : []))
        )
        .onDrop(of: [.plainText], delegate: ComposerZoneDropDelegate(
            target: .hiddenTray,
            highlight: $dropHighlight,
            onDropID: { id in hideSpriteToTray(id) }
        ))
        .accessibilityIdentifier("hidden-tray")
    }

    private func hiddenTrayTile(_ sprite: SpriteConfiguration) -> some View {
        let selected = selectedSpriteID == sprite.id
        return HStack(spacing: 8) {
            MenuBarChip(config: sprite, store: store)
                .opacity(0.85)
            VStack(alignment: .leading, spacing: 2) {
                Text(sprite.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text(sprite.enabled ? "Background" : "Paused · 0% CPU")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Menu {
                Button("Add to Left Strip") { moveSprite(sprite.id, toSide: .left, before: nil) }
                Button("Add to Right Bar") { moveSprite(sprite.id, toSide: .right, before: nil) }
                Divider()
                Button("Edit in Studio") { onEdit(sprite) }
                if let sharing {
                    Button("Export .menusprite…") { sharing.presentExport(sprite: sprite) }
                }
                Divider()
                Button("Delete Sprite", role: .destructive) { removeSprite(sprite.id) }
            } label: {
                Label("Show", systemImage: "plus")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.06), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selectedSpriteID = sprite.id
            onEdit(sprite)
        }
        .onTapGesture {
            selectedSpriteID = selected ? nil : sprite.id
        }
        .onDrag {
            NSItemProvider(object: ComposerDragCodec.encode(sprite.id) as NSString)
        }
        .contextMenu { spriteContextMenu(sprite) }
    }

    // MARK: - Context Menu & Actions

    @ViewBuilder
    private func spriteContextMenu(_ sprite: SpriteConfiguration) -> some View {
        let onBar = sprite.showInMenuBar
        let isLeft = onBar && placement.isLeft(sprite.id)
        Button("Edit in Studio…") { onEdit(sprite) }
        Divider()
        if !onBar || !isLeft {
            Button("Move to Left Strip") { moveSprite(sprite.id, toSide: .left, before: nil) }
        }
        if !onBar || isLeft {
            Button("Move to Right Bar") { moveSprite(sprite.id, toSide: .right, before: nil) }
        }
        if onBar {
            Button("Hide to Tray") { hideSpriteToTray(sprite.id) }
        }
        Button(sprite.enabled ? "Pause Readings" : "Resume Readings") {
            store.setEnabled(sprite.id, !sprite.enabled)
        }
        Divider()
        Button("Duplicate") { duplicateSprite(sprite) }
        if let sharing {
            Button("Export .menusprite…") { sharing.presentExport(sprite: sprite) }
        }
        Divider()
        Button("Remove Sprite", role: .destructive) { removeSprite(sprite.id) }
    }

    private func renderRetinaSprite(_ config: SpriteConfiguration, dark: Bool, zoom: CGFloat) -> DesignRenderer.Output? {
        guard config.enabled, let design = config.design else { return nil }
        var glyph: BatteryGlyph?
        if design.root.flattened.contains(where: { $0.kind == .battery }) {
            glyph = store.batteryGlyph(ceiling: nil)
            glyph?.percentInside = config.enabled
        }
        return DesignRenderer.renderRetina(
            design,
            values: store.designValues(design),
            height: NSStatusBar.system.thickness,
            zoom: zoom,
            dark: dark,
            battery: glyph
        )
    }

    private func moveSprite(_ id: UUID, toSide side: BarSide, before targetID: UUID?) {
        var leftIDs = leftSprites.map(\.id).filter { $0 != id }
        var rightIDs = rightSprites.map(\.id).filter { $0 != id }
        let backgroundIDs = hiddenSprites.filter { $0.enabled && $0.id != id }.map(\.id)

        switch side {
        case .left:
            if let targetID, let idx = leftIDs.firstIndex(of: targetID) {
                leftIDs.insert(id, at: idx)
            } else {
                leftIDs.append(id)
            }
        case .right:
            if let targetID, let idx = rightIDs.firstIndex(of: targetID) {
                rightIDs.insert(id, at: idx)
            } else {
                rightIDs.append(id)
            }
        }
        store.reorderBarSprites(leftIDs: leftIDs, rightIDs: rightIDs, backgroundIDs: backgroundIDs)
        selectedSpriteID = id
    }

    private func nudgeSprite(_ id: UUID, side: BarSide, delta: Int) {
        var leftIDs = leftSprites.map(\.id)
        var rightIDs = rightSprites.map(\.id)
        let backgroundIDs = hiddenSprites.filter(\.enabled).map(\.id)

        if side == .left, let idx = leftIDs.firstIndex(of: id), leftIDs.indices.contains(idx + delta) {
            leftIDs.swapAt(idx, idx + delta)
        } else if side == .right, let idx = rightIDs.firstIndex(of: id), rightIDs.indices.contains(idx + delta) {
            rightIDs.swapAt(idx, idx + delta)
        } else {
            return
        }
        store.reorderBarSprites(leftIDs: leftIDs, rightIDs: rightIDs, backgroundIDs: backgroundIDs)
    }

    private func hideSpriteToTray(_ id: UUID) {
        let leftIDs = leftSprites.map(\.id).filter { $0 != id }
        let rightIDs = rightSprites.map(\.id).filter { $0 != id }
        let backgroundIDs = hiddenSprites.filter { $0.enabled && $0.id != id }.map(\.id)
        store.reorderBarSprites(leftIDs: leftIDs, rightIDs: rightIDs, backgroundIDs: backgroundIDs)
    }

    private func toggleShowInBar(_ sprite: SpriteConfiguration) {
        if sprite.showInMenuBar {
            hideSpriteToTray(sprite.id)
        } else {
            moveSprite(sprite.id, toSide: placement.isLeft(sprite.id) ? .left : .right, before: nil)
        }
    }

    private func duplicateSprite(_ config: SpriteConfiguration) {
        var copy = config
        copy.id = UUID()
        copy.name = "\(config.name) copy"
        let files = SpriteFolders.directory(for: config.id)
        let own = SpriteFolders.directory(for: copy.id)
        if CommandVariableRunner.existingDirectory(files.path) != nil,
           (try? FileManager.default.copyItem(at: files, to: own)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: own.path)
            copy.design?.setCommandDirectory(own.path)
        } else {
            copy.design?.setCommandDirectory(nil)
        }
        let saved = store.save(copy)
        selectedSpriteID = saved.id
    }

    private func removeSprite(_ id: UUID) {
        if selectedSpriteID == id { selectedSpriteID = nil }
        store.remove(id)
    }
}

// MARK: - Supporting Types

private enum BarSide { case left, right }

private enum DropZoneTarget: Equatable {
    case leftZone, rightZone, leftCard, rightCard, hiddenTray
    case beforeSprite(UUID)
    case beforeRow(UUID)
}

private enum ComposerDragCodec {
    private static let prefix = "menusprite-drag:"
    static func encode(_ id: UUID) -> String { prefix + id.uuidString }
    static func decode(_ text: String) -> UUID? {
        guard text.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(text.dropFirst(prefix.count)))
    }
}

private struct ComposerZoneDropDelegate: DropDelegate {
    let target: DropZoneTarget
    @Binding var highlight: DropZoneTarget?
    let onDropID: (UUID) -> Void

    func dropEntered(info: DropInfo) {
        highlight = target
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        highlight = target
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) {
        if highlight == target { highlight = nil }
    }
    func performDrop(info: DropInfo) -> Bool {
        if highlight == target { highlight = nil }
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? String, let id = ComposerDragCodec.decode(text) else { return }
            Task { @MainActor in onDropID(id) }
        }
        return true
    }
}

private enum ComposerBackdrop: String, CaseIterable, Identifiable {
    case dark, light, wallpaper
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .wallpaper: "Wallpaper"
        }
    }
    var usesLightInk: Bool {
        switch self {
        case .dark, .wallpaper: true
        case .light: false
        }
    }

    @ViewBuilder
    var backgroundView: some View {
        switch self {
        case .dark:
            LinearGradient(colors: [Color(red: 0.11, green: 0.12, blue: 0.14), Color(red: 0.08, green: 0.09, blue: 0.11)],
                           startPoint: .top, endPoint: .bottom)
        case .light:
            LinearGradient(colors: [Color(red: 0.93, green: 0.94, blue: 0.96), Color(red: 0.87, green: 0.89, blue: 0.92)],
                           startPoint: .top, endPoint: .bottom)
        case .wallpaper:
            LinearGradient(
                colors: [
                    Color(red: 0.12, green: 0.24, blue: 0.42),
                    Color(red: 0.21, green: 0.34, blue: 0.48),
                    Color(red: 0.42, green: 0.26, blue: 0.40),
                    Color(red: 0.16, green: 0.20, blue: 0.34)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var barOverlay: Color {
        switch self {
        case .dark: Color.black.opacity(0.42)
        case .light: Color.white.opacity(0.62)
        case .wallpaper: Color.black.opacity(0.24)
        }
    }
}

private enum ProfileDialogMode: Identifiable {
    case create
    case rename(MenuBarProfile)

    var id: String {
        switch self {
        case .create: "create"
        case .rename(let p): "rename-\(p.id.uuidString)"
        }
    }
}

private struct ProfileNameSheet: View {
    let mode: ProfileDialogMode
    @ObservedObject var store: MonitoringStore
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var symbol: String
    @State private var summary: String

    private static let symbols = [
        "menubar.rectangle", "briefcase", "sparkles", "chevron.left.forwardslash.chevron.right",
        "brain", "leaf", "bolt.fill", "desktopcomputer", "display", "moon.stars", "gamecontroller", "tv"
    ]

    init(mode: ProfileDialogMode, store: MonitoringStore) {
        self.mode = mode
        self.store = store
        switch mode {
        case .create:
            _name = State(initialValue: "")
            _symbol = State(initialValue: "menubar.rectangle")
            _summary = State(initialValue: "")
        case .rename(let profile):
            _name = State(initialValue: profile.name)
            _symbol = State(initialValue: profile.symbol)
            _summary = State(initialValue: profile.summary)
        }
    }

    private var isCreate: Bool {
        if case .create = mode { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isCreate ? "New Blank Profile" : "Rename Profile")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.caption).foregroundStyle(.secondary)
                TextField("e.g. Work, Presentations, Battery Saver", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Icon").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32)), count: 6), spacing: 6) {
                    ForEach(Self.symbols, id: \.self) { icon in
                        Button { symbol = icon } label: {
                            Image(systemName: icon)
                                .font(.system(size: 13))
                                .frame(width: 28, height: 28)
                                .background(symbol == icon ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(symbol == icon ? Color.accentColor : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Note (optional)").font(.caption).foregroundStyle(.secondary)
                TextField("Short description", text: $summary)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isCreate ? "Create Profile" : "Save") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = trimmed.isEmpty ? "Profile" : trimmed
                    switch mode {
                    case .create:
                        store.createProfile(name: finalName, symbol: symbol, summary: summary, activate: true)
                    case .rename(let profile):
                        store.renameProfile(profile.id, name: finalName, symbol: symbol, summary: summary)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 340)
    }
}
