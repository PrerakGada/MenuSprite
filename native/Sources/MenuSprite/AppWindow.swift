import AppKit
import AppUpdates
import SwiftUI
import UniformTypeIdentifiers

/// Top-level sidebar destinations of MenuSprite's single full window.
enum AppPage: String, CaseIterable, Identifiable {
    case sprites, discover, power, island, ai, work, settings

    var id: String { rawValue }

    static var available: [AppPage] {
        allCases.filter { page in
            if page == .work { return !BuildFeatures.publicPreview && WorkSectionPreference.isVisible }
            return true
        }
    }

    var label: String {
        switch self {
        case .sprites: "Menu Bar"
        case .discover: "Discover"
        case .power: "Power & Hardware"
        case .island: "Dynamic Island"
        case .ai: "AI Accounts"
        case .work: "Work & Clients"
        case .settings: "Settings"
        }
    }

    /// The window title while the page is showing.
    var title: String { label }

    var symbol: String {
        switch self {
        case .sprites: "menubar.rectangle"
        case .discover: "sparkles.rectangle.stack"
        case .power: "bolt.fill"
        case .island: "capsule.fill"
        case .ai: "person.2.circle"
        case .work: "briefcase"
        case .settings: "gearshape"
        }
    }
}

/// Drives the SwiftUI sidebar shell while `AppWindowController` retains strict
/// one-active-page lifecycle ownership.
@MainActor
final class AppWindowModel: ObservableObject {
    @Published var selectedPage: AppPage = .sprites
    @Published var activePageView: NSView?
    @Published var islandEnabled = false
    @Published var showsSidebar = true

    var onUserSelectPage: ((AppPage) -> Void)?
    var onOpenUpdates: (() -> Void)?
}

/// MenuSprite's single full window: native macOS `NavigationSplitView` sidebar + unified toolbar.
/// Strictly one page view and its backing store are alive at a time; switching pages or closing
/// the window releases the previous page immediately so hidden surfaces cost zero CPU/RAM.
/// While open, MenuSprite adopts `.regular` activation policy (Dock icon, ⌘-Tab, Stage Manager);
/// closing returns to `.accessory` (menu-bar only).
@MainActor
final class AppWindowController: NSObject, NSWindowDelegate {
    struct Pages {
        /// Builds the page's view and opens whatever it reads.
        var make: (AppPage) -> NSView
        /// Closes what `make` opened; the view is already out of the window.
        var closed: (AppPage) -> Void
        /// Whether the page can be seen: false while the window is minimized or fully covered.
        var visibility: (AppPage, Bool) -> Void = { _, _ in }
    }

    private static let autosaveName = "MenuSpriteWindow"
    private let pages: Pages
    private let updates: AppUpdatesModel
    private let sharing: SpriteImportController?
    private let model = AppWindowModel()
    private(set) var window: NSWindow?
    /// The chosen page; survives window closing so reopening lands where it was left.
    private(set) var page: AppPage = .sprites
    /// The page whose view is mounted right now, nil while the window is closed.
    private(set) var showing: AppPage?

    /// Invoked when the sidebar version pill asks to open Settings → Updates.
    var onOpenUpdates: (() -> Void)?

    init(
        pages: Pages,
        updates: AppUpdatesModel = AppUpdatesModel(updater: DisabledAppUpdater.shared),
        sharing: SpriteImportController? = nil
    ) {
        self.pages = pages
        self.updates = updates
        self.sharing = sharing
        super.init()
        model.onUserSelectPage = { [weak self] next in self?.select(next) }
        model.onOpenUpdates = { [weak self] in
            if let handler = self?.onOpenUpdates { handler() }
            else { self?.show(.settings, forceRebuild: true) }
        }
    }

    var isVisible: Bool { window?.isVisible == true }

    func setIslandEnabled(_ enabled: Bool) {
        model.islandEnabled = enabled
    }

    /// The window while `page` is the one in it, for validation runs and ⌘W.
    func window(showing page: AppPage) -> NSWindow? { showing == page ? window : nil }

    /// Opens the window on `page`, or switches the open window to it, and brings MenuSprite forward.
    func show(_ page: AppPage, forceRebuild: Bool = false) {
        let window = self.window ?? makeWindow()
        select(page, forceRebuild: forceRebuild)
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() { window?.close() }

    private func select(_ page: AppPage, forceRebuild: Bool = false) {
        self.page = page
        if model.selectedPage != page { model.selectedPage = page }
        guard let window else { return }
        window.title = page.title
        guard showing != page || forceRebuild else { return }
        if let showing {
            model.activePageView = nil
            pages.closed(showing)
        }
        let nextView = pages.make(page)
        model.activePageView = nextView
        showing = page
        window.makeFirstResponder(nil)
        pages.visibility(page, window.occlusionState.contains(.visible) && !window.isMiniaturized)
    }

    private func makeWindow() -> NSWindow {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 840)
        let width = min(1260, max(920, visible.width - 40))
        let height = min(840, max(600, visible.height - 40))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.toolbarStyle = .unified
        window.titleVisibility = .visible
        window.minSize = NSSize(width: 820, height: 560)

        let rootView = AppWindowRootView(model: model, updates: updates, sharing: sharing)
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        window.contentView = host

        if !window.setFrameUsingName(Self.autosaveName) { window.center() }
        window.setFrameAutosaveName(Self.autosaveName)
        self.window = window
        return window
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        model.activePageView = nil
        window.contentView = nil
        if let showing { pages.closed(showing) }
        showing = nil
        window.delegate = nil
        self.window = nil
        // The feedback window keeps MenuSprite an ordinary app while it is still open.
        if !FeedbackWindowController.shared.isOpen { NSApp.setActivationPolicy(.accessory) }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { reportVisibility() }
    func windowDidMiniaturize(_ notification: Notification) { reportVisibility() }
    func windowDidDeminiaturize(_ notification: Notification) { reportVisibility() }

    private func reportVisibility() {
        guard let window, let showing else { return }
        pages.visibility(showing, window.occlusionState.contains(.visible) && !window.isMiniaturized)
    }
}

// MARK: - Sidebar Shell

/// Root SwiftUI shell for MenuSprite's full window, reusable by off-screen render harnesses.
struct AppWindowRootView: View {
    @ObservedObject var model: AppWindowModel
    let updates: AppUpdatesModel
    var sharing: SpriteImportController?

    @AppStorage(WorkSectionPreference.key) private var showWorkSection = true
    @State private var dropTargeted = false

    private var acceptedDropTypes: [UTType] {
        var types: [UTType] = [.fileURL, .json]
        if let custom = UTType(filenameExtension: "menusprite") { types.insert(custom, at: 0) }
        return types
    }

    var body: some View {
        let shell = HStack(spacing: 0) {
            if model.showsSidebar {
                sidebar
                    .frame(width: 214)
                Divider()
            }
            VStack(spacing: 0) {
                AppWindowUpdateBanner(updates: updates)
                HostedPageContainer(nsView: model.activePageView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        model.showsSidebar.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(model.showsSidebar ? "Hide Sidebar" : "Show Sidebar")
                .accessibilityLabel(model.showsSidebar ? "Hide Sidebar" : "Show Sidebar")
                .accessibilityIdentifier("toggle-sidebar")
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: acceptedDropTypes, isTargeted: $dropTargeted) { providers in
            sharing?.handleDrop(providers: providers) ?? false
        }

        if let sharing {
            shell.modifier(SpriteSharingSheetsModifier(controller: sharing))
        } else {
            shell
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                if let image = NSImage(named: "BrandIcon") {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityHidden(true)
                }
                Text("MenuSprite")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(nsColor: .labelColor))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    sidebarGroup("Menu Bar") {
                        sidebarRow(.sprites)
                        sidebarRow(.discover)
                    }

                    sidebarGroup("Tools") {
                        sidebarRow(.power)
                        sidebarRow(.island, statusDot: model.islandEnabled ? Color(nsColor: .systemGreen) : nil)
                        sidebarRow(.ai)
                        if !BuildFeatures.publicPreview && showWorkSection {
                            sidebarRow(.work)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollContentBackground(.hidden)

            Spacer(minLength: 6)
            Divider().padding(.horizontal, 10)

            VStack(spacing: 6) {
                sidebarRow(.settings, statusDot: updates.state.needsAttention ? Color(nsColor: .controlAccentColor) : nil)
                AppSidebarVersionPill(updates: updates) {
                    model.onOpenUpdates?()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: showWorkSection) { _, visible in
            if !visible && model.selectedPage == .work {
                model.onUserSelectPage?(.sprites)
            }
        }
    }

    private func sidebarGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
            content()
        }
    }

    private func sidebarRow(_ page: AppPage, statusDot: Color? = nil) -> some View {
        let selected = model.selectedPage == page
        return Button {
            model.onUserSelectPage?(page)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 18, alignment: .center)
                    .foregroundStyle(selected ? Color(nsColor: .controlAccentColor) : Color(nsColor: .secondaryLabelColor))
                Text(page.label)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let statusDot {
                    Circle()
                        .fill(statusDot)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color(nsColor: .controlAccentColor).opacity(0.18) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("sidebar-\(page.rawValue)")
    }
}

/// Bridges the single active AppKit page `NSView` into the SwiftUI detail pane cleanly.
private struct HostedPageContainer: NSViewRepresentable {
    let nsView: NSView?

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if container.subviews.first === nsView { return }
        for child in container.subviews { child.removeFromSuperview() }
        guard let nsView else { return }
        nsView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(nsView)
        NSLayoutConstraint.activate([
            nsView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            nsView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            nsView.topAnchor.constraint(equalTo: container.topAnchor),
            nsView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}
