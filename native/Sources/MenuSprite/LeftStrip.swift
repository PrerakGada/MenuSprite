import AppKit
import ApplicationServices
import SystemMonitoring

/// Which sprites sit on the left strip rather than the right side of the menu bar. Kept apart from the
/// sprite's configuration: it is where a sprite sits on this Mac, and nothing moves until Prerak moves it.
@MainActor
final class SpritePlacement: ObservableObject {
    static let shared = SpritePlacement()
    private static let key = "MenuSprite.LeftStripSprites"
    private static let revealKey = "MenuSprite.LeftStripReveal"
    private let defaults: UserDefaults
    private var left: Set<UUID>
    var changed: (() -> Void)?

    /// What pointing at the strip does. Prerak's default (29 Sep): the sprites answer clicks and drags at
    /// once, and resting on the strip for `hoverDelay` fades it to show the app's menus. He tried ⌘ for the
    /// sprites and rejected it: two hands to read a board. The first design, ⌘ for the menus, stays a choice.
    enum Reveal: String, CaseIterable, Identifiable {
        case hover, command
        var id: String { rawValue }
        var title: String {
            switch self {
            case .hover: "Sprites first · rest on the strip for the app's menus"
            case .command: "Sprites stay · hold ⌘ for the app's menus"
            }
        }
    }
    var reveal: Reveal {
        didSet {
            guard reveal != oldValue else { return }
            defaults.set(reveal.rawValue, forKey: Self.revealKey)
            changed?()
        }
        willSet { objectWillChange.send() }
    }

    /// What lies under the strip's sprites. Friends found the black pill loud on light wallpapers (27 Nov
    /// 2026), so the default paints the wallpaper itself and the strip melts into the bar.
    enum Background: String, CaseIterable, Identifiable {
        case wallpaper, glass, black
        var id: String { rawValue }
        var title: String {
            switch self {
            case .wallpaper: "Wallpaper · blends into the menu bar"
            case .glass: "Glass · a dark frosted pill"
            case .black: "Black pill"
            }
        }
    }
    private static let backgroundKey = "MenuSprite.LeftStripBackground"
    private var suppressNotifications = false
    var background: Background {
        willSet { if !suppressNotifications { objectWillChange.send() } }
        didSet {
            guard background != oldValue else { return }
            defaults.set(background.rawValue, forKey: Self.backgroundKey)
            if !suppressNotifications { changed?() }
        }
    }

    static let hoverDelays: [Double] = [0.5, 1, 1.5, 2, 3]
    private static let delayKey = "MenuSprite.LeftStripHoverDelay"
    /// Seconds of resting on the strip before it fades to show the app's menus.
    var hoverDelay: Double {
        willSet { if !suppressNotifications { objectWillChange.send() } }
        didSet { defaults.set(hoverDelay, forKey: Self.delayKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hoverDelay = (defaults.object(forKey: Self.delayKey) as? Double).map { min(max($0, 0.2), 10) } ?? 1
        left = Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:)))
        reveal = defaults.string(forKey: Self.revealKey).flatMap(Reveal.init(rawValue:)) ?? .hover
        background = defaults.string(forKey: Self.backgroundKey).flatMap(Background.init(rawValue:)) ?? .wallpaper
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }
    private static let enabledKey = "MenuSprite.LeftStripEnabled"
    /// The strip as a whole. Off puts its sprites back on the right side without forgetting which they were,
    /// so turning it on again restores the same strip.
    var enabled: Bool {
        willSet { if !suppressNotifications { objectWillChange.send() } }
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: Self.enabledKey)
            if !suppressNotifications { changed?() }
        }
    }

    /// Snapshot of current Left Strip placement for profile sync and migration.
    var snapshot: LeftStripSnapshot {
        LeftStripSnapshot(leftIDs: left, enabled: enabled, background: background.rawValue)
    }

    /// The current set of sprite IDs placed on the Left Strip.
    var leftIDs: Set<UUID> { left }

    /// Where the sprite is placed, whether or not the strip is on.
    func isLeft(_ id: UUID) -> Bool { left.contains(id) }
    /// Where the sprite actually sits now.
    func showsLeft(_ id: UUID) -> Bool { enabled && left.contains(id) }
    var leftCount: Int { left.count }
    func setLeft(_ id: UUID, _ value: Bool) {
        // Placing a sprite on the strip is a request to see it there.
        if value, !enabled { enabled = true }
        guard isLeft(id) != value else { return }
        objectWillChange.send()
        if value { left.insert(id) } else { left.remove(id) }
        defaults.set(left.map(\.uuidString).sorted(), forKey: Self.key)
        changed?()
    }

    /// Atomically applies a profile's Left Strip placement and preferences in a single pass so
    /// `SpriteMenuBar` rebuilds at most once. Pass `notify: false` when the caller (`MonitoringStore`)
    /// is about to trigger `store.changed?()` immediately after.
    func applyProfile(leftIDs: Set<UUID>, enabled: Bool? = nil, background: Background? = nil, notify: Bool = true) {
        let nextEnabled = enabled ?? (leftIDs.isEmpty ? self.enabled : true)
        let nextBackground = background ?? self.background
        let didChange = left != leftIDs || self.enabled != nextEnabled || self.background != nextBackground
        guard didChange else { return }

        objectWillChange.send()
        suppressNotifications = true
        left = leftIDs
        defaults.set(left.map(\.uuidString).sorted(), forKey: Self.key)
        self.enabled = nextEnabled
        self.background = nextBackground
        suppressNotifications = false
        if notify { changed?() }
    }
}


/// A sprite's button on a strip. A secondary click reaches the sprite's action the way a status
/// item's `sendAction(on: .rightMouseUp)` does, and the first click counts although MenuSprite is
/// never the active app. On a display that is not holding the sprites' own buttons it is a copy
/// (`source` set): pressing it first brings the sprites to this display, so the board, the menu or the
/// drag happens where it was asked for.
private final class StripButton: NSButton {
    weak var strip: LeftStrip?
    /// The sprite's own button this one copies, on another display's strip; nil on the sprite's own.
    weak var source: StripButton?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// A press that moves more than a few points drags the sprite along the strip; otherwise it is a
    /// click, sent on mouse-up like a status item's.
    override func mouseDown(with event: NSEvent) {
        guard let window, let strip else { super.mouseDown(with: event); return }
        if let source {
            strip.bringSprites(to: window)
            if source.window === window { source.mouseDown(with: event) }
            return
        }
        strip.spritesInUse(self)
        let start = event.locationInWindow.x
        var dragging = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let dx = next.locationInWindow.x - start
            if next.type == .leftMouseUp {
                if dragging { strip.endDrag() } else { sendAction(action, to: target) }
                return
            }
            if !dragging, abs(dx) > 3 { dragging = true; strip.beginDrag(self) }
            if dragging { strip.drag(by: dx) }
        }
    }
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {
        if let source, let window {
            strip?.bringSprites(to: window)
            if source.window === window { source.rightMouseUp(with: event) }
            return
        }
        strip?.spritesInUse(self); sendAction(action, to: target)
    }

    /// Draws what the sprite's own button draws. Runs on every strip layout, so it only assigns what changed.
    func mirror(_ source: NSButton) {
        if image !== source.image { image = source.image }
        if imagePosition != source.imagePosition { imagePosition = source.imagePosition }
        if imageScaling != source.imageScaling { imageScaling = source.imageScaling }
        if !attributedTitle.isEqual(to: source.attributedTitle) { attributedTitle = source.attributedTitle }
        if toolTip != source.toolTip { toolTip = source.toolTip }
        let label = source.accessibilityLabel()
        if accessibilityLabel() != label { setAccessibilityLabel(label) }
    }
}

/// The strip's content view: reports the pointer arriving, so ⌘ is only watched while it is there.
private final class StripRootView: NSView {
    var entered: (() -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { entered?() }
}

private final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Sprites drawn over the app menus on the left of the menu bar, so the right side keeps its room for
/// macOS and other apps. Every display with a menu bar has its own strip (28 Nov 2026, Prerak: the strip
/// was missing from the inactive monitor), because macOS draws a bar, status items included, on each
/// display while *Displays have separate Spaces* is on. Each strip starts after the bold name of the app
/// whose menus that display's bar shows, covers those menus and stops before the notch or the first status
/// item. By default the sprites take clicks and drags at once, and resting on the strip for a moment fades
/// it so the real menus can be used; the other choice keeps the sprites and fades them while ⌘ is held.
/// Either way a menu opened through the faded strip keeps it faded until the menu closes.
///
/// The sprites' own buttons sit on one display's strip (the host); the others draw copies, and pressing a
/// copy moves the buttons to that display first, so boards open under the sprite that was clicked.
/// Spec: `docs/left-strip.md`.
@MainActor
final class LeftStrip {
    private var strips: [ScreenStrip] = []
    /// The strip holding the sprites' own buttons.
    private var host: ScreenStrip?
    private var buttons: [NSButton] = []
    private var ids: [UUID] = []
    /// Called with the strip's sprites in their new order after one is dragged.
    var reorder: (([UUID]) -> Void)?
    fileprivate private(set) var dragged: NSButton?
    private var dragStartX: CGFloat = 0
    fileprivate private(set) var menuOpen = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var readGeneration = 0
    fileprivate static let padding: CGFloat = 8
    fileprivate static let spacing: CGFloat = 10

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshZone() }
            }))
        }
        observers.append((NotificationCenter.default, NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshZone() }
        }))
        // Any app's menu tracking is announced here; it only matters while a strip is faded, to keep
        // it faded while a menu opened through it is still open.
        let distributed = DistributedNotificationCenter.default()
        for (name, open) in [("com.apple.HIToolbox.beginMenuTrackingNotification", true), ("com.apple.HIToolbox.endMenuTrackingNotification", false)] {
            observers.append((distributed, distributed.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.menuOpen = open }
            }))
        }
        refreshZone()
    }

    func tearDown() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        for strip in strips { strip.tearDown() }
        strips = []; host = nil
        for button in buttons { button.removeFromSuperview() }
        buttons = []
    }

    func makeButton() -> NSButton {
        let button = StripButton()
        button.strip = self
        Self.style(button)
        return button
    }

    fileprivate static func style(_ button: NSButton) {
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.imagePosition = .imageOnly
    }

    /// The strip's sprites, left to right.
    func arrange(_ entries: [(id: UUID, button: NSButton)]) {
        let buttons = entries.map(\.button)
        for button in self.buttons where !buttons.contains(button) { button.removeFromSuperview() }
        self.buttons = buttons; ids = entries.map(\.id)
        syncScreens()
        for strip in strips { strip.show(strip === host ? buttons : strip.copies(of: buttons)) }
        relayout()
    }

    /// Places every display's strip for its screen, app and sprite widths. Cheap enough to run on every
    /// sprite redraw: the menus and status items are read only when the app, space or screen changes.
    func relayout() {
        syncScreens()
        for strip in strips { strip.layout() }
    }

    // MARK: Displays

    /// One strip per connected display. A display that goes away takes its strip with it; if it held the
    /// sprites' own buttons, they move to another display first.
    private func syncScreens() {
        let displays = NSScreen.screens.compactMap(\.displayID)
        var added: [ScreenStrip] = []
        for display in displays where !strips.contains(where: { $0.display == display }) {
            let strip = ScreenStrip(display: display, owner: self)
            strips.append(strip); added.append(strip)
        }
        if host == nil, let first = strips.first { host = first; first.show(buttons) }
        for strip in added {
            if strip !== host { strip.show(strip.copies(of: buttons)) }
            readBar(of: strip, own: ownWindows)
        }
        let gone = strips.filter { !displays.contains($0.display) }
        guard !gone.isEmpty else { return }
        if let host, gone.contains(where: { $0 === host }), let next = strips.first(where: { displays.contains($0.display) }) {
            adopt(next)
        }
        for strip in gone where strip !== host { strip.tearDown() }
        strips.removeAll { strip in strip !== host && gone.contains { $0 === strip } }
    }

    /// Moves the sprites' own buttons onto this strip; the strip they leave draws copies instead.
    private func adopt(_ target: ScreenStrip) {
        guard let old = host, old !== target else { return }
        host = target
        old.mirrors = target.mirrors; target.mirrors = [:]
        target.show(buttons)
        old.show(old.copies(of: buttons))
        target.layout(); old.layout()
    }

    /// A copy on another display was pressed: the sprites come to that display before the press goes on.
    fileprivate func bringSprites(to window: NSWindow) {
        guard dragged == nil, let target = strips.first(where: { $0.panel === window }) else { return }
        adopt(target)
    }

    private var ownWindows: Set<CGWindowID> {
        Set(strips.filter { $0.panel.isVisible }.map { CGWindowID($0.panel.windowNumber) })
    }

    // MARK: Dragging to reorder

    fileprivate func spritesInUse(_ button: NSButton) {
        strips.first { $0.panel === button.window }?.spritesInUse()
    }

    fileprivate func beginDrag(_ button: NSButton) {
        guard let host else { return }
        dragged = button; dragStartX = button.frame.minX
        host.pill.addSubview(button, positioned: .above, relativeTo: nil)
    }

    fileprivate func drag(by dx: CGFloat) {
        guard let host, let dragged, let from = buttons.firstIndex(of: dragged) else { return }
        let x = min(max(dragStartX + dx, 0), host.pill.frame.width - dragged.frame.width)
        dragged.frame.origin.x = x
        // The slot is where the dragged sprite's centre falls among the others' centres.
        let centre = x + dragged.frame.width / 2
        var others = buttons; others.remove(at: from)
        let to = others.firstIndex { $0.frame.midX > centre } ?? others.count
        guard to != from else { return }
        buttons.remove(at: from); buttons.insert(dragged, at: to)
        ids.insert(ids.remove(at: from), at: to)
        host.shown = buttons
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            host.placeButtons(animated: true)
        }
    }

    fileprivate func endDrag() {
        guard dragged != nil else { return }
        dragged = nil
        host?.placeButtons(animated: false)
        reorder?(ids)
    }

    // MARK: Where each strip may sit

    /// Re-reads every display's bar, status items and the menus its bar shows. Menus are read again
    /// shortly after, because an app that has only just launched is still building its menu bar.
    private func refreshZone() {
        syncScreens()
        let own = ownWindows
        for strip in strips { readBar(of: strip, own: own) }
        readGeneration += 1
        let generation = readGeneration
        relayout()
        for strip in strips { strip.rejoinActiveSpace() }
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        for delay in [0.0, 0.5, 1.5] {
            Task { @MainActor [weak self] in
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard let self, generation == self.readGeneration else { return }
                await self.readMenus(front: front, generation: generation)
            }
        }
    }

    private func readBar(of strip: ScreenStrip, own: Set<CGWindowID>) {
        strip.joinSpaces()
        strip.readBarWindow()
        strip.statusLimit = MenuBarGeometry.leftmostStatusItem(on: strip.screen, excluding: own)
    }

    /// Which app's menus each display's bar shows, and where they end. The active display shows the
    /// frontmost app's; another display keeps showing, dimmed, the menus of the app in front on it (seen
    /// 28 Nov 2026 on macOS 27.2: Arc frontmost on the built-in display, Safari's menus on the LG).
    private func readMenus(front: pid_t, generation: Int) async {
        let frontFrames = await Task.detached(priority: .utility) { AppMenuBarReader.frames(pid: front) }.value
        guard generation == readGeneration else { return }
        // A space change is announced before the new space's menu bar is on screen; look again now.
        for strip in strips { strip.readBarWindow() }
        let owners = MenuBarGeometry.owners(front: front)
        let active = MenuBarGeometry.screen(holding: frontFrames)?.displayID
            ?? owners.first { $0.value == front }?.key
            ?? NSScreen.main?.displayID
        var frames: [pid_t: [CGRect]?] = [front: frontFrames]
        for strip in strips {
            let pid = strip.display == active ? front : (owners[strip.display] ?? MenuBarGeometry.finder ?? front)
            if frames[pid] == nil {
                frames[pid] = await Task.detached(priority: .utility) { AppMenuBarReader.frames(pid: pid) }.value
                guard generation == readGeneration else { return }
            }
            strip.barApp = NSRunningApplication(processIdentifier: pid)?.localizedName
            // Unreadable menus fall back to the estimate rather than keeping the previous app's.
            strip.menus = MenuBarGeometry.menus(frames[pid] ?? nil, preferring: strip.screen)
        }
        relayout()
        for strip in strips { strip.rejoinActiveSpace() }
    }

    /// A display whose status items could not be read borrows the widest status area another display has.
    fileprivate func statusFallback(for screen: NSScreen) -> CGFloat? {
        let widths = strips.compactMap { strip -> CGFloat? in
            guard let limit = strip.statusLimit, let frame = strip.screen?.frame else { return nil }
            return frame.maxX - limit
        }
        return widths.max().map { screen.frame.maxX - $0 }
    }
}

/// One display's strip: its panel, background, sprites (own or copies) and pointer handling.
@MainActor
private final class ScreenStrip {
    let display: CGDirectDisplayID
    unowned let owner: LeftStrip
    let panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let root = StripRootView()
    let pill = NSView()
    /// The frosted pill for the Glass background, and for Wallpaper when no wallpaper could be read.
    private let glass = NSVisualEffectView()
    private let fade = CAGradientLayer()
    private let wallpaper = WallpaperBand()
    /// What the wallpaper slice was cut for, so a relayout with nothing changed does no image work.
    private var sliceKey: String?
    private var cutSlice: CGImage?
    private var shownSlice: CGImage?
    /// What this strip draws, left to right: the sprites' own buttons on the host, copies elsewhere.
    var shown: [NSButton] = []
    /// Copies of the sprites' buttons, by the button they copy.
    var mirrors: [ObjectIdentifier: StripButton] = [:]
    /// The menus this display's bar shows, in points from the screen's left edge: the app-name menu's
    /// right edge and the last menu's. Nil until read or when Accessibility could not read them.
    var menus: (start: CGFloat, end: CGFloat?)?
    /// The app whose menus this display's bar shows, for the estimate without Accessibility.
    var barApp: String?
    var statusLimit: CGFloat?
    /// The menu bar's height read from its own window, for a space where the screen's visible frame
    /// does not reserve it although macOS keeps the bar there. Nil when not needed or not found.
    private var barWindowHeight: CGFloat?
    private var hoverSince: Double?
    /// A sprite was clicked or dragged: no fading until the pointer leaves, so a board being read keeps its strip.
    private var inUse = false
    private var revealed = false
    private var pointerTimer: Timer?

    init(display: CGDirectDisplayID, owner: LeftStrip) {
        self.display = display; self.owner = owner
        panel.level = .statusBar
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.animationBehavior = .none
        joinSpaces()
        panel.appearance = NSAppearance(named: .darkAqua)
        pill.wantsLayer = true
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.isHidden = true
        pill.addSubview(glass)
        fade.startPoint = CGPoint(x: 0, y: 0.5); fade.endPoint = CGPoint(x: 1, y: 0.5)
        root.addSubview(pill)
        wallpaper.changed = { [weak self] in self?.layout() }
        root.entered = { [weak self] in self?.watchPointer() }
        panel.contentView = root
    }

    func tearDown() {
        pointerTimer?.invalidate(); pointerTimer = nil
        wallpaper.tearDown()
        for button in shown where button.superview === pill { button.removeFromSuperview() }
        shown = []; mirrors = [:]
        panel.orderOut(nil)
    }

    var screen: NSScreen? { NSScreen.screens.first { $0.displayID == display } }

    /// Puts these buttons on the strip, in order, taking off any it no longer draws.
    func show(_ buttons: [NSButton]) {
        for button in shown where !buttons.contains(button) && button.superview === pill { button.removeFromSuperview() }
        for button in buttons where button.superview !== pill { pill.addSubview(button) }
        shown = buttons
    }

    /// Copies of the sprites' own buttons for this strip, reusing the ones it has.
    func copies(of buttons: [NSButton]) -> [NSButton] {
        var kept: [ObjectIdentifier: StripButton] = [:]
        let copies = buttons.map { button -> NSButton in
            let key = ObjectIdentifier(button)
            let copy = mirrors[key] ?? {
                let made = StripButton()
                made.strip = owner
                LeftStrip.style(made)
                return made
            }()
            copy.source = button as? StripButton
            copy.mirror(button)
            kept[key] = copy
            return copy
        }
        for (key, copy) in mirrors where kept[key] == nil { copy.removeFromSuperview() }
        mirrors = kept
        return copies
    }

    func layout() {
        guard let screen, let bar = MenuBarGeometry.menuBar(on: screen, windowHeight: barWindowHeight), !shown.isEmpty else { hide(); return }
        let notch = MenuBarGeometry.notchLeftEdge(on: screen)
        var limit = notch ?? screen.frame.maxX
        let status = (statusLimit ?? owner.statusFallback(for: screen)).flatMap { $0 > bar.minX ? $0 : nil }
        if let status { limit = min(limit, status) }
        let start = screen.frame.minX + (menus?.start ?? MenuBarGeometry.estimatedAppNameEnd(name: barApp))
        // Menus not read: run to the notch or first status item so none show, but with neither known (status
        // items are not windows on macOS 27; a display without a notch) take only the sprites' room, or the
        // strip would cover the status items.
        let end = menus?.end.map { screen.frame.minX + $0 } ?? (notch == nil && status == nil ? start : nil)
        for button in shown where button !== owner.dragged {
            if let copy = button as? StripButton, let source = copy.source { copy.mirror(source) }
            button.sizeToFit()
        }
        let content = LeftStrip.padding * 2 + shown.reduce(0) { $0 + $1.frame.width } + LeftStrip.spacing * CGFloat(shown.count - 1)
        guard let span = LeftStripLayout.span(start: start, menusEnd: end.map(Double.init), limit: limit, content: content) else { hide(); return }
        let frame = NSRect(x: span.x, y: bar.minY, width: span.width, height: bar.height).integral
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        applyBackground(frame: frame, screen: screen, barHeight: bar.height)
        placeButtons(animated: false)
        if !panel.isVisible { panel.alphaValue = revealed ? 0 : 1; panel.orderFrontRegardless() }
    }

    private func hide() { if panel.isVisible { panel.orderOut(nil) } }

    /// Each sprite in its slot, in `shown` order; a sprite being dragged stays under the pointer.
    func placeButtons(animated: Bool) {
        var x = LeftStrip.padding
        for button in shown {
            let size = button.frame.size
            let frame = NSRect(x: x, y: ((pill.frame.height - size.height) / 2).rounded(), width: size.width, height: size.height)
            x += size.width + LeftStrip.spacing
            if button === owner.dragged { continue }
            if animated { button.animator().frame = frame } else { button.frame = frame }
        }
    }

    // MARK: What lies under the sprites

    private enum Look { case wallpaper(CGImage), glass, black }

    /// Paints the chosen background. Wallpaper: the wallpaper's own pixels under the strip, full bar height
    /// and square, so it reads as part of the bar; sprites take the menu bar's own appearance, like the right
    /// side. A full-screen space keeps the black pill, because macOS draws the bar black there. Wallpaper
    /// with nothing readable falls back to glass. Spec: `docs/left-strip.md` § Look.
    private func applyBackground(frame: NSRect, screen: NSScreen, barHeight: CGFloat) {
        let fullScreen = barWindowHeight != nil
        var look: Look
        switch SpritePlacement.shared.background {
        case .black: look = .black
        case .glass: look = fullScreen ? .black : .glass
        case .wallpaper:
            look = .glass
            if fullScreen { look = .black; break }
            wallpaper.request(screen: screen, barHeight: barHeight)
            if let band = wallpaper.band, band.display == screen.displayID, let slice = slice(of: band, frame: frame, screen: screen) {
                look = .wallpaper(slice)
            }
        }
        let inset: CGFloat = barHeight > 30 ? 4 : 2
        let capsule = NSRect(x: 0, y: inset, width: frame.width, height: frame.height - inset * 2)
        switch look {
        case .wallpaper(let slice):
            pill.frame = NSRect(origin: .zero, size: frame.size)
            pill.layer?.cornerRadius = 0
            pill.layer?.backgroundColor = nil
            if shownSlice !== slice {
                // A new capture follows the bar's shading as it eases between apps; fade rather than jump.
                if shownSlice != nil {
                    let fadeIn = CATransition(); fadeIn.type = .fade; fadeIn.duration = 0.35
                    pill.layer?.add(fadeIn, forKey: "slice")
                }
                pill.layer?.contents = slice; shownSlice = slice
            }
            pill.layer?.contentsGravity = .resize
            pill.layer?.masksToBounds = false
            glass.isHidden = true
            // A few points of fade at each end hide any seam where the picture meets the bar; the app's
            // menu titles sit well inside their frames, so no text shows through it.
            let edge = NSNumber(value: Double(min(0.2, 3 / max(frame.width, 1))))
            fade.frame = pill.bounds
            fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            fade.locations = [0, edge, NSNumber(value: 1 - edge.doubleValue), 1]
            if pill.layer?.mask !== fade { pill.layer?.mask = fade }
            let bar = NSApp.windows.first { $0.className == "NSStatusBarWindow" }?.effectiveAppearance
            let appearance = NSAppearance(named: bar?.bestMatch(from: [.aqua, .darkAqua]) ?? .darkAqua)
            if panel.appearance?.name != appearance?.name { panel.appearance = appearance }
        case .glass, .black:
            sliceKey = nil
            pill.frame = capsule
            pill.layer?.cornerRadius = capsule.height / 2
            pill.layer?.contents = nil; shownSlice = nil
            pill.layer?.mask = nil
            pill.layer?.masksToBounds = true
            if panel.appearance?.name != .darkAqua { panel.appearance = NSAppearance(named: .darkAqua) }
            if case .glass = look {
                pill.layer?.backgroundColor = nil
                glass.isHidden = false
                glass.frame = pill.bounds
                glass.maskImage = Self.capsuleMask(height: capsule.height)
            } else {
                pill.layer?.backgroundColor = NSColor.black.cgColor
                glass.isHidden = true
            }
        }
    }

    /// The part of the screen-wide band under the strip, in the band's pixels. Cropping shares the band's
    /// memory; it is redone only when the strip moves or a new band arrives.
    private func slice(of band: WallpaperBand.Band, frame: NSRect, screen: NSScreen) -> CGImage? {
        let key = "\(ObjectIdentifier(band.image))-\(frame)"
        if key == sliceKey, let cutSlice { return cutSlice }
        let rect = CGRect(x: (frame.minX - screen.frame.minX) * band.scale, y: 0, width: frame.width * band.scale, height: CGFloat(band.image.height)).integral
        cutSlice = band.image.cropping(to: rect)
        sliceKey = key
        return cutSlice
    }

    private static func capsuleMask(height: CGFloat) -> NSImage {
        let radius = height / 2
        let image = NSImage(size: NSSize(width: height + 1, height: height), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: 0, left: radius, bottom: 0, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: Spaces and the bar's height

    /// The strip joins full-screen spaces only while macOS keeps the menu bar in them. Seen on macOS 27.2
    /// (13 Nov 2026): without `.fullScreenAuxiliary` a panel is put into the full-screen spaces that exist
    /// when it is first shown and into none made later, so a strip up since login was missing from every
    /// app taken full screen afterwards. Without the flag it is left to the desktop spaces, which is right
    /// when the bar auto-hides in full screen.
    func joinSpaces() {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if MenuBarGeometry.barStaysInFullScreen { behavior.insert(.fullScreenAuxiliary) }
        if panel.collectionBehavior != behavior { panel.collectionBehavior = behavior }
    }

    /// Shown, yet not in the space now in front: order it in again, which places it in the current spaces.
    /// A net under `joinSpaces`, for a full-screen space the window server did not add the panel to.
    func rejoinActiveSpace() {
        guard MenuBarGeometry.barStaysInFullScreen, panel.isVisible, !panel.isOnActiveSpace else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    /// Reads the bar's height from its window only when macOS keeps the bar in full screen and the
    /// visible frame does not show it; otherwise the visible frame is the answer and nothing is read.
    func readBarWindow() {
        guard MenuBarGeometry.barStaysInFullScreen, let screen, MenuBarGeometry.menuBar(on: screen, windowHeight: nil) == nil else {
            barWindowHeight = nil; return
        }
        barWindowHeight = MenuBarGeometry.menuBarWindowHeight(on: screen)
    }

    // MARK: Showing the real menus

    func spritesInUse() { inUse = true; hoverSince = nil }

    /// Watches the pointer and ⌘ only while the pointer is over the strip or the strip is faded: a
    /// global key monitor would need Accessibility and would run all day. Changing the reveal choice
    /// while faded is settled on the next tick.
    private func watchPointer() {
        guard pointerTimer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pointerTick() } }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
        pointerTick()
    }

    private func pointerTick() {
        guard owner.dragged == nil else { return }
        let command = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .command
        let over = panel.isVisible && panel.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation)
        let menuOpen = owner.menuOpen
        switch SpritePlacement.shared.reveal {
        case .command:
            if revealed {
                if !command && !menuOpen { setRevealed(false) }
                return
            }
            if command && over { setRevealed(true); return }
        case .hover:
            if revealed {
                // Leaving brings the sprites back, unless a menu is open; ⌘ over the strip does at once.
                if over ? command : !menuOpen { setRevealed(false) }
                return
            }
            if over && !command && !inUse {
                // Sprites answer clicks until the pointer has rested this long; then the menus show.
                let now = ProcessInfo.processInfo.systemUptime
                if let since = hoverSince { if now - since >= SpritePlacement.shared.hoverDelay { setRevealed(true) } } else { hoverSince = now }
                return
            }
            hoverSince = nil
            if !over { inUse = false }
        }
        if !over { pointerTimer?.invalidate(); pointerTimer = nil }
    }

    private func setRevealed(_ value: Bool) {
        revealed = value; hoverSince = nil
        panel.ignoresMouseEvents = value
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = value ? 0 : 1
        }
    }
}

/// Where the menu bar, its menus, the notch and the status items are on a display. Window bounds, levels
/// and owners only, readable without Screen Recording; no titles or contents.
@MainActor
private enum MenuBarGeometry {
    /// macOS's *Automatically hide and show the menu bar* is Never or On Desktop Only, so a full-screen
    /// app keeps its menu bar and the strip has something to sit on there.
    static var barStaysInFullScreen: Bool { UserDefaults.standard.bool(forKey: "AppleMenuBarVisibleInFullscreen") }

    static var finder: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier
    }

    /// A screen's rectangle in the window server's space (origin top-left of the primary display), which
    /// is also where Accessibility reports positions.
    static func windowServerRect(of screen: NSScreen) -> CGRect {
        let top = (NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY) - screen.frame.maxY
        return CGRect(x: screen.frame.minX, y: top, width: screen.frame.width, height: screen.frame.height)
    }

    /// The display a menu bar read through Accessibility lies on. Only x can be trusted: an app's menus are
    /// reported at its own display's x but at the active display's y (seen 28 Nov 2026, macOS 27.2: Safari in
    /// front on the LG read at x −927, y 3 while the built-in display was active; Arc on the built-in read at
    /// the LG's y once Safari was active). So the Apple menu, a few points in from its display's left edge,
    /// decides; `preferred` and then y break a tie between displays sharing a left edge.
    static func screen(holding frames: [CGRect]?, preferring preferred: NSScreen? = nil) -> NSScreen? {
        guard let first = frames?.first(where: { $0.width > 0 }) else { return nil }
        let candidates = NSScreen.screens.filter { first.minX >= $0.frame.minX - 1 && first.minX < $0.frame.minX + 40 }
        if let preferred, candidates.contains(preferred) { return preferred }
        if candidates.count == 1 { return candidates[0] }
        let point = CGPoint(x: first.midX, y: first.midY)
        return candidates.first { windowServerRect(of: $0).contains(point) } ?? candidates.first
    }

    /// A menu bar's menus as offsets from its screen's left edge: the bold app-name menu's right edge and
    /// the last menu's. A bar draws the same app's menus at the same offsets on every display. Nil when
    /// they could not be read or lie on no screen.
    static func menus(_ frames: [CGRect]?, preferring preferred: NSScreen?) -> (start: CGFloat, end: CGFloat?)? {
        guard let screen = screen(holding: frames, preferring: preferred) else { return nil }
        let origin = screen.frame.minX
        // The first two are the Apple menu and the app's bold name; those stay visible.
        let onBar = (frames ?? []).filter { $0.width > 0 && $0.minX >= origin - 1 && $0.maxX <= screen.frame.maxX + 1 }
        guard onBar.count >= 2 else { return nil }
        let end = onBar.count > 2 ? onBar.dropFirst(2).map(\.maxX).max() ?? onBar[1].maxX : onBar[1].maxX
        return (onBar[1].maxX - origin, end - origin)
    }

    /// For each display, the app with the frontmost ordinary window on it: the app whose menus that
    /// display's bar keeps showing while another display is active.
    static func owners(front: pid_t) -> [CGDirectDisplayID: pid_t] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var regular: [pid_t: Bool] = [:]
        var owners: [CGDirectDisplayID: pid_t] = [:]
        let screens = NSScreen.screens.compactMap { screen in screen.displayID.map { ($0, windowServerRect(of: screen)) } }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 0) > 0,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 40, rect.height > 40 else { continue }
            let isRegular = regular[pid] ?? {
                let value = NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
                regular[pid] = value
                return value
            }()
            guard isRegular else { continue }
            for (display, frame) in screens where owners[display] == nil {
                let overlap = frame.intersection(rect)
                if !overlap.isNull, overlap.width * overlap.height > 0.1 * rect.width * rect.height { owners[display] = pid }
            }
            if owners.count == screens.count { break }
        }
        return owners
    }

    /// The menu bar's rectangle, or nil when the bar is hidden (auto-hide on the desktop or in full screen,
    /// or a display that has no bar because *Displays have separate Spaces* is off).
    static func menuBar(on screen: NSScreen, windowHeight: CGFloat?) -> NSRect? {
        var height = screen.frame.maxY - screen.visibleFrame.maxY
        if height < 16, let windowHeight { height = windowHeight }
        guard height >= 16 else { return nil }
        return NSRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
    }

    /// The height of the window server's menu bar window where it is on screen along the top of this
    /// screen. Bounds, level and owner only, like the status-item read below.
    static func menuBarWindowHeight(on screen: NSScreen) -> CGFloat? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let top = windowServerRect(of: screen).minY
        let menuLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == menuLayer,
                  (info[kCGWindowOwnerName as String] as? String) == "Window Server",
                  ((info[kCGWindowAlpha as String] as? Double) ?? 0) > 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  abs(rect.minY - top) < 2, (16...60).contains(rect.height),
                  abs(rect.minX - screen.frame.minX) < 2, abs(rect.width - screen.frame.width) < 2 else { continue }
            return rect.height
        }
        return nil
    }

    static func notchLeftEdge(on screen: NSScreen) -> CGFloat? {
        guard var area = screen.auxiliaryTopLeftArea, area.width > 0, area.width < screen.frame.width else { return nil }
        // Reported in screen-local points on some displays; bring it into global space.
        if !screen.frame.intersects(area) { area = area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }
        return area.maxX
    }

    /// Without Accessibility the app's menus cannot be read; this places the strip after the app's
    /// name by measuring it in the menu bar's bold font, with room for the Apple menu before it. In points
    /// from the screen's left edge.
    static func estimatedAppNameEnd(name: String?) -> CGFloat {
        let name = name ?? NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        let font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize(for: .regular))
        return 44 + (name as NSString).size(withAttributes: [.font: font]).width + 16
    }

    /// The left edge of the leftmost status item on the screen's menu bar.
    static func leftmostStatusItem(on screen: NSScreen?, excluding own: Set<CGWindowID>) -> CGFloat? {
        guard let screen,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let top = windowServerRect(of: screen).minY
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        var leftmost: CGFloat?
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == statusLayer,
                  let number = (info[kCGWindowNumber as String] as? Int).map({ CGWindowID($0) }), !own.contains(number),
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  abs(rect.minY - top) < 2, rect.height < 60,
                  rect.minX >= screen.frame.minX, rect.maxX <= screen.frame.maxX + 1 else { continue }
            leftmost = min(leftmost ?? rect.minX, rect.minX)
        }
        return leftmost
    }
}


/// The frontmost app's menu bar items, read through Accessibility. Frames only — no titles.
enum AppMenuBarReader {
    nonisolated static func frames(pid: pid_t) -> [CGRect]? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        // A hung app must not hold the strip up.
        AXUIElementSetMessagingTimeout(app, 0.3)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar) == .success,
              let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return nil }
        return items.compactMap(frame)
    }

    private nonisolated static func frame(of element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}
