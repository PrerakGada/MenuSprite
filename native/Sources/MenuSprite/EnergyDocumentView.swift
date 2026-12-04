import AppKit
import SystemMonitoring
import PowerControl

@MainActor
final class EnergyDocumentView: NSView {
    private let monitoring: MonitoringStore
    private let processes: MemoryBoardStore
    private let power: PowerStore
    var enabled = true
    var maximumAge: TimeInterval = 8
    var reducedMotion = false
    /// Power used, then battery level.
    var chartVisibility = [true, true]
    /// The period both charts show.
    var historyRange = HistoryRange.hours24
    /// View all: every app and background process rather than the fixed card.
    var appsExpanded = false
    var showFlow = true
    /// Render harness only: where the limit handle sits when no limit is on.
    var previewLimit: Int?
    private var motionActive = false
    private var motionTimer: Timer?
    private var cachedFlow: EnergyFlow?
    private var cachedBreakdown: PowerBreakdown?
    private var cachedIcons: Set<String> = []
    private var cachedFlowImage: NSImage?
    private var cachedFlowSize = NSSize.zero
    private var cachedFlowDark = false
    private var renderingFlowCache = false
    private var accessibilityRows: [NSAccessibilityElement] = []
    private let violet = NSColor(red: 0.62, green: 0.48, blue: 0.98, alpha: 1)
    private let blue = NSColor(red: 0.39, green: 0.58, blue: 0.97, alpha: 1)
    private let green = NSColor(red: 0.42, green: 0.79, blue: 0.52, alpha: 1)
    private let amber = NSColor(red: 0.80, green: 0.66, blue: 0.38, alpha: 1)
    private let cyan = NSColor(red: 0.36, green: 0.80, blue: 0.86, alpha: 1)
    private let slate = NSColor(red: 0.58, green: 0.61, blue: 0.68, alpha: 1)
    /// Power Used's two series, checked with the palette validator in both appearances.
    private let chartViolet = NSColor(red: 0x8F / 255, green: 0x6C / 255, blue: 0xEB / 255, alpha: 1)
    private let chartAmber = NSColor(red: 0xBC / 255, green: 0x86 / 255, blue: 0x26 / 255, alpha: 1)
    private let barGreen = NSColor(red: 0.15, green: 0.57, blue: 0.30, alpha: 1)
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private var muted: NSColor { NSColor(calibratedWhite: dark ? 0.69 : 0.39, alpha: 1) }
    private var foreground: NSColor { NSColor(calibratedWhite: dark ? 0.93 : 0.12, alpha: 1) }
    /// Glass: every surface is a faint wash with a hairline edge, as in AlDente.
    private var surface: NSColor { NSColor(calibratedWhite: dark ? 1 : 0, alpha: dark ? 0.065 : 0.045) }
    private var hairline: NSColor { NSColor(calibratedWhite: dark ? 1 : 0, alpha: dark ? 0.13 : 0.10) }
    /// Render harness only: a made-up flow to lay out instead of the live readings.
    var previewFlow: EnergyFlow?
    var flow: EnergyFlow { previewFlow ?? EnergyFlow(readings: monitoring.readings, maximumAge: maximumAge) }
    /// Something worth reading (a failed write, another battery app). Routine state is the bar's icons.
    private var issue: String? { power.notice ?? power.batteryControlReason ?? power.calibrationNote ?? helperOffer }
    /// Without the helper macOS still takes 80–100% in 5% steps, so nothing is blocked; say once what turning it on adds.
    private var helperOffer: String? {
        guard let action = power.helperActionTitle, !power.helperInstalled else { return nil }
        return "\(power.helperReason ?? "") \(action.replacingOccurrences(of: "…", with: "")) ›"
    }
    /// The warning row turns the helper on when that is what it is asking for.
    private var issueOffersHelper: Bool { helperOffer != nil && issue == helperOffer }
    /// A fixed line under the bar: what the battery is doing, or what needs attention. It is always
    /// there, so a warning coming and going moves nothing.
    private var issueRect: NSRect { NSRect(x: 12, y: 44, width: bounds.width - 24, height: 34) }
    private let statusBottom: CGFloat = 82
    static let flowHeight: CGFloat = 204
    var flowRect: NSRect { NSRect(x: 0, y: statusBottom, width: bounds.width, height: showFlow ? Self.flowHeight : 0) }
    /// Render harness only: an adapter or histories to draw instead of the live ones.
    var previewAdapter: PowerAdapterInfo?
    var previewHistory: [BatteryHistoryPoint]?
    var previewPower: [PowerSlot]?
    private var adapter: PowerAdapterInfo? { previewAdapter ?? power.powerAdapter }
    private var adapterRect: NSRect { NSRect(x: 12, y: flowRect.maxY + (showFlow ? 6 : 0), width: bounds.width - 24, height: 72) }
    private var appsTop: CGFloat { adapterRect.maxY + 8 }
    private static let rowHeight: CGFloat = 36
    /// Rows in the closed apps card, the last being Background.
    private static let appSlots = 6
    private var appsRect: NSRect {
        let rows = appsExpanded ? max(Self.appSlots, appsLayout.rows.count + 1) : Self.appSlots
        return NSRect(x: 12, y: appsTop, width: bounds.width - 24, height: 42 + CGFloat(rows) * Self.rowHeight + 30)
    }
    private var chartsTop: CGFloat { appsRect.maxY + 12 }
    private var hasCharts: Bool { chartVisibility[0] || chartVisibility[1] }
    var rangeFrame: NSRect { NSRect(x: 12, y: chartsTop, width: bounds.width - 24, height: 26) }
    private var batteryRect: NSRect { NSRect(x: 12, y: chartsTop + (hasCharts ? 34 : 0), width: bounds.width - 24, height: chartVisibility[1] ? 196 : 0) }
    private var powerRect: NSRect {
        NSRect(x: 12, y: batteryRect.maxY + (chartVisibility[1] ? 12 : 0), width: bounds.width - 24, height: chartVisibility[0] ? 186 : 0)
    }
    /// macOS's battery menu lists "Apps Using Significant Energy"; this is the CPU-energy
    /// equivalent: an app shows once it draws at least this much.
    static let significantWatts = 0.1
    /// Panel width wherever the dashboard is shown: wide enough for the flow's category pills
    /// beside the sources and the Mac (was 430 before the categories, 29 Sep).
    nonisolated static let preferredWidth: CGFloat = 560
    // MARK: Foreground and background

    /// Info.plist facts per app bundle, read once while the dashboard lives.
    private var bundleFacts: [String: BundleFacts?] = [:]
    private func side(of consumer: MemoryConsumer) -> PowerSide {
        guard let path = consumer.bundlePath else { return PowerSides.classify(consumer, facts: nil) }
        if bundleFacts[path] == nil { bundleFacts[path] = .some(BundleFacts.read(bundlePath: path)) }
        return PowerSides.classify(consumer, facts: bundleFacts[path] ?? nil)
    }
    private struct Insight { let key: String; let breakdown: PowerBreakdown; let foreground: [ProcessConsumerRate]; let background: [ProcessConsumerRate]; let backgroundWatts: Double }
    private var insightCache: Insight?
    /// Render harness only: a made-up breakdown to go with `previewFlow`.
    var previewBreakdown: PowerBreakdown?
    /// Rebuilt when a new process interval or new sensor figures arrive, not on every frame.
    private var insight: Insight {
        let f = flow, rows = processes.hasInterval ? processes.ranked : []
        let system: Double = f.system ?? -1, outside: Double = f.difference ?? -1
        let key = "\(processes.sampleCount)|\(rows.count)|\(system)|\(outside)"
        if let insightCache, insightCache.key == key { return insightCache }
        var sides: [String: PowerSide] = [:]
        for row in rows { sides[row.id] = side(of: row.consumer) }
        let background = rows.filter { sides[$0.id] == .background }
        let result = Insight(key: key, breakdown: PowerBreakdown.make(system: f.system, outside: f.difference, rows: rows) { [weak self] in self?.side(of: $0) ?? .background },
                             foreground: rows.filter { sides[$0.id] == .foreground && $0.value >= Self.significantWatts },
                             background: background.filter { $0.value >= Self.significantWatts }, backgroundWatts: background.reduce(0) { $0 + $1.value })
        insightCache = result; return result
    }
    var breakdown: PowerBreakdown { previewBreakdown ?? insight.breakdown }
    private struct AppsLayout {
        var rows: [(row: ProcessConsumerRate, y: CGFloat, height: CGFloat, indent: CGFloat)] = []
        var backgroundY: CGFloat = 0
        var hidden = 0
    }
    /// Rows have one height and the Background row one place, so a new app changes a line, never the card.
    private var appsLayout: AppsLayout {
        func flattened(_ rows: [ProcessConsumerRate]) -> [(ProcessConsumerRate, CGFloat)] {
            rows.flatMap { row in [(row, CGFloat(0))] + (processes.expanded.contains(row.id) ? row.members.map { ($0, CGFloat(18)) } : []) }
        }
        let foreground = flattened(insight.foreground), background = flattened(insight.background)
        var layout = AppsLayout()
        let first = appsTop + 42
        if !appsExpanded {
            layout.hidden = max(0, foreground.count - (Self.appSlots - 1)) + background.count
            for (index, item) in foreground.prefix(Self.appSlots - 1).enumerated() {
                layout.rows.append((item.0, first + CGFloat(index) * Self.rowHeight, Self.rowHeight, item.1))
            }
            layout.backgroundY = first + CGFloat(Self.appSlots - 1) * Self.rowHeight
            return layout
        }
        var y = first
        for item in foreground { layout.rows.append((item.0, y, Self.rowHeight, item.1)); y += Self.rowHeight }
        layout.backgroundY = y; y += Self.rowHeight
        for item in background { layout.rows.append((item.0, y, Self.rowHeight, item.1)); y += Self.rowHeight }
        return layout
    }
    var offersViewAll: Bool { appsExpanded || appsLayout.hidden > 0 }
    var viewAllTitle: String { appsExpanded ? "Show less" : "View all (\(appsLayout.hidden) more)" }
    var viewAllFrame: NSRect { NSRect(x: appsRect.maxX - 156, y: appsRect.maxY - 25, width: 142, height: 18) }
    var processRowLayout: [(row: ProcessConsumerRate, y: CGFloat, height: CGFloat)] { processRows.map { ($0.row, $0.y, $0.height) } }
    private var processRows: [(row: ProcessConsumerRate, y: CGFloat, height: CGFloat, indent: CGFloat)] { appsLayout.rows }
    var requiredHeight: CGFloat { enabled ? max(appsRect.maxY, batteryRect.maxY, powerRect.maxY) + 18 : 155 }
    func visibleIconConsumers(in visible: NSRect) -> Set<String> {
        guard enabled else { return [] }
        var ids: Set<String> = []
        for item in processRows {
            if visible.intersects(NSRect(x: 12, y: item.y, width: appsRect.width, height: item.height)) { ids.insert(item.row.id) }
        }
        // A heavy app's pill in the flow carries its icon.
        if showFlow && visible.intersects(flowRect) {
            for entry in breakdown.entries { if case .app(let id, _, _) = entry.kind { ids.insert(id) } }
        }
        return ids
    }
    var isAnimating: Bool { motionTimer != nil }
    init(monitoring: MonitoringStore, processes: MemoryBoardStore, power: PowerStore) {
        self.monitoring = monitoring; self.processes = processes; self.power = power
        super.init(frame: NSRect(x: 0, y: 0, width: Self.preferredWidth, height: 1100))
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Battery and power dashboard")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    private func text(_ value: String, _ rect: NSRect, size: CGFloat = 12, weight: NSFont.Weight = .regular,
                      color: NSColor? = nil, alignment: NSTextAlignment = .left, digits: Bool = false, wrap: Bool = false) {
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment
        paragraph.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        (value as NSString).draw(in: rect, withAttributes: [.font: digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color ?? foreground, .paragraphStyle: paragraph])
    }
    private func card(_ rect: NSRect, radius: CGFloat = 18) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        surface.setFill(); path.fill()
        hairline.setStroke(); path.lineWidth = 1; path.stroke()
    }
    /// An SF Symbol fitted (not stretched) into `rect` and tinted.
    private func symbol(_ name: String, in rect: NSRect, color: NSColor? = nil, weight: NSFont.Weight = .semibold) {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let image = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: rect.height * 0.85, weight: weight)) ?? base
        let size = image.size; guard size.width > 0, size.height > 0 else { return }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let fitted = NSRect(x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2, width: size.width * scale, height: size.height * scale)
        let tint = color ?? muted
        let tinted = NSImage(size: fitted.size, flipped: true) { r in
            image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            tint.setFill(); r.fill(using: .sourceAtop); return true
        }
        tinted.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    private var controlStatus: String {
        if power.usesSystemLimit { return power.limitStatus }
        if power.snapshot.recoveryPending { return "Battery control needs recovery" }
        if !power.snapshot.helperConnected && power.snapshot.mode != .off { return "Connection lost · recovery pending" }
        switch power.snapshot.mode {
        case .off: return "MenuSprite charge control is off"
        case .maintain: return "Maintaining \(power.snapshot.band.lower)–\(power.snapshot.band.upper)%"
        case .topUp: return "Topping up to 100%"
        case .discharge: return "Discharging to \(power.snapshot.band.upper)%"
        }
    }
    // MARK: Battery bar and its draggable limit handle

    var batteryBar: NSRect { NSRect(x: 14, y: 8, width: bounds.width - 28, height: 30) }
    /// The value under the pointer while the handle is being dragged; applied on release.
    private(set) var draggingLimit: Int?
    private var limitDraggable: Bool { enabled && power.usesSystemLimit && power.canSetLimit }
    /// Where the handle sits: the drag in progress, else the saved limit; with no limit it rests at
    /// 100%, as AlDente's does, ready to be dragged down.
    private var markerValue: Int? {
        if let draggingLimit { return draggingLimit }
        if power.usesSystemLimit { return power.saverEnabled ? power.band.upper : (previewLimit ?? (limitDraggable ? 100 : nil)) }
        return power.snapshot.controlCeiling ?? power.band.upper
    }
    func limit(atX x: CGFloat) -> Int {
        let bar = batteryBar
        let raw = Int(((x - bar.minX) / bar.width * 100).rounded())
        return min(100, max(21, raw))
    }
    /// What the pack is doing, as icons after the percentage: plug (on the cable) with + charging
    /// or − draining, a sailboat while sailing, pause while held above the limit, ↑ during Top Up.
    private var stateSymbols: [(String, String?)] {
        guard power.snapshot.pluggedIn == true else { return [] }
        let charging = (power.snapshot.chargeCurrent ?? 0) > 0 || (power.batteryAmperage ?? 0) > 50
        let draining = power.usesSystemLimit ? power.isDraining : power.snapshot.mode == .discharge
        var result: [(String, String?)] = [("powerplug.fill", charging ? "plus" : draining ? "minus" : nil)]
        if power.usesSystemLimit && power.isSailing { result.append(("sailboat.fill", nil)) }
        if power.usesSystemLimit && power.isHoldingAboveLimit { result.append(("pause.fill", nil)) }
        if power.topUpActive { result.append(("arrow.up.to.line", nil)) }
        return result
    }
    private func drawBatteryBar(_ current: EnergyFlow) {
        let bar = batteryBar, radius = bar.height / 2
        let track = NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius)
        surface.setFill(); track.fill()
        var filledTo = bar.minX
        if let charge = current.charge {
            let width = bar.width * CGFloat(charge) / 100
            filledTo = bar.minX + width
            let color: NSColor = charge <= 10 && power.snapshot.pluggedIn != true ? .systemRed : barGreen
            NSGraphicsContext.saveGraphicsState(); track.addClip()
            let body = NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: max(bar.height, width), height: bar.height), xRadius: radius, yRadius: radius)
            color.setFill(); body.fill()
            NSColor(calibratedWhite: 1, alpha: 0.16).setStroke(); body.lineWidth = 1; body.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
        hairline.setStroke(); track.lineWidth = 1; track.stroke()
        let label = current.charge.map { String(format: "%.0f%%", $0) } ?? "—"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        let labelWidth = ceil((label as NSString).size(withAttributes: [.font: font]).width) + 2
        let x = bar.minX + 18
        text(label, NSRect(x: x, y: bar.midY - 10, width: labelWidth, height: 20), size: 15, weight: .semibold,
             color: x + labelWidth <= filledTo ? .white : foreground, digits: true)
        var ix = x + labelWidth + 24
        for (name, overlay) in stateSymbols {
            let tint: NSColor = ix + 16 <= filledTo ? .white : foreground
            symbol(name, in: NSRect(x: ix, y: bar.midY - 8, width: 16, height: 16), color: tint)
            ix += 15
            if let overlay { symbol(overlay, in: NSRect(x: ix, y: bar.midY - 6, width: 10, height: 10), color: tint, weight: .heavy); ix += 10 }
            ix += 14
        }
        drawLimitMarker(in: bar)
    }
    private func drawLimitMarker(in bar: NSRect) {
        guard let value = markerValue else { return }
        let x = min(bar.maxX - 5, max(bar.minX + 5, bar.minX + bar.width * CGFloat(value) / 100))
        // AlDente's handle: a light capsule standing proud of the bar.
        let live = limitDraggable || previewLimit != nil
        let handle = NSRect(x: x - 3, y: bar.minY - 5, width: 6, height: bar.height + 10)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowBlurRadius = 3; shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.45); shadow.set()
        (live ? NSColor(calibratedWhite: dark ? 0.94 : 0.30, alpha: 1) : muted).setFill()
        NSBezierPath(roundedRect: handle, xRadius: 3, yRadius: 3).fill()
        NSGraphicsContext.restoreGraphicsState()
        if let draggingLimit {
            let label = "\(draggingLimit)%", width: CGFloat = 46
            let lx = x - width - 8 >= bar.minX + 4 ? x - width - 8 : x + 8
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: lx, y: bar.minY + 5, width: width, height: 20), xRadius: 10, yRadius: 10).fill()
            text(label, NSRect(x: lx, y: bar.minY + 6, width: width, height: 18), size: 12, weight: .bold, color: .white, alignment: .center, digits: true)
        }
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if limitDraggable { addCursorRect(batteryBar.insetBy(dx: 0, dy: -6), cursor: .resizeLeftRight) }
        if issueOffersHelper { addCursorRect(issueRect, cursor: .pointingHand) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if issueOffersHelper, issueRect.contains(point) { power.enableHelper(); return }
        if enabled, let item = processRows.first(where: { !$0.row.members.isEmpty && NSRect(x: 12, y: $0.y, width: bounds.width - 24, height: $0.height).contains(point) }) {
            processes.toggle(item.row.id); return
        }
        guard limitDraggable, batteryBar.insetBy(dx: -6, dy: -6).contains(point) else { super.mouseDown(with: event); return }
        draggingLimit = limit(atX: point.x); needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard draggingLimit != nil else { super.mouseDragged(with: event); return }
        draggingLimit = limit(atX: convert(event.locationInWindow, from: nil).x); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let value = draggingLimit else { super.mouseUp(with: event); return }
        draggingLimit = nil; needsDisplay = true
        power.setLimit(value)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: dark ? 0.11 : 0.985, alpha: 1).setFill(); dirtyRect.fill()
        guard enabled else {
            text("This power sprite is paused.", NSRect(x: 24, y: 20, width: bounds.width - 48, height: 30), weight: .semibold)
            text("Use Customize to enable it. Charts and process collection are paused.", NSRect(x: 24, y: 57, width: bounds.width - 48, height: 65), color: muted, wrap: true)
            return
        }
        let current = flow
        if dirtyRect.minY < statusBottom {
            drawBatteryBar(current)
            if let issue {
                symbol("exclamationmark.triangle.fill", in: NSRect(x: 16, y: 49, width: 13, height: 13), color: .systemOrange)
                text(issue, NSRect(x: 35, y: 46, width: bounds.width - 51, height: 32), size: 10.5, weight: .medium, color: muted, wrap: true)
            } else {
                text(controlStatus, NSRect(x: 16, y: 49, width: bounds.width - 32, height: 16), size: 11, weight: .medium, color: muted)
            }
        }
        if showFlow && flowRect.intersects(dirtyRect) { drawCachedFlow(current) }
        drawApps(dirtyRect)
        drawAdapter(dirtyRect, current)
        drawBattery(dirtyRect)
        drawPower(dirtyRect)
    }
    // MARK: Power adapter

    /// One line: what it is on the left, in colour what it is doing on the right. The detail is in its tip.
    private func drawAdapter(_ dirtyRect: NSRect, _ current: EnergyFlow) {
        let r = adapterRect
        guard r.intersects(dirtyRect) else { return }
        card(r, radius: 20)
        let tile = NSRect(x: r.minX + 12, y: r.minY + 12, width: 48, height: 48)
        let tint = adapter == nil ? amber : green
        tint.withAlphaComponent(dark ? 0.24 : 0.20).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 13, yRadius: 13).fill()
        symbol(adapter == nil ? batterySymbol(current.charge) : "powerplug.fill", in: tile.insetBy(dx: 12, dy: 13), color: tint)
        let left = tile.maxX + 12
        guard let adapter else {
            text("On battery", NSRect(x: left, y: r.minY + 15, width: 200, height: 21), size: 15, weight: .semibold)
            text("No adapter connected", NSRect(x: left, y: r.minY + 38, width: 200, height: 16), size: 11, color: muted)
            return
        }
        let heading = (adapter.watts.map { "\($0) W " } ?? "") + (adapter.name ?? (adapter.brand.map { "\($0) charger" } ?? "USB-C PD"))
        text(heading, NSRect(x: left, y: r.minY + 15, width: 180, height: 21), size: 15, weight: .semibold, digits: true)
        let place = [adapter.port, adapter.cableVendor.map { "\($0) cable" }].compactMap { $0 }.joined(separator: " · ")
        text(place, NSRect(x: left, y: r.minY + 38, width: 180, height: 16), size: 11, color: muted)
        // The charger's voltage steps, the one it is running at lit.
        let right = r.maxX - 14, chipWidth: CGFloat = 40, chipGap: CGFloat = 5
        let steps = adapter.offers.map(\.volts)
        var x = right - CGFloat(steps.count) * (chipWidth + chipGap) + chipGap
        let startX = x
        for volts in steps {
            let chip = NSRect(x: x, y: r.minY + 12, width: chipWidth, height: 20)
            let on = volts == adapter.volts
            let path = NSBezierPath(roundedRect: chip, xRadius: 10, yRadius: 10)
            if on { green.setFill(); path.fill() } else { hairline.setStroke(); path.lineWidth = 1; path.stroke() }
            text("\(Int(volts)) V", NSRect(x: chip.minX, y: chip.minY + 3, width: chip.width, height: 14), size: 10, weight: on ? .bold : .medium, color: on ? .black : muted, alignment: .center, digits: true)
            x += chipWidth + chipGap
        }
        // How much of the charger is in use: green, amber when it is nearly at its limit.
        let barLeft = steps.isEmpty ? right - 200 : startX, used = max(0, current.adapter ?? 0)
        let share = min(1, used / Double(max(1, adapter.watts ?? 100)))
        let track = NSRect(x: barLeft, y: r.minY + 42, width: max(60, right - barLeft - 88), height: 7)
        surface.setFill(); NSBezierPath(roundedRect: track, xRadius: 3.5, yRadius: 3.5).fill()
        (share >= 0.85 ? amber : green).setFill()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: max(7, track.width * share), height: track.height), xRadius: 3.5, yRadius: 3.5).fill()
        text(String(format: "%.0f W in use", used), NSRect(x: track.maxX + 8, y: r.minY + 37, width: right - track.maxX - 8, height: 16), size: 11, weight: .medium, alignment: .right, digits: true)
    }
    /// The small print of the adapter card, for whoever wants it.
    private var adapterTip: String {
        guard let adapter else { return "" }
        var lines = [adapter.title]
        if let negotiated = adapter.negotiated { lines.append("Running at \(negotiated)") }
        if let offers = adapter.offersText { lines.append("Offers \(offers)") }
        for (name, value) in [("Model", adapter.model), ("Serial", adapter.serial), ("Hardware", adapter.hardware), ("Firmware", adapter.firmware)] {
            if let value { lines.append("\(name) \(value)") }
        }
        if !adapter.hasIdentity { lines.append("This charger does not tell macOS its brand or model.") }
        return lines.joined(separator: "\n")
    }
    // MARK: History charts

    private var batteryCache: (key: String, value: BatteryHistorySummary)?
    private var powerCache: (key: String, value: PowerHistorySummary)?
    /// Worked out once a minute or when new data arrives, not on every frame.
    private var batterySummary: BatteryHistorySummary {
        let points = previewHistory ?? power.history.points
        let key = "\(historyRange)|\(points.count)|\(Int(Date().timeIntervalSince1970 / 60))"
        if let batteryCache, batteryCache.key == key { return batteryCache.value }
        let value = BatteryHistory.summary(points, bars: historyRange.bars(.battery))
        batteryCache = (key, value); return value
    }
    private var powerSummary: PowerHistorySummary {
        let slots = previewPower ?? power.powerHistory.slots
        let key = "\(historyRange)|\(slots.count)|\(slots.last?.seconds ?? 0)"
        if let powerCache, powerCache.key == key { return powerCache.value }
        let value = PowerHistory.summary(slots, bars: historyRange.bars(.power))
        powerCache = (key, value); return value
    }
    private var batteryPlot: NSRect { NSRect(x: batteryRect.minX + 14, y: batteryRect.minY + 44, width: batteryRect.width - 64, height: 108) }
    private var powerPlot: NSRect { NSRect(x: powerRect.minX + 14, y: powerRect.minY + 44, width: powerRect.width - 64, height: 100) }
    /// The bar under the pointer, on chart 0 (power) or 1 (battery).
    private var hovered: (chart: Int, bar: Int)?
    private static let dayFormat: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM"); return f }()
    private static let hourFormat: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM j a"); return f }()
    private static let minuteFormat: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE j:mm a"); return f }()
    private func moment(_ start: Date, _ end: Date) -> String {
        let length = end.timeIntervalSince(start)
        return (length >= 86000 ? Self.dayFormat : length >= 3600 ? Self.hourFormat : Self.minuteFormat).string(from: start)
    }
    private func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes) min" : minutes < 6000 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes / 60) h"
    }
    private func energyText(_ wattHours: Double) -> String {
        wattHours >= 1000 ? String(format: "%.2f kWh", wattHours / 1000) : String(format: wattHours >= 10 ? "%.0f Wh" : "%.1f Wh", wattHours)
    }
    private func wattsText(_ value: Double?) -> String { value.map { String(format: $0 >= 10 ? "%.0f W" : "%.1f W", $0) } ?? "—" }
    /// The label under a bar, if this bar starts one: hours in short periods, days in long ones.
    private func axisLabel(_ start: Date) -> String? {
        let calendar = Calendar.current, hour = calendar.component(.hour, from: start), minute = calendar.component(.minute, from: start)
        guard minute == 0 else { return nil }
        switch historyRange {
        case .hours24, .hours48:
            guard hour % (historyRange == .hours48 ? 6 : 3) == 0 else { return nil }
            return hour == 0 ? "12 AM" : hour == 12 ? "12 PM" : "\(hour % 12)"
        case .thisWeek, .days7:
            guard hour == 0 else { return nil }
            return calendar.shortWeekdaySymbols[calendar.component(.weekday, from: start) - 1]
        case .thisMonth, .days30:
            let day = calendar.component(.day, from: start)
            guard hour == 0, day == 1 || (day % 5 == 0 && day < 30) else { return nil }
            return "\(day)"
        }
    }
    private func chartHeading(_ title: String, _ rect: NSRect, _ detail: String) {
        card(rect)
        text(title, NSRect(x: 26, y: rect.minY + 11, width: 130, height: 22), size: 14, weight: .semibold)
        text(detail, NSRect(x: 150, y: rect.minY + 14, width: rect.maxX - 164, height: 18), size: 11.5, weight: .medium, alignment: .right, digits: true)
    }
    private func drawAxis(_ plot: NSRect, marks: [(CGFloat, String)], starts: [Date]) {
        let step = plot.width / CGFloat(max(1, starts.count))
        for (share, label) in marks {
            let y = plot.maxY - plot.height * share
            hairline.setFill(); NSRect(x: plot.minX, y: y, width: plot.width, height: 1).fill()
            text(label, NSRect(x: plot.maxX + 6, y: y - 7, width: 44, height: 14), size: 10, color: muted, digits: true)
        }
        var lastRight: CGFloat = 0
        for (index, start) in starts.enumerated() {
            guard let label = axisLabel(start) else { continue }
            let x = plot.minX + CGFloat(index) * step
            hairline.setFill(); NSRect(x: x, y: plot.minY, width: 1, height: plot.height + 22).fill()
            guard x >= lastRight else { continue }
            text(label, NSRect(x: x + 3, y: plot.maxY + 9, width: 40, height: 13), size: 10, color: muted)
            lastRight = x + 36
        }
    }
    private func drawBar(_ rect: NSRect) {
        let radius = min(rect.width / 2, 2)
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
    /// Bars of the level, shaded and underlined while on power, as macOS's own chart.
    private func drawBattery(_ dirtyRect: NSRect) {
        guard chartVisibility[1], batteryRect.intersects(dirtyRect) else { return }
        let r = batteryRect, plot = batteryPlot, summary = batterySummary, bars = summary.bars
        var detail = "Charged \(summary.charged)%  ·  Drained \(summary.drained)%  ·  On power \(durationText(summary.onPowerSeconds))"
        if let hovered, hovered.chart == 1, bars.indices.contains(hovered.bar) {
            let bar = bars[hovered.bar]
            detail = moment(bar.start, bar.end) + "  ·  " + (bar.percent.map { "\($0)%  ·  \(bar.onPower ? "on power" : "on battery")" } ?? "no record")
        }
        chartHeading("Battery Level", r, summary.isEmpty ? "" : detail)
        if summary.isEmpty {
            text("Collecting battery history. The first fill reads macOS's power log and takes about a minute.", NSRect(x: 26, y: plot.midY - 9, width: r.width - 28, height: 18), size: 11, color: muted, alignment: .center)
            return
        }
        let step = plot.width / CGFloat(bars.count)
        func x(_ index: Int) -> CGFloat { plot.minX + CGFloat(index) * step }
        // Runs of bars on power: the shade behind the bars and the strip under them.
        var runs: [Range<Int>] = [], start: Int?
        for index in bars.indices {
            let on = bars[index].percent != nil && bars[index].onPower
            if on, start == nil { start = index }
            if !on, let begun = start { runs.append(begun..<index); start = nil }
        }
        if let start { runs.append(start..<bars.count) }
        for run in runs {
            green.withAlphaComponent(dark ? 0.20 : 0.16).setFill()
            NSRect(x: x(run.lowerBound), y: plot.minY, width: CGFloat(run.count) * step, height: plot.height).fill()
        }
        drawAxis(plot, marks: [(0, "0%"), (0.5, "50%"), (1, "100%")], starts: bars.map(\.start))
        let gap: CGFloat = step > 8 ? 2 : 1.5
        for (index, bar) in bars.enumerated() {
            guard let percent = bar.percent else { continue }
            let height = max(2, plot.height * CGFloat(percent) / 100), width = max(1.5, step - gap)
            let lit = hovered.map { $0.chart == 1 && $0.bar == index } ?? false
            let base: NSColor = percent <= 10 ? .systemRed : .systemGreen
            (hovered?.chart == 1 && !lit ? base.withAlphaComponent(0.6) : base).setFill()
            drawBar(NSRect(x: x(index) + (step - width) / 2, y: plot.maxY - height, width: width, height: height))
        }
        for run in runs {
            let strip = NSRect(x: x(run.lowerBound), y: plot.maxY + 3, width: max(3, CGFloat(run.count) * step - 1), height: 3)
            NSColor.systemGreen.setFill(); NSBezierPath(roundedRect: strip, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
    /// Energy per bar, split into what came from the adapter and what came from the battery.
    private func drawPower(_ dirtyRect: NSRect) {
        guard chartVisibility[0], powerRect.intersects(dirtyRect) else { return }
        let r = powerRect, plot = powerPlot, summary = powerSummary, bars = summary.bars
        var detail = "Used \(energyText(summary.wattHours))  ·  \(energyText(summary.batteryWattHours)) from battery  ·  Avg \(wattsText(summary.average))  ·  Peak \(wattsText(summary.peak))"
        if let hovered, hovered.chart == 0, bars.indices.contains(hovered.bar) {
            let bar = bars[hovered.bar]
            detail = moment(bar.start, bar.end) + "  ·  " + (bar.seconds > 0 ? "\(energyText(bar.wattHours))  ·  Avg \(wattsText(bar.average))  ·  Min \(wattsText(bar.minimum))  ·  Max \(wattsText(bar.maximum))" : "no record")
        }
        chartHeading("Power Used", r, summary.isEmpty ? "" : detail)
        if summary.isEmpty {
            text("Recording starts now. The first bar appears within a minute.", NSRect(x: 26, y: plot.midY - 9, width: r.width - 28, height: 18), size: 11, color: muted, alignment: .center)
            return
        }
        let top = EnergyChart.niceCeiling(bars.map(\.wattHours).max() ?? 0)
        drawAxis(plot, marks: [(0, "0"), (0.5, energyText(top / 2)), (1, energyText(top))], starts: bars.map(\.start))
        let step = plot.width / CGFloat(bars.count), width = max(1.5, step - (step > 8 ? 2 : 1.5))
        for (index, bar) in bars.enumerated() where bar.seconds > 0 {
            let x = plot.minX + CGFloat(index) * step + (step - width) / 2
            let total = max(2, plot.height * CGFloat(bar.wattHours / top))
            let battery = bar.wattHours > 0 ? total * CGFloat(bar.batteryWattHours / bar.wattHours) : 0
            let dimmed = hovered?.chart == 0 && hovered?.bar != index
            (dimmed ? chartViolet.withAlphaComponent(0.6) : chartViolet).setFill()
            // A 2 pt gap between the two parts when both are visible.
            let adapterPart = total - battery - (battery >= 3 && total - battery >= 3 ? 2 : 0)
            if adapterPart >= 1 { drawBar(NSRect(x: x, y: plot.maxY - total, width: width, height: adapterPart)) }
            if battery >= 1 {
                (dimmed ? chartAmber.withAlphaComponent(0.6) : chartAmber).setFill()
                drawBar(NSRect(x: x, y: plot.maxY - battery, width: width, height: battery))
            }
        }
        let legendY = plot.maxY + 24
        chartViolet.setFill(); NSBezierPath(roundedRect: NSRect(x: r.maxX - 150, y: legendY + 3, width: 9, height: 9), xRadius: 2, yRadius: 2).fill()
        text("Adapter", NSRect(x: r.maxX - 137, y: legendY, width: 54, height: 14), size: 10, color: muted)
        chartAmber.setFill(); NSBezierPath(roundedRect: NSRect(x: r.maxX - 78, y: legendY + 3, width: 9, height: 9), xRadius: 2, yRadius: 2).fill()
        text("Battery", NSRect(x: r.maxX - 65, y: legendY, width: 54, height: 14), size: 10, color: muted)
        if let first = (previewPower ?? power.powerHistory.slots).first?.start, first > (bars.first?.start ?? first) {
            text("Recording since \(Self.dayFormat.string(from: first))", NSRect(x: 26, y: legendY, width: 220, height: 14), size: 10, color: muted)
        }
    }
    private func hoverTarget(_ point: NSPoint) -> (chart: Int, bar: Int)? {
        for (chart, plot, count) in [(0, powerPlot, powerSummary.bars.count), (1, batteryPlot, batterySummary.bars.count)] {
            guard chartVisibility[chart], count > 0, plot.insetBy(dx: 0, dy: -4).contains(point) else { continue }
            return (chart, min(count - 1, max(0, Int((point.x - plot.minX) / (plot.width / CGFloat(count))))))
        }
        return nil
    }
    func setHovered(_ target: (chart: Int, bar: Int)?) {
        guard target?.chart != hovered?.chart || target?.bar != hovered?.bar else { return }
        for chart in [hovered?.chart, target?.chart].compactMap({ $0 }) { setNeedsDisplay(chart == 0 ? powerRect : batteryRect) }
        hovered = target
    }
    override func mouseMoved(with event: NSEvent) { setHovered(hoverTarget(convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHovered(nil) }
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String { adapterTip }
    private var adapterTipTag: NSView.ToolTipTag?
    private var adapterTipRect = NSRect.zero
    private func updateAdapterTip() {
        let rect = adapterRect
        guard rect != adapterTipRect else { return }
        if let adapterTipTag { removeToolTip(adapterTipTag) }
        adapterTipRect = rect
        adapterTipTag = addToolTip(rect, owner: self, userData: nil)
    }
    private func drawCachedFlow(_ current: EnergyFlow) {
        let parts = breakdown
        let icons = Set(parts.entries.compactMap { entry -> String? in
            if case .app(_, let path?, _) = entry.kind, processes.icons[path] != nil { return path }; return nil
        })
        if cachedFlow != current || cachedBreakdown != parts || cachedIcons != icons || cachedFlowSize != flowRect.size || cachedFlowDark != dark || cachedFlowImage == nil {
            let scale = window?.backingScaleFactor ?? 2
            if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(flowRect.width * scale)), pixelsHigh: Int(ceil(flowRect.height * scale)), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                rep.size = flowRect.size
                if let context = NSGraphicsContext(bitmapImageRep: rep) {
                    NSGraphicsContext.saveGraphicsState()
                    context.cgContext.clear(NSRect(origin: .zero, size: flowRect.size))
                    context.cgContext.translateBy(x: -flowRect.minX, y: flowRect.height + flowRect.minY)
                    context.cgContext.scaleBy(x: 1, y: -1)
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
                    renderingFlowCache = true; drawFlow(current); renderingFlowCache = false
                    NSGraphicsContext.restoreGraphicsState()
                    let image = NSImage(size: flowRect.size); image.addRepresentation(rep)
                    cachedFlowImage = image; cachedFlow = current; cachedBreakdown = parts; cachedIcons = icons; cachedFlowSize = flowRect.size; cachedFlowDark = dark
                }
            }
        }
        cachedFlowImage?.draw(in: flowRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if motionTimer != nil { drawMotion(flowLayout(current, top: flowRect.minY).ribbons) }
    }
    // MARK: Power flow (a proportional Sankey, laid out like AlDente's)

    private struct FlowNode {
        let rect: NSRect; let symbol: String; let tint: NSColor; let caption: String?
        /// Right-hand pills: a name and its watts beside the icon; an app's own icon when loaded.
        var title: String? = nil
        var detail: String? = nil
        var iconPath: String? = nil
    }
    private struct FlowRibbon {
        let start: NSPoint, end: NSPoint, width: CGFloat, from: NSColor, to: NSColor, value: Double?
        var labelAt: CGFloat = 0.5
        /// Ribbons into a pill carry no label: the pill states its watts.
        var labeled = true
        var live: Bool { (value ?? 0) > 0.05 }
        func point(_ t: CGFloat) -> NSPoint {
            let u = 1 - t, mid = (start.x + end.x) / 2
            return NSPoint(x: u*u*u*start.x + 3*u*u*t*mid + 3*u*t*t*mid + t*t*t*end.x,
                           y: u*u*u*start.y + 3*u*u*t*start.y + 3*u*t*t*end.y + t*t*t*end.y)
        }
    }
    private struct FlowLayout { let nodes: [FlowNode]; let ribbons: [FlowRibbon]; let height: CGFloat }
    /// AlDente's layout. Sources on the left, the Mac in the middle, where power goes on the right;
    /// every node is exactly as tall as the ribbons meeting it, so each wave runs cleanly into its node.
    /// - Charging: adapter → battery (above the Mac) and → Mac.
    /// - Discharging on the cable: adapter and battery stacked on the left, both merging into the Mac.
    /// - One source only: that source → Mac; an idle battery is not drawn.
    /// Out of the Mac: the top foreground app, Other apps, Background, then "Display & system", which is
    /// system power (`sensor.PSTR`) app CPU energy does not account for. Nodes and pills have fixed sizes
    /// and places, so the diagram never resizes: the ribbons alone show the shares, scaled so the largest
    /// flow fills its node. Before 1 Nov everything was sized in points per watt and the page jumped.
    private func flowLayout(_ f: EnergyFlow, top: CGFloat) -> FlowLayout {
        let minX: CGFloat = 14, width = bounds.width - 28, maxX = minX + width
        let outs = breakdown.entries
        let adapter = max(0, f.adapter ?? 0), charging = f.batteryIn ?? 0, discharging = f.batteryOut ?? 0
        // The pack's gauge reads a few tens of mA either way while macOS holds the charge (0.38 W seen at a
        // 70% hold with the adapter carrying everything). Below ~50 mA — the dead band PowerStore uses
        // for "charging" and "draining" — the battery is idle, not a source or a sink.
        let idle = 0.6
        let hasAdapter = adapter > 0.05, isCharging = hasAdapter && charging > idle, isDischarging = discharging > idle
        let toMac = hasAdapter ? max(0, adapter - (isCharging ? charging : 0)) : 0
        let macIn = toMac + (isDischarging ? discharging : 0)
        let outTotal = outs.reduce(0) { $0 + $1.watts }
        let nodeHeight: CGFloat = 76, smallNode: CGFloat = 40, stack: CGFloat = 14
        let k = nodeHeight / CGFloat(max(1, adapter, macIn, outTotal))
        func thick(_ v: Double) -> CGFloat { v > 0.05 ? max(1.5, CGFloat(v) * k) : 0 }
        let nodeWidth: CGFloat = 44, gap: CGFloat = 6
        let pillWidth = min(180, max(140, (width * 0.3).rounded())), pillHeight: CGFloat = 44, pillGap: CGFloat = 5
        let hubX = (minX + width * 0.36).rounded(), outX = maxX - pillWidth
        let showAdapter = hasAdapter || (!isDischarging && f.adapter != nil && power.snapshot.pluggedIn != false)
        let showSourceBattery = isDischarging || !showAdapter
        let height = Self.flowHeight, cy = top + height / 2
        var nodes: [FlowNode] = [], ribbons: [FlowRibbon] = []
        let centre = NSRect(x: minX, y: cy - nodeHeight / 2, width: nodeWidth, height: nodeHeight)
        var adapterRect: NSRect?, batterySource: NSRect?
        if showAdapter {
            adapterRect = centre
            nodes.append(FlowNode(rect: centre, symbol: "powerplug.fill", tint: foreground,
                                  caption: f.adapter.map { $0 >= 10 ? String(format: "%.0f W", $0) : String(format: "%.1f W", $0) } ?? "—"))
        }
        if showSourceBattery {
            let r = showAdapter ? NSRect(x: minX, y: centre.maxY + stack, width: nodeWidth, height: smallNode) : centre
            batterySource = r
            nodes.append(FlowNode(rect: r, symbol: batterySymbol(f.charge), tint: amber, caption: nil))
        }
        // Middle column: the battery above the Mac while it charges.
        let mac = NSRect(x: hubX, y: cy - nodeHeight / 2, width: nodeWidth, height: nodeHeight)
        var batterySink: NSRect?
        if isCharging {
            let r = NSRect(x: hubX, y: mac.minY - stack - smallNode, width: nodeWidth, height: smallNode); batterySink = r
            nodes.append(FlowNode(rect: r, symbol: batterySymbol(f.charge), tint: green, caption: nil))
        }
        nodes.append(FlowNode(rect: mac, symbol: "laptopcomputer", tint: blue,
                              caption: f.system.map { $0 >= 10 ? String(format: "%.1f W", $0) : String(format: "%.2f W", $0) }))
        // Right column: fixed pills, centred.
        let right = CGFloat(outs.count) * pillHeight + pillGap * CGFloat(max(0, outs.count - 1))
        var pills: [NSRect] = [], py = cy - right / 2
        for entry in outs {
            let r = NSRect(x: outX, y: py, width: pillWidth, height: pillHeight); pills.append(r); py += pillHeight + pillGap
            let look = style(entry)
            nodes.append(FlowNode(rect: r, symbol: look.symbol, tint: look.tint, caption: nil,
                                  title: entry.title, detail: Self.flowWatts(entry.watts), iconPath: look.iconPath))
        }
        // Ribbons: each leaves its node stacked edge to edge and arrives the same way.
        var macInY = mac.midY - thick(macIn) / 2
        if let a = adapterRect {
            var outY = a.midY - thick(adapter) / 2
            if isCharging, let b = batterySink {
                let t = thick(charging)
                ribbons.append(FlowRibbon(start: NSPoint(x: a.maxX + gap, y: outY + t / 2), end: NSPoint(x: b.minX - gap, y: b.midY),
                                          width: t, from: green, to: amber, value: charging))
                outY += t
            }
            let t = thick(toMac)
            ribbons.append(FlowRibbon(start: NSPoint(x: a.maxX + gap, y: outY + t / 2), end: NSPoint(x: mac.minX - gap, y: macInY + t / 2),
                                      width: max(t, 1), from: green, to: blue, value: hasAdapter ? toMac : nil))
            macInY += t
        }
        if let b = batterySource {
            let t = thick(discharging)
            ribbons.append(FlowRibbon(start: NSPoint(x: b.maxX + gap, y: b.midY), end: NSPoint(x: mac.minX - gap, y: macInY + t / 2),
                                      width: max(t, 1), from: amber, to: blue, value: f.batteryOut))
        }
        let outThick = outs.map { thick($0.watts) }
        var outY = mac.midY - outThick.reduce(0, +) / 2
        for ((entry, t), pill) in zip(zip(outs, outThick), pills) {
            ribbons.append(FlowRibbon(start: NSPoint(x: mac.maxX + gap, y: outY + t / 2), end: NSPoint(x: pill.minX - gap, y: pill.midY),
                                      width: max(t, 1), from: blue, to: style(entry).tint, value: entry.watts, labeled: false))
            outY += t
        }
        return FlowLayout(nodes: nodes, ribbons: ribbons, height: height)
    }
    private func style(_ entry: PowerBreakdown.Entry) -> (symbol: String, tint: NSColor, iconPath: String?) {
        switch entry.kind {
        case .app(_, let path, let symbol): (symbol, cyan, path)
        case .otherApps: ("square.grid.2x2.fill", cyan, nil)
        case .background: ("gearshape.2.fill", slate, nil)
        case .restOfMac: ("display", NSColor(red: 0.52, green: 0.58, blue: 0.78, alpha: 1), nil)
        case .system: ("cpu", violet, nil)
        }
    }
    private func batterySymbol(_ charge: Double?) -> String {
        let c = charge ?? 100
        return "battery.\(c >= 88 ? 100 : c >= 63 ? 75 : c >= 38 ? 50 : c >= 13 ? 25 : 0)percent"
    }
    private static func flowWatts(_ value: Double) -> String {
        value >= 10 ? String(format: "%.1f W", value) : String(format: "%.2f W", value)
    }
    private func drawFlow(_ current: EnergyFlow) {
        let layout = flowLayout(current, top: flowRect.minY)
        drawRibbons(layout.ribbons)
        for node in layout.nodes {
            let r = node.rect, radius = min(10, r.height / 2)
            let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
            NSColor(calibratedWhite: dark ? 0.16 : 0.97, alpha: 0.92).setFill(); path.fill()
            hairline.setStroke(); path.lineWidth = 1; path.stroke()
            if let title = node.title {
                let icon = NSRect(x: r.minX + 9, y: r.midY - 8, width: 16, height: 16)
                if let iconPath = node.iconPath, let image = processes.icons[iconPath] {
                    image.draw(in: icon, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                } else { symbol(node.symbol, in: icon.insetBy(dx: 1, dy: 1), color: node.tint) }
                text(title, NSRect(x: r.minX + 31, y: r.midY - 14.5, width: r.width - 36, height: 15), size: 11, weight: .semibold)
                text(node.detail ?? "", NSRect(x: r.minX + 31, y: r.midY + 0.5, width: r.width - 36, height: 14), size: 10.5, weight: .medium, color: muted, digits: true)
                continue
            }
            let small = r.height < 30 || node.symbol == "cpu" || node.symbol == "ellipsis"
            let icon: CGFloat = small ? 14 : 17
            let iconY = node.caption == nil ? r.midY - icon / 2 : r.midY - icon / 2 - 8
            symbol(node.symbol, in: NSRect(x: r.midX - icon / 2 - 4, y: iconY, width: icon + 8, height: icon), color: node.tint)
            if let caption = node.caption {
                text(caption, NSRect(x: r.minX, y: iconY + icon + 3, width: r.width, height: 15), size: 10.5, weight: .medium, color: muted, alignment: .center, digits: true)
            }
        }
        // Labels sit on their ribbons; one that would overlap an earlier label moves clear of it.
        var placed: [NSRect] = []
        for ribbon in layout.ribbons where ribbon.live && ribbon.labeled {
            let p = ribbon.point(ribbon.labelAt)
            // A thin ribbon carries its label just under the line rather than across a neighbour.
            var rect = NSRect(x: p.x - 36, y: ribbon.width < 12 ? p.y + ribbon.width / 2 + 1 : p.y - 8.5, width: 72, height: 17)
            for other in placed where other.intersects(rect) { rect.origin.y = other.maxY + 1 }
            placed.append(rect)
            text(Self.flowWatts(ribbon.value ?? 0), rect, size: 12.5, weight: .bold, color: dark ? .white : foreground, alignment: .center, digits: true)
        }
    }
    private func ribbonPath(_ r: FlowRibbon) -> CGPath {
        let path = CGMutablePath(), mid = (r.start.x + r.end.x) / 2, half = r.width / 2
        path.move(to: NSPoint(x: r.start.x, y: r.start.y - half))
        path.addCurve(to: NSPoint(x: r.end.x, y: r.end.y - half), control1: NSPoint(x: mid, y: r.start.y - half), control2: NSPoint(x: mid, y: r.end.y - half))
        path.addLine(to: NSPoint(x: r.end.x, y: r.end.y + half))
        path.addCurve(to: NSPoint(x: r.start.x, y: r.start.y + half), control1: NSPoint(x: mid, y: r.end.y + half), control2: NSPoint(x: mid, y: r.start.y + half))
        path.closeSubpath(); return path
    }
    private func drawRibbons(_ ribbons: [FlowRibbon]) {
        guard let context = NSGraphicsContext.current?.cgContext, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
        for r in ribbons {
            let path = ribbonPath(r)
            let alpha: CGFloat = r.value == nil ? 0.10 : (dark ? 0.46 : 0.34)
            context.saveGState(); context.addPath(path); context.clip()
            let colors = [r.from.withAlphaComponent(alpha).cgColor, r.to.withAlphaComponent(alpha).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: r.start, end: r.end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            context.restoreGState()
            context.addPath(path)
            context.setStrokeColor(r.to.withAlphaComponent(r.value == nil ? 0.12 : 0.40).cgColor)
            context.setLineWidth(0.6); context.strokePath()
        }
    }
    private func drawMotion(_ ribbons: [FlowRibbon]) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let time = ProcessInfo.processInfo.systemUptime / 1.8
        for (index, r) in ribbons.enumerated() where r.live {
            for offset in [0.0, 0.5] {
                let p = r.point(CGFloat((time + Double(index) * 0.13 + offset).truncatingRemainder(dividingBy: 1)))
                context.setFillColor(r.to.withAlphaComponent(0.9).cgColor)
                context.fillEllipse(in: NSRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6))
            }
        }
    }
    // MARK: Apps

    private var appsEmptyText: String {
        if let notice = processes.notice { return notice }
        if processes.ranked.isEmpty { return processes.loading ? "Measuring App Energy…" : processes.emptyMessage }
        return "No Apps Using Significant Energy"
    }
    private func drawApps(_ dirtyRect: NSRect) {
        let r = appsRect; guard r.intersects(dirtyRect) else { return }
        card(r, radius: 20)
        text("Apps Using Significant Energy", NSRect(x: r.minX + 16, y: r.minY + 13, width: r.width - 120, height: 19), size: 13, weight: .semibold)
        text("CPU energy", NSRect(x: r.maxX - 110, y: r.minY + 15, width: 94, height: 15), size: 10, color: muted, alignment: .right)
        let layout = appsLayout
        if layout.rows.isEmpty {
            text(appsEmptyText, NSRect(x: r.minX + 18, y: r.minY + 90, width: r.width - 36, height: 20), size: 12, color: muted, alignment: .center)
        }
        for item in layout.rows {
            let row = item.row, y = item.y, presentation = item.row.consumer.presentation, indent = item.indent
            guard NSRect(x: 12, y: y, width: r.width, height: item.height).intersects(dirtyRect) else { continue }
            let hasSubtitle = presentation.subtitle != nil, titleY = y + (hasSubtitle ? 1 : 8)
            if let path = presentation.iconBundlePath, let icon = processes.icons[path] {
                icon.draw(in: NSRect(x: 26 + indent, y: y + 8, width: 20, height: 20), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else { symbol(presentation.symbol, in: NSRect(x: 28 + indent, y: y + 10, width: 16, height: 16), color: muted) }
            text(presentation.title, NSRect(x: 54 + indent, y: titleY, width: bounds.width - 196 - indent, height: 19), size: 12, weight: .medium)
            if let subtitle = presentation.subtitle { text(subtitle, NSRect(x: 54 + indent, y: y + 19, width: bounds.width - 196 - indent, height: 14), size: 9.5, color: muted) }
            if ProcessQuitArming.shared.isArmed(row.id) {
                text("quitting…", NSRect(x: bounds.width - 143, y: y + 9, width: 93, height: 17), size: 10, weight: .medium, color: .systemOrange, alignment: .right)
            } else {
                // An app at the heavy threshold stands out.
                let heavy = item.indent == 0 && row.value >= PowerBreakdown.heavyWatts
                text((row.missingCount > 0 ? "≥ " : "") + ProcessPanelKind.power.formatted(row.value), NSRect(x: bounds.width - 143, y: y + 8, width: 93, height: 19),
                     size: 11, weight: heavy ? .bold : .regular, color: heavy ? foreground : muted, alignment: .right, digits: true)
            }
        }
        let y = layout.backgroundY
        symbol("gearshape.2.fill", in: NSRect(x: 28, y: y + 10, width: 16, height: 15), color: slate)
        text(PowerBreakdown.backgroundTitle, NSRect(x: 54, y: y + 8, width: bounds.width - 196, height: 19), size: 12, weight: .medium)
        text(ProcessPanelKind.power.formatted(insight.backgroundWatts), NSRect(x: bounds.width - 143, y: y + 8, width: 93, height: 19), size: 11, color: muted, alignment: .right, digits: true)
        text(processes.notice ?? "CPU energy estimate; excludes GPU and display · updates every 5 s", NSRect(x: 28, y: r.maxY - 23, width: r.width - 190, height: 15), size: 9.5, color: processes.notice == nil ? muted : blue)
    }
    func updateLayers() { setMotionActive(motionActive); updateAccessibility(); updateAdapterTip(); needsDisplay = true }
    func setMotionActive(_ active: Bool) {
        motionActive = active
        let running = active && enabled && showFlow && !reducedMotion && flow.hasLiveFlow
        if running && motionTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { guard let self else { return }; self.setNeedsDisplay(self.flowRect) }
            }
            timer.tolerance = 1.0 / 240; motionTimer = timer; RunLoop.main.add(timer, forMode: .common)
        } else if !running { motionTimer?.invalidate(); motionTimer = nil }
    }
    func removeAnimations() { motionTimer?.invalidate(); motionTimer = nil }
    private lazy var quitButtons = ProcessQuitButtons(processes: processes, tint: muted)
    private func layoutQuitButtons() {
        quitButtons.layout(in: self, rows: (enabled ? processRows : []).map { item in
            (item.row, NSRect(x: bounds.width - 44, y: item.y + 9, width: 18, height: 18))
        })
    }
    private func updateAccessibility() {
        layoutQuitButtons()
        let f = flow
        var rows: [(String, NSRect)] = [("Battery \(f.charge.map { String(format: "%.0f percent", $0) } ?? "unavailable"). \(controlStatus). \(issue ?? "")", batteryBar.insetBy(dx: 0, dy: -6))]
        if showFlow {
            let parts = breakdown.entries.map { "\($0.title) \(EnergyFlow.watts($0.watts))" }.joined(separator: ", ")
            rows.append(("Power flow. Adapter \(EnergyFlow.watts(f.adapter)): \(EnergyFlow.watts(f.batteryIn)) into the battery. Battery out \(EnergyFlow.watts(f.batteryOut)). Mac system \(EnergyFlow.watts(f.system)). Where it goes: \(parts).", flowRect))
        }
        rows.append((adapter == nil ? "On battery, no adapter connected." : adapterTip, adapterRect))
        if chartVisibility[1] {
            let summary = batterySummary
            rows.append(("Battery level, \(historyRange.title): charged \(summary.charged) percent, drained \(summary.drained) percent, on power \(durationText(summary.onPowerSeconds)). Hover a bar for its time and level.", batteryRect))
        }
        if chartVisibility[0] {
            let summary = powerSummary
            rows.append(("Power used, \(historyRange.title): \(energyText(summary.wattHours)), \(energyText(summary.batteryWattHours)) from the battery, average \(wattsText(summary.average)), peak \(wattsText(summary.peak)). Hover a bar for its average, minimum and maximum.", powerRect))
        }
        for item in processRows {
            let row = item.row, presentation = item.row.consumer.presentation
            rows.append(("\(presentation.title), \(presentation.subtitle ?? "application"): \(row.missingCount > 0 ? "at least " : "")\(ProcessPanelKind.power.formatted(row.value)) CPU energy estimate, \(row.consumer.processCount) processes. \(presentation.explanation)", NSRect(x: 24, y: item.y, width: bounds.width - 48, height: item.height)))
        }
        accessibilityRows = rows.map { label, rect in
            let element = EnergyAccessibleText(); element.owner = self
            element.setAccessibilityRole(.staticText); element.setAccessibilityLabel(label)
            element.setAccessibilityFrameInParentSpace(rect)
            return element
        }
        setAccessibilityChildren((accessibilityRows as [Any]) + NSAccessibility.unignoredChildren(from: subviews.filter { !$0.isHidden }))
        setAccessibilityHelp("Power values are separate sensor observations, not wall-meter or per-component totals. Difference = adapter − system − signed battery flow. Process power includes CPU energy only, so the app figures are app CPU energy; “Display & system” is the rest of the system figure (display, GPU, memory, and macOS processes MenuSprite cannot read). The saved MenuSprite charge target is not an active system limit while control is off.")
    }
}

private final class EnergyAccessibleText: NSAccessibilityElement {
    weak var owner: NSView?
    override func accessibilityParent() -> Any? { owner }
}
