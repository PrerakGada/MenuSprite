import AppKit
import SpriteSharing
import SwiftUI
import SystemMonitoring
import UniformTypeIdentifiers

/// The **Menu Bar** page: leads with the visual `MenuBarComposerView` (Profiles + live interactive
/// 3-zone menu bar canvas + organized Left/Right/Hidden tray), opens `SpriteCreatorSheet` for
/// 30-second scratch creation, and transitions smoothly into `SpriteStudio` when editing a sprite.
struct MonitoringView: View {
    @ObservedObject var store: MonitoringStore
    var sharing: SpriteImportController? = nil
    var onOpenDiscover: (() -> Void)? = nil
    var onOpenStripSettings: (() -> Void)? = nil
    var initialSelectedSpriteID: UUID? = nil

    /// The sprite open in the studio, which fills the page with a `← Menu Bar` back navigation.
    @State private var studio: StudioModel?
    @State private var selectedSpriteID: UUID?
    @State private var showingCreator = false

    private var fileDropTypes: [UTType] {
        [UTType(SpriteBundleFormat.utTypeIdentifier), .fileURL, .json].compactMap { $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let studio {
                SpriteStudio(
                    model: studio,
                    store: store,
                    close: closeStudio,
                    onExport: sharing.map { controller in { sprite in controller.presentExport(sprite: sprite) } },
                    onBack: closeStudio
                )
                .id(studio.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MenuBarComposerView(
                    store: store,
                    sharing: sharing,
                    selectedSpriteID: $selectedSpriteID,
                    onEdit: { open($0) },
                    onNewSprite: { showingCreator = true },
                    onOpenDiscover: onOpenDiscover,
                    onOpenStripSettings: onOpenStripSettings
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let notice = store.notice {
                Divider()
                HStack(spacing: 10) {
                    Text(notice)
                        .font(.callout)
                        .textSelection(.enabled)
                    Spacer()
                    if store.canUndoRemove {
                        Button("Undo") { store.undoRemove() }
                            .controlSize(.small)
                    }
                    Button { store.notice = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .help("Dismiss")
                        .accessibilityLabel("Dismiss notice")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
        .frame(minWidth: 780, minHeight: 580)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showingCreator) {
            SpriteCreatorSheet(
                store: store,
                onCreated: { sprite, openInStudio in
                    let saved = store.save(sprite)
                    selectedSpriteID = saved.id
                    showingCreator = false
                    if openInStudio { open(saved) }
                },
                onImportFile: {
                    showingCreator = false
                    sharing?.promptImportFromFile()
                }
            )
        }
        .onDrop(of: fileDropTypes, isTargeted: nil) { providers in
            sharing?.handleDrop(providers: providers) ?? false
        }
        .onAppear {
            if let initialSelectedSpriteID {
                selectedSpriteID = initialSelectedSpriteID
            }
        }
        .onChange(of: initialSelectedSpriteID) { _, next in
            if let next { selectedSpriteID = next }
        }
        // Every "edit this sprite" entry point (menu bar, hub, presets) opens it in the studio.
        .onChange(of: store.isShowingEditor, initial: true) { _, showing in
            guard showing else { return }
            if let config = store.editingSprite { open(config) }
            store.isShowingEditor = false
        }
        // An agent changed or removed the sprite open here: take its copy rather than saving ours over it.
        .onChange(of: store.lastAgentChange) { _, change in
            guard let change, let studio, studio.id == change.id else { return }
            if let saved = store.sprites.first(where: { $0.id == change.id }) { studio.adopt(saved) }
            else { studio.discard(); self.studio = nil }
        }
        // Keep the open studio aligned with menu-bar toggles or external removal.
        .onChange(of: store.sprites) { _, sprites in
            guard let studio else { return }
            if let saved = sprites.first(where: { $0.id == studio.id }) {
                studio.syncExternalFlags(from: saved)
            } else if studio.wasSaved {
                studio.discard()
                self.studio = nil
            }
        }
        .onDisappear { studio?.close() }
    }

    private func open(_ config: SpriteConfiguration) {
        selectedSpriteID = config.id
        if studio?.id == config.id { return }
        studio?.close()
        studio = StudioModel(config: store.sprites.first { $0.id == config.id } ?? config, store: store)
        studio?.selection = nil
    }

    private func closeStudio() {
        studio?.close()
        studio = nil
    }
}

/// The sprite at its real menu-bar size rendered via Retina vectors on a crisp strip of menu bar,
/// shared across the Composer, Discover/Gallery, and Studio render harnesses.
struct MenuBarChip: View {
    let config: SpriteConfiguration
    @ObservedObject var store: MonitoringStore
    var darkOverride: Bool? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = darkOverride ?? (scheme == .dark)
        let rendered = renderRetina(dark: dark)
        HStack(spacing: 4) {
            if let rendered {
                Image(nsImage: rendered.image)
                    .frame(width: rendered.size.width, height: rendered.size.height)
            } else {
                SymbolImage(name: config.symbol).font(.system(size: 12))
                Text(config.enabled ? store.menuText(config) : "Paused")
                    .font(.system(size: 12))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(dark ? Color.white : Color.black)
        .opacity(config.enabled ? 1 : 0.5)
        .padding(.horizontal, 7)
        .frame(height: NSStatusBar.system.thickness + 6)
        .background(dark ? Color(white: 0.12) : Color(white: 0.93), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(dark ? 0.12 : 0.1), lineWidth: 0.75))
    }

    private func renderRetina(dark: Bool) -> (image: NSImage, size: CGSize)? {
        guard config.enabled else { return nil }
        if let design = config.design {
            var glyph: BatteryGlyph?
            if design.root.flattened.contains(where: { $0.kind == .battery }) {
                glyph = store.batteryGlyph(ceiling: nil)
                glyph?.percentInside = config.enabled
            }
            let output = DesignRenderer.renderRetina(
                design,
                values: store.designValues(design),
                height: NSStatusBar.system.thickness,
                zoom: 1,
                dark: dark,
                battery: glyph
            )
            return (output.image, output.size)
        }
        guard let output = store.renderDesign(config) else { return nil }
        let crisp = DesignRenderer.retinaImage(from: output.image, zoom: 1, dark: dark)
        return (crisp, output.size)
    }
}

func spriteColor(_ hex: String) -> Color {
    Color(nsColor: SpriteColors.color(hex) ?? .labelColor)
}
