import AppKit
import SwiftUI
import PowerControl

/// Top-level sections of the unified Power & Hardware page.
enum PowerSection: String, CaseIterable, Identifiable {
    case battery = "Battery & Charge"
    case awake = "Keep Awake"
    case fans = "Fans"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .battery: "battery.100percent.bolt"
        case .awake: "cup.and.saucer"
        case .fans: "fan"
        }
    }
}

/// Unified Power & Hardware page: Battery & Charge, Keep Awake (with icon/tint & automation), and
/// live Fan controls. Also hosts the compact single-form Controls view inside the Battery & Power board.
struct PowerView: View {
    @ObservedObject var store: PowerStore
    /// Set when this page sits inside the Battery & Power board, whose own options then join it.
    var board: EnergyBoardOptions?
    @State private var section: PowerSection
    /// The limit while its slider is being dragged; applied on release.
    @State private var limitDraft: Double?
    @State private var draggingLimit = false
    @State private var hasFans = !BatteryHardware().fans().isEmpty
    @State private var lowPowerTick = false
    @State private var shortcutTaken = false
    @State private var pointerAllowed = PointerNudge.allowed
    @State private var iconRevision = 0

    init(store: PowerStore, board: EnergyBoardOptions? = nil, initialSection: PowerSection = .battery) {
        self.store = store
        self.board = board
        _section = State(initialValue: initialSection)
    }

    var body: some View {
        Group {
            if let board {
                embeddedForm(board).scrollContentBackground(.hidden)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Picker("Section", selection: $section) {
                            ForEach(PowerSection.allCases) { item in
                                Label(item.rawValue, systemImage: item.symbol).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityIdentifier("power-section-picker")
                        Spacer()
                        Button { store.refresh() } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .controlSize(.small)
                        .keyboardShortcut("r", modifiers: .command)
                        .accessibilityIdentifier("power-refresh")
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    Divider()
                    sectionForm
                }
                .frame(minWidth: 680, minHeight: 500)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .onAppear {
            hasFans = !BatteryHardware().fans().isEmpty
            pointerAllowed = PointerNudge.allowed
            if board != nil { store.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPowerTick.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            pointerAllowed = PointerNudge.allowed
        }
        .onReceive(NotificationCenter.default.publisher(for: MenuBarIconChoice.changed)) { _ in
            iconRevision += 1
        }
    }

    @ViewBuilder private var sectionForm: some View {
        switch section {
        case .battery:
            Form {
                if store.helperState != .on || store.helperOutdated { Section { turnOn } }
                noticeSection
                externalSection
                status
                if store.usesSystemLimit { systemLimit } else if store.snapshot.chargeSupported { bandLimit } else {
                    Section("Charge limit") { Label(store.chargeUnsupportedReason, systemImage: "info.circle").foregroundStyle(.secondary) }
                }
                chargeNow
                lowPowerSection
                if store.helperInstalled || store.helperState == .needsApproval { helper }
            }
            .formStyle(.grouped)
        case .awake:
            Form {
                noticeSection
                externalSection
                awake
                rules
                lid
                if store.helperState != .on || store.helperOutdated { Section { turnOn } }
            }
            .formStyle(.grouped)
        case .fans:
            Form {
                if store.helperState != .on || store.helperOutdated { Section { turnOn } }
                noticeSection
                externalSection
                fansSection
                if store.helperInstalled || store.helperState == .needsApproval { helper }
            }
            .formStyle(.grouped)
        }
    }

    private func embeddedForm(_ board: EnergyBoardOptions) -> some View {
        Form {
            if store.helperState != .on || store.helperOutdated { Section { turnOn } }
            noticeSection
            externalSection
            status
            if store.usesSystemLimit { systemLimit } else if store.snapshot.chargeSupported { bandLimit } else {
                Section("Charge limit") { Label(store.chargeUnsupportedReason, systemImage: "info.circle").foregroundStyle(.secondary) }
            }
            chargeNow
            lowPowerSection
            fansSection
            awake
            rules
            lid
            if store.helperInstalled || store.helperState == .needsApproval { helper }
            boardSection(board)
        }
        .formStyle(.grouped)
    }

    /// Settings another app left on, usually one that was deleted while they were active. Each row says
    /// what is stuck and clears it on a click; nothing here runs by itself.
    @ViewBuilder private var externalSection: some View {
        let external = store.external
        if external.any {
            Section {
                if external.sleepDisabled {
                    externalRow(
                        "System sleep is switched off",
                        detail: store.runningSleepDisabler.map { "\($0) is running and may be holding it. Turn it off there first, or turn sleep back on here." }
                            ?? "The Mac cannot sleep, even with the lid closed. No other sleep app is running, so it was most likely left by one that was removed."
                            + (store.helperInstalled ? "" : " macOS asks for an administrator password."),
                        action: store.lidClosed && store.awake ? "Reset & take over" : "Turn sleep back on",
                        id: "power-external-sleep") { store.resetExternalSleepDisable() }
                }
                if external.chargingBlocked {
                    externalRow(
                        "Charging is switched off in the firmware",
                        detail: "The charger is connected and the battery is below any limit, but charging (or the charger itself) is turned off by a setting MenuSprite and macOS did not make. Battery apps such as AlDente or batt leave this behind when removed while a limit was on."
                            + (store.helperInstalled ? "" : " Needs power controls on."),
                        action: "Let it charge",
                        id: "power-external-charging") { store.allowChargingAgain() }
                }
                if external.fansForced {
                    externalRow(
                        "Fans are held at a fixed speed",
                        detail: "A fan is in manual mode that MenuSprite did not set, so macOS no longer speeds it up or down with the heat. Fan apps such as Macs Fan Control or TG Pro leave this behind when removed."
                            + (store.helperInstalled ? "" : " Needs power controls on."),
                        action: "Give fans back to macOS",
                        id: "power-external-fans") { store.releaseForcedFans() }
                }
            } header: {
                titled("Left on by another app", tip: "Power settings that are on although MenuSprite did not set them. They outlive the app that set them, and macOS has no switch for them. MenuSprite changes them only when you click.")
            }
        }
    }
    private func externalRow(_ title: String, detail: String, action: String, id: String, perform: @escaping () -> Void) -> some View {
        LabeledContent {
            Button(action, action: perform)
                .disabled(store.busy)
                .accessibilityIdentifier(id)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var noticeSection: some View {
        if let notice = store.notice {
            Section {
                HStack(alignment: .top, spacing: 8) {
                    Label(notice, systemImage: "exclamationmark.circle").foregroundStyle(.orange).textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button { store.notice = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Dismiss message").accessibilityLabel("Dismiss message")
                }
            }
        }
    }

    private var lowPowerSection: some View {
        let _ = lowPowerTick
        return Section {
            switchRow("Low Power Mode",
                      "Reduces energy use to extend battery life. Switched through MenuSprite’s power helper.",
                      subtitle: store.helperInstalled ? nil : "Needs power controls on.",
                      isOn: Binding(get: { store.lowPowerEnabled }, set: { _ in store.toggleLowPower() }),
                      disabled: !store.helperInstalled)
        } header: { Text("Performance") }
    }

    private var fansSection: some View {
        Section {
            if hasFans || PowerStore.offline {
                FanControlView(power: store)
                    .padding(.vertical, 4)
            } else {
                LabeledContent("Fans") {
                    Text("This Mac has no fans.").foregroundStyle(.secondary)
                }
            }
        } header: {
            titled("Fans", tip: "Controls each fan as a percentage of its maximum speed. macOS automatically regains control on quit, sleep, missed heartbeat, or critical heat.")
        }
    }
    private func boardSection(_ board: EnergyBoardOptions) -> some View {
        BoardOptionsSection(options: board) { store.refreshBatteryStatus() }
    }

    // MARK: Battery

    private var status: some View {
        Section {
            HStack(alignment:.firstTextBaseline,spacing:12) {
                Text(store.snapshot.percent.map { "\($0)%" } ?? "—")
                    .font(.system(size:34,weight:.bold,design:.rounded)).monospacedDigit()
                VStack(alignment:.leading,spacing:2) {
                    Text(store.flowDescription).foregroundStyle(.secondary)
                    if store.runningOnBatteryByChoice {
                        Text("MenuSprite is holding the adapter off").font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
                Text(modeLabel).fontWeight(.semibold).multilineTextAlignment(.trailing)
            }
            BatteryGauge(percent: store.snapshot.percent,
                         target: store.usesSystemLimit ? store.activeCeiling : store.snapshot.controlCeiling,
                         limit: store.usesSystemLimit ? (store.saverEnabled ? store.band.upper : nil)
                            : (store.snapshot.chargeSupported ? store.band.upper : nil),
                         chargingNow: (store.snapshot.chargeCurrent ?? 0) > 0,
                         onBattery: store.snapshot.adapterEnabled == false || store.isDraining,
                         setLimit: store.usesSystemLimit && store.canSetLimit ? { store.setLimit($0) } : nil,
                         minLimit: store.helperInstalled ? 21 : 80,
                         step: store.helperInstalled ? 1 : 5)
                .padding(.vertical,4)
        } header: { titled("Battery",tip:store.snapshot.capability) }
    }

    private static func snapSystemStep(_ value: Int) -> Int {
        min(100, max(80, Int((Double(value) / 5.0).rounded()) * 5))
    }

    private var dischargeTarget: Int {
        store.usesSystemLimit && !store.helperInstalled ? Self.snapSystemStep(store.band.upper) : store.band.upper
    }

    private func commitLimit(_ value: Int) {
        let target = store.helperInstalled ? min(100, max(21, value)) : Self.snapSystemStep(value)
        limitDraft = nil
        store.setLimit(target)
    }

    /// macOS's own charge limit: held by macOS through sleep and restarts, set to any level.
    private var systemLimit: some View {
        let helperOn = store.helperInstalled
        let sliderRange: ClosedRange<Double> = helperOn ? 21...100 : 80...100
        let sliderStep: Double = helperOn ? 1 : 5
        let baseLimit = helperOn ? store.band.upper : Self.snapSystemStep(store.band.upper)
        let displayedLimit = Int(limitDraft ?? Double(baseLimit))
        return Section {
            switchRow("Limit charging","macOS holds the limit through sleep and restarts, even with MenuSprite quit. Above it, the Mac holds its current level on power until you press Discharge. You can also drag the line on the bar.",
                      isOn: Binding(get: { store.saverEnabled }, set: { on in
                          if on && !helperOn && ![80, 85, 90, 95, 100].contains(store.band.upper) {
                              store.setLimit(Self.snapSystemStep(store.band.upper))
                          } else {
                              store.setSaver(on)
                          }
                      }), disabled: !store.canSetLimit)
            LabeledContent {
                HStack(spacing:10) {
                    Slider(value: Binding(get: { limitDraft ?? Double(baseLimit) },
                                          set: { newValue in
                                              let rounded = helperOn ? newValue.rounded() : Double(Self.snapSystemStep(Int(newValue.rounded())))
                                              if draggingLimit { limitDraft = rounded } else { commitLimit(Int(rounded)) }
                                          }),
                           in: sliderRange, step: sliderStep) { editing in
                        draggingLimit = editing
                        if !editing, let draft = limitDraft { commitLimit(Int(draft)) }
                    }.frame(width:220)
                    Text("\(displayedLimit)%").monospacedDigit().frame(width:42,alignment:.trailing)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Limit")
                    if !helperOn {
                        Text(store.saverEnabled && store.band.upper < 80
                             ? "Your saved \(store.band.upper)% limit needs power controls on, or pick 80–100%."
                             : "macOS supports 80–100% in 5% steps without power controls.")
                            .font(.caption)
                            .foregroundStyle(store.saverEnabled && store.band.upper < 80 ? .orange : .secondary)
                    }
                }
            }.disabled(!store.canSetLimit)
            LabeledContent {
                Picker("Sailing", selection: Binding(get: { store.sailingBand }, set: { store.setSailing($0) })) {
                    ForEach(Sailing.choices, id: \.self) { choice in
                        Text(choice == 0 ? "Off" : "\(choice)% · charge below \(max(0, displayedLimit - choice))%").tag(choice)
                    }
                }.labelsHidden().fixedSize().disabled(!store.canSetLimit || !helperOn)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    named("Sailing","Once the battery reaches the limit, it drifts down this far before charging starts again, instead of topping up every few minutes.")
                        .foregroundStyle(helperOn ? .primary : .secondary)
                    if !helperOn {
                        Text("Needs power controls on.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            switchRow("MagSafe light","Green with the cable in, even when heavy work borrows from the battery. Amber while charging. Blinks only for Discharge or below your sailing range. Needs power controls on.",
                      subtitle: helperOn ? nil : "Needs power controls on.",
                      isOn: Binding(get: { store.ledControl }, set: { store.setLEDControl($0) }), disabled: !helperOn)
        } header: { Text("Charge limit") } footer: { conflict }
    }

    /// The band, shown only when the firmware can actually hold one.
    private var bandLimit: some View {
        Section {
            LabeledSlider(title:"Charge limit", value:$store.band.upper, range:21...100)
            LabeledSlider(title:"Resume charging below", value:$store.band.lower, range:20...99)
            LabeledContent("") {
                Button("Apply charge limit") { store.battery(.maintain) }
                    .disabled(!store.canControlBattery || !store.band.valid)
            }
        } header: { Text("Charge limit") } footer: {
            if !store.band.valid { Text("Resume level must be below the charge limit.").foregroundStyle(.orange) } else { conflict }
        }
        .onChange(of:store.band) { _,_ in store.settingsChanged() }
    }

    @ViewBuilder private var conflict: some View {
        if let conflict = store.batteryConflict {
            Label("\(conflict) is running. Turn off its charge control and quit it.",systemImage:"exclamationmark.circle").foregroundStyle(.orange)
        }
    }

    /// One-off actions; each ends by itself and the limit takes over again.
    private var chargeNow: some View {
        let target = dischargeTarget
        let canSystemDischarge = store.canSetLimit && store.snapshot.pluggedIn == true && !store.topUpActive
            && target < 100 && (store.snapshot.percent ?? 0) > target
        return Section {
            LabeledContent {
                if store.usesSystemLimit {
                    Button(store.topUpActive ? "Stop" : "Top up") { store.toggleTopUp() }
                        .disabled(!store.canSetLimit || (!store.topUpActive && store.snapshot.pluggedIn != true))
                } else {
                    Button("Top up") { store.battery(.topUp) }.disabled(!store.canControlBattery || !store.band.valid)
                }
            } label: { named("Top up to 100%","Charges to 100% once. Your limit returns when you unplug.") }
            LabeledContent {
                if store.usesSystemLimit {
                    Button(store.dischargeActive ? "Stop" : "Discharge") {
                        if !store.dischargeActive && !store.helperInstalled && store.band.upper != target {
                            store.setLimit(target)
                        }
                        store.toggleDischarge()
                    }
                    .disabled(!store.canSetLimit || !(store.dischargeActive || canSystemDischarge))
                } else {
                    Button(store.snapshot.mode == .discharge ? "Discharging…" : "Discharge") { store.runOnBattery() }
                        .disabled(!store.canDischarge || !store.band.valid || store.snapshot.mode == .discharge
                                  || (store.snapshot.percent ?? 0) <= store.band.upper)
                }
            } label: { named("Discharge to \(target)%","Runs the Mac from the battery with the cable connected until it reaches your limit, with no artificial workload. Stops on unplug, sleep, quit, lost connection or critical heat.") }
            if store.snapshot.mode != .off || store.snapshot.recoveryPending {
                LabeledContent("MenuSprite is controlling the adapter") {
                    Button("Charge normally") { store.stopBattery() }
                }
            }
        } header: { Text("Charge now") } footer: {
            if let reason = store.dischargeReason, reason != store.helperReason, !store.usesSystemLimit {
                Text(reason).foregroundStyle(.orange)
            } else if store.snapshot.pluggedIn != true {
                Text("Connect the power adapter to top up or discharge.").foregroundStyle(.secondary)
            } else if !store.dischargeActive, let percent = store.snapshot.percent, percent <= target {
                Text("Battery is already at or below \(target)%.").foregroundStyle(.secondary)
            }
        }
    }

    private var modeLabel: String {
        if store.usesSystemLimit && store.snapshot.mode == .off { return store.limitStatus }
        if store.snapshot.recoveryPending { return "Recovery needs attention" }
        if !store.snapshot.helperConnected && store.snapshot.mode != .off { return "Connection lost · check helper recovery" }
        return switch store.snapshot.mode {
        case .off: "MenuSprite control is off"
        case .maintain: "Maintaining \(store.snapshot.band.lower)–\(store.snapshot.band.upper)%"
        case .topUp: "Topping up to 100%"
        case .discharge: "Running on battery to \(store.snapshot.band.upper)%"
        }
    }

    // MARK: Keep awake

    private var awakeSubtitle: String {
        if !store.hasRules && store.awakeReason.hasSuffix(" · automation paused") {
            return "MenuSprite is allowing sleep"
        }
        return store.awakeReason
    }

    private var awake: some View {
        Section {
            Toggle(isOn: Binding(get: { store.awake }, set: { $0 ? store.startAwake() : store.stopAwake() })) {
                VStack(alignment:.leading,spacing:2) {
                    Text("Keep Mac awake")
                    Text(awakeSubtitle).font(.caption)
                        .foregroundStyle(store.awake ? .green : (awakeSubtitle.hasPrefix("Paused") ? .orange : .secondary))
                }
            }.accessibilityIdentifier("keep-awake")
            LabeledContent {
                HStack(spacing: 6) {
                    ForEach(AwakeIcon.allCases) { icon in
                        Button { store.awakeIcon = icon; store.settingsChanged() } label: {
                            awakeIconPreview(icon)
                                .frame(width: 40, height: 28)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(icon == store.awakeIcon ? Color.accentColor : .clear, lineWidth: 1.5))
                                .contentShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .help(icon.title)
                        .accessibilityLabel(icon.title)
                        .accessibilityAddTraits(icon == store.awakeIcon ? .isSelected : [])
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active menu-bar icon")
                    Text(store.awakeIcon.title).font(.caption).foregroundStyle(.secondary)
                }
            }
            LabeledContent {
                HStack(spacing: 6) {
                    ForEach(AwakeTint.allCases) { tint in
                        Button { store.awakeTint = tint; store.settingsChanged() } label: {
                            Group {
                                if let color = tint.color {
                                    Circle().fill(Color(nsColor: color)).frame(width: 15, height: 15)
                                } else {
                                    Image(systemName: "circle.slash").font(.system(size: 14)).foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 28, height: 26)
                            .background(tint == store.awakeTint ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(tint == store.awakeTint ? Color.accentColor : .clear, lineWidth: 1.5))
                            .contentShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .help(tint.title)
                        .accessibilityLabel(tint.title)
                        .accessibilityAddTraits(tint == store.awakeTint ? .isSelected : [])
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active icon colour")
                    Text(store.awakeTint.title).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("Duration",selection:$store.duration) {
                ForEach(AwakeDurations.all, id: \.self) { Text(AwakeDurations.title($0)).tag($0) }
            }.onChange(of:store.duration) { _,_ in store.settingsChanged() }
            Picker("Right-click on menu-bar icon", selection: $store.rightClick) {
                ForEach(AwakeRightClick.allCases) { Text($0.title).tag($0) }
            }.onChange(of: store.rightClick) { _, _ in store.settingsChanged() }
            LabeledContent {
                IslandShortcutRecorder(shortcut: Binding(get: { store.awakeShortcut }, set: {
                    store.awakeShortcut = $0; store.settingsChanged(); shortcutTaken = !store.applyAwakeShortcut()
                }))
                .help("Click, then press a shortcut with ⌘, ⌥ or ⌃. Press ⌫ or × to clear.")
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shortcut")
                    if shortcutTaken {
                        Text("Another app already uses that shortcut.").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            Toggle("Keep display on",isOn:$store.keepDisplay)
            Toggle("Remember state across restarts",isOn:$store.rememberAwake)
            Toggle("Keep awake when MenuSprite opens",isOn:$store.awakeOnLaunch)
            Toggle("Only on power",isOn:$store.acOnly)
            Toggle("Pause while locked",isOn:$store.pauseWhenLocked)
            Picker("Stop on battery below", selection: $store.batteryFloor) {
                Text("Never").tag(0)
                ForEach([10, 20, 30, 50], id: \.self) { Text("\($0)%").tag($0) }
            }.onChange(of: store.batteryFloor) { _, _ in store.settingsChanged() }
            Toggle(isOn: Binding(get: { store.jiggle }, set: { on in
                if on && !PointerNudge.allowed { PanelInteraction.hold(for: 3); PointerNudge.requestAccess() }
                pointerAllowed = PointerNudge.allowed
                store.jiggle = on
                store.settingsChanged()
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Move pointer slightly")
                    if store.jiggle && !pointerAllowed {
                        Text("Needs Accessibility access for MenuSprite.").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            if store.jiggle && !pointerAllowed {
                LabeledContent("") {
                    Button("Open Accessibility Settings…") {
                        PanelInteraction.hold(for: 3)
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            if store.jiggle {
                Picker("Move pointer every", selection: $store.jiggleMinutes) {
                    ForEach([1, 2, 5, 10], id: \.self) { Text("\($0) min").tag($0) }
                }.onChange(of: store.jiggleMinutes) { _, _ in store.settingsChanged() }
            }
        } header: {
            titled("Keep awake",tip:"Prevents idle sleep. Choosing Sleep and closing the lid still follow macOS rules.")
        }
        .onChange(of:store.keepDisplay) { _,_ in store.settingsChanged() }
        .onChange(of:store.rememberAwake) { _,_ in store.settingsChanged() }
        .onChange(of:store.awakeOnLaunch) { _,_ in store.settingsChanged() }
        .onChange(of:store.acOnly) { _,_ in store.settingsChanged() }
        .onChange(of:store.pauseWhenLocked) { _,_ in store.settingsChanged() }
    }

    private var rules: some View {
        Section {
            Toggle("Power is connected",isOn:Binding(get: { store.autoAC }, set: { on in
                store.autoAC = on
                if on && store.automationPaused { store.resumeRules() }
                store.settingsChanged()
            }))
            Toggle("An external display is connected",isOn:Binding(get: { store.autoDisplay }, set: { on in
                store.autoDisplay = on
                if on && store.automationPaused { store.resumeRules() }
                store.settingsChanged()
            }))
            ForEach(store.appRules.keys.sorted(),id:\.self) { id in
                LabeledContent("\(store.appRules[id] ?? id) is running") {
                    Button("Remove") { store.appRules.removeValue(forKey:id); store.settingsChanged() }
                }
            }
            LabeledContent("An app is running") {
                Button("Choose app…") {
                    let before = store.appRules.count
                    store.addAppRule()
                    if store.appRules.count > before && store.automationPaused { store.resumeRules() }
                }
            }
            if store.hasRules {
                LabeledContent {
                    Button(store.automationPaused ? "Resume" : "Pause") {
                        if store.automationPaused { store.resumeRules() } else { store.pauseRules() }
                    }
                } label: {
                    Text(store.automationPaused ? "Rules are paused" : "Rules are on")
                        .foregroundStyle(store.automationPaused ? .orange : .primary)
                }
            }
        } header: {
            titled("Keep awake automatically when",tip:"Rules pause when you turn keep-awake off. With “Remember state across restarts” on, active rules resume automatically after a restart.")
        }
    }

    private var lid: some View {
        Section {
            switchRow("Keep going with the lid closed","While Keep awake is on, system sleep is fully disabled, so closing the lid does not sleep the Mac. Given back when Keep awake ends, pauses or reaches its battery floor, and when MenuSprite quits; the helper also lets go on battery at 5%. Prefer using it plugged in and on a ventilated surface.",
                      isOn: Binding(get: { store.lidClosed }, set: { store.setLidClosed($0) }),
                      disabled: !store.helperInstalled)
            if store.lidClosed {
                switchRow("Dim the display to zero","Dims the display when the lid closes and brings the brightness back when it opens.",
                          isOn: Binding(get: { store.dimOnLid }, set: { store.dimOnLid = $0; store.settingsChanged() }), disabled: false)
            }
        } header: { Text("Lid closed") } footer: {
            if store.externalSleepDisabled {
                Text("System sleep is switched off outside MenuSprite. See Left on by another app above.").foregroundStyle(.orange)
            } else if !store.helperInstalled {
                Text("Turn on power controls above to use closed-lid mode.").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Power helper

    private var helper: some View {
        Section {
            LabeledContent {
                HStack {
                    if store.helperState == .on, let action = store.helperActionTitle { Button(action) { store.enableHelper() } }
                    if store.helperState == .on || store.helperState == .needsApproval { Button("Turn off") { store.disableHelper() } }
                }
            } label: { Text(store.helperStatus) }
        } header: { titled("Power controls",tip:Self.helperExplanation) }
    }

    private static let helperExplanation = "Charge limits, discharge, Low Power Mode, fan speeds and the closed-lid mode need a small helper that runs as root. It ships inside MenuSprite, and macOS asks you to allow it once under System Settings → General → Login Items & Extensions. It accepts requests only from this signed app, and hands the fans, adapter and sleep back to macOS when MenuSprite quits, the Mac sleeps or the app stops answering. Keep-awake and every reading work without it."

    /// The first thing on the page while power controls are not on: what it unlocks and the one button.
    private var turnOn: some View {
        HStack(alignment:.center,spacing:14) {
            Image(systemName:"bolt.shield.fill").font(.system(size:28)).foregroundStyle(Color.accentColor)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:6) {
                    Text(turnOnTitle).font(.headline)
                    InfoTip(Self.helperExplanation)
                }
                Text(turnOnDetail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            if let action = store.helperActionTitle {
                Button(action) { store.enableHelper() }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        }.padding(.vertical,6)
    }
    private var turnOnTitle: String {
        switch store.helperState {
        case .needsApproval: "Allow MenuSprite in System Settings"
        case .missing: "Power helper missing"
        case .legacy, .on: "Power helper needs an update"
        case .off: "Power controls are off"
        }
    }
    private var turnOnDetail: String {
        switch store.helperState {
        case .needsApproval: "Login Items & Extensions → allow MenuSprite in the background."
        case .missing: "Reinstall MenuSprite to get it back."
        case .legacy, .on: "One administrator prompt, then everything keeps working."
        case .off: "Turn on for any charge limit, discharge, fan speeds and closed-lid mode."
        }
    }

    // MARK: Pieces

    /// A row's name with its explanation behind an ⓘ.
    private func named(_ title: String, _ tip: String) -> some View {
        HStack(spacing:6) { Text(title); InfoTip(tip) }
    }
    /// A switch row whose ⓘ stays readable while the switch itself is unavailable, so the tip can say why.
    private func switchRow(_ title: String, _ tip: String, subtitle: String? = nil, isOn: Binding<Bool>, disabled: Bool) -> some View {
        LabeledContent {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).disabled(disabled)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                named(title, tip).foregroundStyle(disabled ? .secondary : .primary)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
    /// A section header with its explanation behind an ⓘ.
    private func titled(_ title: String, tip: String) -> some View {
        HStack(spacing:6) {
            Text(title)
            if !tip.isEmpty { InfoTip(tip) }
        }
    }

    private func awakeIconPreview(_ icon: AwakeIcon) -> some View {
        _ = iconRevision
        let color = store.awakeTint.color.map { Color(nsColor: $0) } ?? .primary
        return Group {
            if let art = AwakeIconArt.image(icon: icon, tint: .none, size: NSSize(width: 26, height: 16)) {
                Image(nsImage: art).renderingMode(.template).foregroundStyle(color)
            } else {
                Image(systemName: icon.symbol).foregroundStyle(color)
            }
        }
    }
}

/// What the Battery & Power board shows. Saved; a hidden section takes its space with it.
private struct BoardOptionsSection: View {
    @ObservedObject var options: EnergyBoardOptions
    let refresh: () -> Void
    var body: some View {
        Section("This board") {
            Toggle("Power flow",isOn:$options.showFlow)
            Toggle("Animate flow",isOn:$options.animate).disabled(!options.showFlow)
            Toggle("Battery level",isOn:$options.showBattery)
            Toggle("Power used",isOn:$options.showPower)
            LabeledContent("Readings") { Button("Refresh",action:refresh) }
        }
    }
}

/// The Battery & Power board's own options, saved as they change.
@MainActor
final class EnergyBoardOptions: ObservableObject {
    @Published var showFlow: Bool { didSet { save(showFlow,"energy.flow") } }
    @Published var animate: Bool { didSet { save(animate,"energy.animate") } }
    @Published var showBattery: Bool { didSet { save(showBattery,"energy.chart.charge") } }
    @Published var showPower: Bool { didSet { save(showPower,"energy.chart.watts") } }
    var changed: () -> Void = {}
    private let defaults: UserDefaults
    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func value(_ key: String) -> Bool { defaults.object(forKey:key) as? Bool ?? true }
        showFlow = value("energy.flow"); animate = value("energy.animate")
        showBattery = value("energy.chart.charge"); showPower = value("energy.chart.watts")
    }
    private func save(_ value: Bool, _ key: String) { defaults.set(value,forKey:key); changed() }
}
