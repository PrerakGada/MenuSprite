import AppKit
import Combine
import QuartzCore
import SwiftUI
import PowerControl
import SystemMonitoring

/// The Battery & Power board: one fixed page of readings, and a Controls page in the same place.
/// Every section of the page has a fixed height, so what is below never moves while it is read. The one
/// exception is View all, which the reader asks for.
@MainActor
final class EnergyBoardController: NSViewController {
    let monitoring: MonitoringStore
    let processes: MemoryBoardStore
    let power: PowerStore
    /// Nil when the dashboard is hosted by the hub panel rather than by a sprite: there is then no
    /// sprite to pause, so the dashboard is always live and its Customize action is hidden.
    let id: UUID?
    let embedded: Bool
    private let configure: () -> Void
    private let close: () -> Void
    private let observationID = UUID()
    private var subscriptions: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var pending = false
    private var stopped = false
    private var lastPowerRefresh = Date.distantPast
    private var freshnessStamp: Date?
    private var staleRefresh: DispatchWorkItem?
    private var wasEnabled: Bool
    private var scroll: NSScrollView!
    private(set) var document: EnergyDocumentView!
    private var limitButton: NSButton!
    private var dischargeButton: NSButton!
    private var topUpButton: NSButton!
    private var controlsButton: NSButton!
    private var rangeControl: NSSegmentedControl!
    private var viewAllButton: NSButton!
    /// The Controls page; exists only while it is showing.
    private var controlsPage: NSView?
    private let options = EnergyBoardOptions()
    private var prefs: UserDefaults { .standard }
    var forceReducedMotion = false { didSet { updateContents() } }
    var isAnimating: Bool { document?.isAnimating == true }
    var controlActionsEnabled: Bool { topUpButton?.isEnabled == true }
    var isStopped: Bool { stopped }
    init(monitoring: MonitoringStore, processes: MemoryBoardStore, power: PowerStore, id: UUID?,
         embedded: Bool = false, configure: @escaping () -> Void, close: @escaping () -> Void) {
        self.monitoring = monitoring; self.processes = processes; self.power = power; self.id = id
        self.embedded = embedded
        self.configure = configure; self.close = close
        wasEnabled = id.map { sprite in monitoring.sprites.first { $0.id == sprite }?.enabled == true } ?? true
        super.init(nibName: nil, bundle: nil)
        processes.setIconConsumers([])
    }
    required init?(coder: NSCoder) { fatalError() }
    private var spriteEnabled: Bool {
        guard let id else { return true }
        return monitoring.sprites.first { $0.id == id }?.enabled == true
    }
    override func loadView() {
        let root = EnergyBackgroundView(frame: NSRect(x: 0, y: 0, width: EnergyDocumentView.preferredWidth, height: 830))
        root.cornerRadius = embedded ? 0 : 18
        // Draw rounded window edges directly; clipping the whole animated layer
        // tree forces a large offscreen composition surface on this OS.
        view = root
        limitButton = pill("", action: #selector(toggleControls))
        setLimitTitle("Limit:", "\(power.band.upper)%")
        dischargeButton = pill("Discharge", action: #selector(discharge), symbol: "minus.circle")
        topUpButton = pill("Top Up", action: #selector(topUp), symbol: "plus.circle")
        controlsButton = pill("Controls", action: #selector(toggleControls), symbol: "slider.horizontal.3")
        controlsButton.toolTip = "Charge limit, sailing, keep awake, fans and every other power option"
        let topClose = pill("", action: #selector(dismissPanel), symbol: "xmark")
        topClose.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Battery & Power")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        topClose.toolTip = "Close (Esc)"
        topClose.setAccessibilityLabel("Close Battery & Power")
        topClose.setAccessibilityIdentifier("energy-close")
        topClose.isHidden = embedded
        limitButton.setAccessibilityIdentifier("energy-limit")
        dischargeButton.setAccessibilityIdentifier("energy-discharge")
        topUpButton.setAccessibilityIdentifier("energy-top-up")
        controlsButton.setAccessibilityIdentifier("energy-controls")
        for button in [limitButton!, dischargeButton!, topUpButton!, controlsButton!, topClose] { root.addSubview(button) }
        scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true; scroll.borderType = .noBorder; scroll.horizontalScrollElasticity = .none
        scroll.contentView.postsBoundsChangedNotifications = true
        document = EnergyDocumentView(monitoring: monitoring, processes: processes, power: power)
        document.historyRange = prefs.string(forKey: "energy.historyRange").flatMap(HistoryRange.init(rawValue:)) ?? .hours24
        scroll.documentView = document; root.addSubview(scroll)
        let spriteSettings = pill("Customize", action: #selector(openSpriteSettings))
        let dismiss = pill("Close", action: #selector(dismissPanel))
        // The hub supplies its own footer.
        spriteSettings.isHidden = embedded || id == nil
        dismiss.isHidden = embedded
        for button in [spriteSettings, dismiss] { root.addSubview(button) }
        for v in root.subviews { v.translatesAutoresizingMaskIntoConstraints = false }
        var constraints: [NSLayoutConstraint] = [
            // AlDente's row: the limit on the left, Discharge and Top Up pushed right, then Controls (and × when standalone).
            limitButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14), limitButton.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            dischargeButton.leadingAnchor.constraint(greaterThanOrEqualTo: limitButton.trailingAnchor, constant: 6), dischargeButton.centerYAnchor.constraint(equalTo: limitButton.centerYAnchor),
            topUpButton.leadingAnchor.constraint(equalTo: dischargeButton.trailingAnchor, constant: 6), topUpButton.centerYAnchor.constraint(equalTo: limitButton.centerYAnchor),
            controlsButton.leadingAnchor.constraint(equalTo: topUpButton.trailingAnchor, constant: 6), controlsButton.centerYAnchor.constraint(equalTo: limitButton.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 52), scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            embedded ? scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor) : scroll.bottomAnchor.constraint(equalTo: dismiss.topAnchor, constant: -10),
            spriteSettings.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14), spriteSettings.centerYAnchor.constraint(equalTo: dismiss.centerYAnchor), spriteSettings.heightAnchor.constraint(equalTo: dismiss.heightAnchor),
            dismiss.widthAnchor.constraint(equalToConstant: 68), dismiss.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14), dismiss.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12), dismiss.heightAnchor.constraint(equalToConstant: 28)
        ]
        if embedded {
            constraints.append(controlsButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14))
        } else {
            constraints += [
                topClose.leadingAnchor.constraint(equalTo: controlsButton.trailingAnchor, constant: 6),
                topClose.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
                topClose.centerYAnchor.constraint(equalTo: limitButton.centerYAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        rangeControl = NSSegmentedControl(labels: HistoryRange.allCases.map(\.title), trackingMode: .selectOne, target: self, action: #selector(changeRange))
        rangeControl.segmentDistribution = .fillEqually; rangeControl.controlSize = .regular; rangeControl.font = .systemFont(ofSize: 11)
        rangeControl.selectedSegment = HistoryRange.allCases.firstIndex(of: document.historyRange) ?? 0
        rangeControl.setAccessibilityLabel("History period"); rangeControl.setAccessibilityIdentifier("energy-history-range")
        document.addSubview(rangeControl)
        viewAllButton = NSButton(title: "", target: self, action: #selector(toggleAllApps))
        viewAllButton.isBordered = false; viewAllButton.font = .systemFont(ofSize: 11, weight: .semibold); viewAllButton.contentTintColor = .controlAccentColor
        viewAllButton.alignment = .right; viewAllButton.setAccessibilityIdentifier("energy-view-all")
        document.addSubview(viewAllButton)
        options.changed = { [weak self] in self?.updateContents() }
        for publisher in [monitoring.objectWillChange.eraseToAnyPublisher(), processes.objectWillChange.eraseToAnyPublisher(), power.objectWillChange.eraseToAnyPublisher(),
                          power.history.objectWillChange.eraseToAnyPublisher(), power.powerHistory.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] _ in self?.queueUpdate() }.store(in: &subscriptions)
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.updateAnimationVisibility() } })
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.updateAnimationVisibility() } })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.updateContents() } })
        power.observeBattery(observationID)
        updateContents()
    }
    override func viewDidAppear() { super.viewDidAppear(); updateAnimationVisibility() }
    override func viewDidLayout() {
        super.viewDidLayout(); guard document != nil else { return }
        document.frame.size.width = scroll.contentSize.width; updateContents()
    }
    private func pill(_ title: String, action: Selector, symbol: String? = nil) -> NSButton {
        let button = EnergyPillButton(title: title, target: self, action: action)
        button.isBordered = false; button.controlSize = .regular; button.tag = 900
        button.font = .systemFont(ofSize: 13, weight: .semibold)
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium))
            button.imagePosition = title.isEmpty ? .imageOnly : .imageTrailing
            button.imageHugsTitle = true
        }
        return button
    }
    /// "Limit:" bold, the value regular, as AlDente sets it.
    private func setLimitTitle(_ label: String, _ value: String) {
        let title = NSMutableAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.labelColor])
        title.append(NSAttributedString(string: " " + value, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.labelColor]))
        limitButton.attributedTitle = title
    }
    private func queueUpdate() {
        guard !pending, !stopped else { return }; pending = true
        DispatchQueue.main.async { [weak self] in self?.pending = false; self?.updateContents() }
    }
    private func updateContents() {
        guard isViewLoaded, !stopped else { return }
        guard scroll.contentSize.width >= 300 else { view.needsLayout = true; return }
        let enabled = spriteEnabled
        if wasEnabled != enabled { wasEnabled = enabled; if enabled { processes.start() } else { processes.stop() } }
        let interval = id.flatMap { sprite in monitoring.sprites.first { $0.id == sprite }?.interval } ?? 2
        document.enabled = enabled; document.maximumAge = max(8, interval * 2 + 3)
        document.chartVisibility = [options.showPower, options.showBattery]; document.showFlow = options.showFlow
        document.reducedMotion = forceReducedMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if power.usesSystemLimit { updateSystemLimitControls(enabled) } else {
            setLimitTitle(power.snapshot.mode == .off || power.band != power.snapshot.band ? "Target:" : "Limit:", "\(power.band.upper)%")
            limitButton.toolTip = "MenuSprite’s saved target. It is only enforced while MenuSprite battery control is active."
            topUpButton.title = power.snapshot.mode == .topUp ? "Stop Top Up" : "Top Up"
            dischargeButton.title = power.snapshot.mode == .discharge ? "Stop Discharge" : "Discharge"
            topUpButton.contentTintColor = power.snapshot.mode == .topUp ? .systemBlue : nil
            dischargeButton.contentTintColor = power.snapshot.mode == .discharge ? .systemOrange : nil
            topUpButton.isEnabled = enabled && power.canControlBattery && power.band.valid
            dischargeButton.isEnabled = enabled && power.canDischarge && power.band.valid && (power.snapshot.mode == .discharge || (power.snapshot.percent ?? 0) > power.band.upper)
            topUpButton.toolTip = power.batteryControlReason ?? "Charge to 100% once, then return to your charge band."
            dischargeButton.toolTip = power.dischargeReason ?? "Use the battery while connected until it reaches your limit; no artificial workload."
        }
        rangeControl.isHidden = !(enabled && (options.showBattery || options.showPower))
        rangeControl.frame = document.rangeFrame
        viewAllButton.isHidden = !enabled || !document.offersViewAll
        viewAllButton.title = document.viewAllTitle
        viewAllButton.frame = document.viewAllFrame
        if document.frame.height != document.requiredHeight { document.frame.size.height = document.requiredHeight }
        document.updateLayers(); document.needsDisplay = true
        view.needsDisplay = true
        updateAnimationVisibility()
        if power.helperInstalled && Date().timeIntervalSince(lastPowerRefresh) > 5 {
            lastPowerRefresh = Date(); power.refreshBatteryStatus()
        }
        if let stamp = monitoring.lastSample, stamp != freshnessStamp {
            freshnessStamp = stamp; staleRefresh?.cancel()
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateContents() } }
            staleRefresh = item
            DispatchQueue.main.asyncAfter(deadline: .now() + document.maximumAge + 0.1, execute: item)
        }
    }
    private func updateAnimationVisibility() {
        guard document != nil else { return }
        let onScreen = view.window?.isVisible == true && view.window?.occlusionState.contains(.visible) == true
        document.setMotionActive(!stopped && wasEnabled && options.animate && onScreen && controlsPage == nil && scroll.contentView.bounds.intersects(document.flowRect))
        if !stopped { processes.setIconConsumers(document.visibleIconConsumers(in: scroll.contentView.bounds)) }
    }
    func stop() {
        guard !stopped else { return }; stopped = true
        staleRefresh?.cancel(); staleRefresh = nil
        document?.setMotionActive(false); document?.removeAnimations()
        processes.stop()
        power.stopObservingBattery(observationID); subscriptions.removeAll()
        for observer in observers { NotificationCenter.default.removeObserver(observer); NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
    }
    func showControlsForValidation() { if controlsPage == nil { toggleControls() } }
    func refreshForValidation() { refreshReadings() }
    /// The whole Controls page in place of the readings, inside the same panel.
    @objc private func toggleControls() {
        if let page = controlsPage {
            page.removeFromSuperview(); controlsPage = nil; scroll.isHidden = false
            controlsButton.title = "Controls"
            controlsButton.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        } else {
            let page = NSHostingView(rootView: PowerView(store: power, board: options))
            page.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(page)
            NSLayoutConstraint.activate([page.topAnchor.constraint(equalTo: scroll.topAnchor), page.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
                                         page.leadingAnchor.constraint(equalTo: view.leadingAnchor), page.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
            controlsPage = page; scroll.isHidden = true
            controlsButton.title = "Overview"
            controlsButton.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        }
        controlsButton.invalidateIntrinsicContentSize()
        view.needsDisplay = true; updateAnimationVisibility()
    }
    @objc private func changeRange() {
        let range = HistoryRange.allCases[max(0, rangeControl.selectedSegment)]
        document.historyRange = range
        prefs.set(range.rawValue, forKey: "energy.historyRange")
        updateContents()
    }
    @objc private func toggleAllApps() { document.appsExpanded.toggle(); updateContents() }
    @objc private func topUp() {
        if power.usesSystemLimit { power.toggleTopUp() } else { power.battery(power.snapshot.mode == .topUp ? .maintain : .topUp) }
    }
    @objc private func discharge() {
        if power.usesSystemLimit { power.toggleDischarge() }
        else if power.snapshot.mode == .discharge { power.stopBattery() } else { power.runOnBattery() }
    }
    /// macOS's own limit: the buttons act on it directly and say what macOS is doing.
    private func updateSystemLimitControls(_ enabled: Bool) {
        let draining = power.dischargeActive
        setLimitTitle("Limit:", power.saverEnabled ? "\(power.band.upper)%" : "off")
        limitButton.toolTip = "macOS holds this limit, through sleep and even with MenuSprite quit. Drag the line on the battery bar, or open Controls."
        topUpButton.title = power.topUpActive ? "Stop Top Up" : "Top Up"
        dischargeButton.title = draining ? "Stop Discharge" : "Discharge"
        topUpButton.contentTintColor = power.topUpActive ? .systemBlue : nil
        dischargeButton.contentTintColor = draining ? .systemOrange : nil
        topUpButton.isEnabled = enabled && power.canSetLimit && (power.topUpActive || power.snapshot.pluggedIn == true)
        dischargeButton.isEnabled = enabled && power.canSetLimit && (draining || power.canDischargeToLimit)
        topUpButton.toolTip = power.batteryControlReason ?? "Charge to 100% once. Your \(power.band.upper)% limit returns when you unplug."
        dischargeButton.toolTip = power.batteryControlReason ?? (draining
            ? "macOS is running the Mac from the battery down to \(power.band.upper)%. Stop to hold the current level."
            : "Above the limit the cable runs the Mac and the level is held. Discharge runs from the battery, cable connected, down to \(power.band.upper)%. No artificial workload.")
    }
    @objc private func refreshReadings() { guard !stopped else { return }; monitoring.refresh(); power.refreshBatteryStatus(); if wasEnabled { processes.refresh() } }
    @objc private func openSpriteSettings() { configure() }
    @objc private func dismissPanel() { close() }
}

private final class EnergyBackgroundView: NSView {
    var cornerRadius: CGFloat = 18
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill(); bounds.fill(using: .copy)
        NSColor(calibratedWhite: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.11 : 0.985, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // Glass capsules: a faint wash and a hairline edge.
        for case let button as NSButton in subviews where button.tag == 900 && !button.isHidden {
            let path = NSBezierPath(roundedRect: button.frame, xRadius: button.frame.height / 2, yRadius: button.frame.height / 2)
            NSColor(calibratedWhite: dark ? 1 : 0, alpha: dark ? 0.07 : 0.045).setFill(); path.fill()
            NSColor(calibratedWhite: dark ? 1 : 0, alpha: dark ? 0.16 : 0.12).setStroke(); path.lineWidth = 1; path.stroke()
        }
    }
}

/// A capsule button sized to its title and icon, 30 pt tall.
private final class EnergyPillButton: NSButton {
    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: title.isEmpty && attributedTitle.length == 0 ? 30 : size.width + 20, height: 30)
    }
}
