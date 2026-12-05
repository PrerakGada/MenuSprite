import AppKit
import Combine
import IOKit.ps
import IOKit.pwr_mgt
import PowerControl
import PowerUIBridge

@MainActor
final class PowerStore: ObservableObject {
    @Published var snapshot = PowerSnapshot()
    @Published var helperStatus = "Not installed"
    @Published var notice: String?
    @Published var band = ChargeBand()
    /// The default keep-awake length in seconds, 0 = until turned off. Saved.
    @Published var duration: Double = 0
    @Published var awakeIcon: AwakeIcon = .menuSprite
    @Published var awakeTint: AwakeTint = .orange
    /// Start a default-length session whenever MenuSprite opens.
    @Published var awakeOnLaunch = false
    /// Remember whether Keep Awake (and its remaining timer or automation rules) was active across
    /// MenuSprite restarts, updates and Mac reboots, and restore it automatically on launch.
    @Published var rememberAwake = true
    @Published var jiggle = false
    @Published var jiggleMinutes = 5
    /// Stop holding the Mac awake on battery below this percentage; 0 = never.
    @Published var batteryFloor = 0
    @Published var rightClick: AwakeRightClick = .toggle
    @Published var awakeShortcut: IslandShortcut?
    @Published var keepDisplay = false
    @Published var acOnly = false
    @Published var pauseWhenLocked = true
    @Published var autoAC = false
    @Published var autoDisplay = false
    @Published var appRules: [String:String] = [:]
    /// "Keep going with the lid closed": while Keep Awake holds the Mac, the helper also disables
    /// sleep, so closing the lid does not sleep it. Saved, and applied to every session, not a
    /// one-off of its own (that one-off turned itself off; see `reconcileLid`).
    @Published var lidClosed = false
    /// With the lid shut and sleep disabled, turn the built-in display's brightness to zero.
    @Published var dimOnLid = true
    @Published private(set) var awake = false
    @Published private(set) var awakeReason = "MenuSprite is allowing sleep"
    @Published private(set) var manualUntil: Date?
    @Published private(set) var batteryConflict: String?
    @Published private(set) var automationPaused = false
    @Published private(set) var busy = false
    /// The saved charge-limit intent, distinct from what the hardware is doing right now.
    /// It is what lets the limit come back after sleep, an unplug or a relaunch, which a
    /// one-shot control could not do. Nothing is applied without the same guards as a manual start.
    @Published private(set) var saverEnabled = false
    private var lastSaverAttempt: Date?
    // MARK: macOS's own charge limit (see SystemChargeLimit)
    /// PowerUI's manual charge limit exists on this Mac. When it does, the limit, Top Up and
    /// Discharge all run through it; the SMC path remains for firmware that still has keys.
    let usesSystemLimit = MSPowerUI.isSupported()
    /// The limit PowerUI reports, and the policy powerd is actually enforcing.
    @Published private(set) var systemLimit: Int?
    @Published private(set) var enforced: EnforcedChargeLimit?
    /// macOS is charging to full to recalibrate its battery gauge, which overrides every limit.
    /// Its state `ChargingUpForGauging`; seen 31 Oct 19:34 to 1 Nov 08:25. `docs/charge-limit.md`.
    @Published private(set) var macOSCalibrating = false
    /// PowerUI reports a charging state of its own other than plain charging (Optimized Charging, a
    /// limit engaged, calibration). While it does, a firmware charging block is macOS's, not a leftover.
    private var macOSManagesCharging = false
    /// The connected adapter, read only while a battery page is open.
    @Published private(set) var powerAdapter: PowerAdapterInfo?
    let history = BatteryHistoryStore()
    let powerHistory = PowerHistoryStore()
    /// Signed pack current in mA, negative while the Mac runs from the battery.
    @Published private(set) var batteryAmperage: Int?
    /// Charge to 100% once; the saved limit returns when the cable is unplugged.
    @Published private(set) var topUpActive = false
    /// Discharge was pressed: macOS may run the pack down to the limit. Without it a level above
    /// the limit is held where it is, the adapter powering the Mac. Ends at the limit, on unplug or Stop.
    @Published private(set) var dischargeActive = false
    @Published private(set) var ledControl = false
    /// The fan speed MenuSprite should hold, saved; `.automatic` leaves the fans to macOS.
    /// Re-sent on every helper request, so it returns after a sleep, a relaunch or a helper restart.
    @Published private(set) var fanTarget = FanTarget.automatic
    /// A fan change asked for while another command was in flight, sent when it answers.
    private var fanWriteWaiting = false
    /// Sailing band in percent (0 = an exact limit): no top-up until the level falls this far below the limit.
    @Published private(set) var sailingBand = 5
    private var sailRecharging = false
    /// The level held above the limit, fixed at plug-in or when a limit is chosen (`Sailing.hold`).
    private var aboveLimitHold: Int?
    /// The pack's own state of charge (`BatteryHardware.stateOfCharge`), read with the limit state.
    private var chargeLevel: Int?
    private var lastLimitWrite: (value: Int, at: Date)?
    private var limitCheck: DispatchWorkItem?
    /// A limit change that arrived while the helper was still busy with the previous one.
    private var limitWriteWaiting = false
    private var lastNudge: Date?
    /// Charge capability is a root-only read on some firmware: CHTE's size is invisible to an
    /// unprivileged process even where the helper can see it. Once the helper has answered, its
    /// reading wins — the in-process read must never downgrade it back to "unsupported".
    private var helperCapability: (charge: Bool, discharge: Bool, text: String)?
    private lazy var lidDimmer = LidDimmer(preferences: preferences)
    /// The last automatic closed-lid request, so a refusal is retried at most once a minute.
    private var lidAttemptAt: Date?
    /// Keeps App Nap off while the helper expects heartbeats: a napping app's 20 s timer can stretch
    /// past the helper's 65 s window, and the helper then hands sleep back with the lid shut.
    private var heartbeatActivity: NSObjectProtocol?
    private var systemAssertion: IOPMAssertionID = 0
    private var displayAssertion: IOPMAssertionID = 0
    private var session = AwakeSession()
    private var externalPowerForAwake: Bool?
    private var expiry: DispatchWorkItem?
    private var jiggleTimer: Timer?
    private var heartbeat: Timer?
    private var connection: NSXPCConnection?
    private var observers: [NSObjectProtocol] = []
    private var distributed: [NSObjectProtocol] = []
    private var powerSource: CFRunLoopSource?
    private var locked = false
    private var settingsPageOpen = false
    private var batteryObservers: Set<UUID> = []
    private var pageOpen: Bool { settingsPageOpen || !batteryObservers.isEmpty }
    private let preferences: UserDefaults
    private var refreshing = false
    /// Read again on every refresh: the person can turn the helper off in System Settings at any time.
    @Published private(set) var helperState = PowerHelperState.off
    var helperInstalled: Bool { helperState == .on || helperState == .legacy || Self.renderHelperOn }
    /// Off-screen renders only (always with `offline`): draw the rows that need the helper.
    static var renderHelperOn = false
    /// Why the helper is not available yet, in the words every surface uses; nil once it is.
    var helperReason: String? {
        switch helperState {
        case .on, .legacy: return nil
        case .off: return "Power controls are off. Turn them on for any charge limit (macOS alone takes 80–100% in 5% steps), discharge, fan speeds and keep-awake with the lid closed."
        case .needsApproval: return "Waiting for approval: in System Settings → General → Login Items & Extensions, allow MenuSprite in the background."
        case .missing: return "This copy of MenuSprite is missing its power helper. Reinstall MenuSprite."
        }
    }
    /// The button that fixes `helperReason`, or nil when there is nothing to press.
    var helperActionTitle: String? {
        switch helperState {
        case .off: return "Turn on power controls…"
        case .needsApproval: return "Open Login Items…"
        case .legacy: return "Update power helper…"
        case .on: return helperOutdated ? "Update power helper…" : nil
        case .missing: return nil
        }
    }
    var canControlBattery: Bool { canRequestBattery && snapshot.helperConnected }
    /// Everything a charge command needs except an already-open connection. launchd starts the
    /// helper on demand, so the menu-bar battery item can offer the control without holding one
    /// — and the firmware, adapter and conflict checks below are all read in this process.
    var canRequestBattery: Bool { usesSystemLimit ? canSetLimit : requestable && snapshot.chargeSupported }
    /// Setting macOS's limit needs neither the cable nor an open helper connection.
    var canSetLimit: Bool { usesSystemLimit && !busy && batteryConflict == nil }
    /// Running from the battery with the cable in needs only the adapter switch,
    /// which some firmware publishes while publishing no charge control at all.
    /// Gating it on `chargeSupported` hid a control this Mac can actually run.
    var canRequestDischarge: Bool { requestable && snapshot.dischargeSupported }
    var canDischarge: Bool { canRequestDischarge && snapshot.helperConnected }
    private var requestable: Bool { !busy && helperInstalled && !snapshot.recoveryPending && batteryConflict == nil && snapshot.pluggedIn == true }
    var batteryControlReason: String? {
        if usesSystemLimit {
            if let batteryConflict { return "Quit \(batteryConflict) so MenuSprite alone sets the charge limit." }
            return nil
        }
        if let reason = commonBatteryReason { return reason }
        if !snapshot.chargeSupported { return chargeUnsupportedReason }
        if !snapshot.helperConnected { return "The power helper is not connected. Refresh to check." }
        return nil
    }
    /// Why a discharge cannot start, which is a shorter list than a charge limit.
    var dischargeReason: String? {
        if let reason = commonBatteryReason { return reason }
        if !snapshot.dischargeSupported { return "This Mac’s firmware publishes no adapter switch, so it cannot run from the battery on demand." }
        if !snapshot.helperConnected { return "The power helper is not connected. Refresh to check." }
        return nil
    }
    /// Stated once so the window, the menu and the hub all say the same thing.
    var chargeUnsupportedReason: String {
        snapshot.dischargeSupported
            ? "This Mac’s firmware publishes no writable charge-inhibit key, so a charge limit cannot be held. Running from the battery still works."
            : "Charge control is unavailable on this Mac’s firmware."
    }
    private var commonBatteryReason: String? {
        if let batteryConflict { return "Disable \(batteryConflict)’s charge control, then quit it to use MenuSprite." }
        if let helperReason { return helperReason }
        if snapshot.recoveryPending { return "The power helper needs recovery. Open Power Controls." }
        if snapshot.pluggedIn != true { return "Connect your power adapter to use charge controls." }
        return nil
    }
    /// The same explanation for a control that does not need an open connection.
    var batteryRequestReason: String? { canRequestBattery ? nil : batteryControlReason }
    var hasRules: Bool { autoAC || autoDisplay || !appRules.isEmpty }
    var assertionIDs: [IOPMAssertionID] { [systemAssertion,displayAssertion].filter { $0 != 0 } }
    var batteryObserverCount: Int { batteryObservers.count }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        if let data = preferences.data(forKey:"power.chargeBand"), let saved = try? JSONDecoder().decode(ChargeBand.self,from:data), saved.valid { band = saved }
        saverEnabled = preferences.bool(forKey:"power.saverEnabled")
        topUpActive = preferences.bool(forKey:"power.topUp")
        dischargeActive = preferences.bool(forKey:"power.discharge")
        // Before 10 Oct a limit below the level drained by default and this paused it; holding is now the default.
        preferences.removeObject(forKey:"power.holdLevel")
        ledControl = preferences.bool(forKey:"power.magsafeLED")
        if let percent = preferences.object(forKey:"power.fanPercent") as? Int,
           FanPolicy.valid(.percent(percent)) { fanTarget = .percent(percent) }
        sailingBand = preferences.object(forKey:"power.sailing") as? Int ?? 5
        sailRecharging = preferences.bool(forKey:"power.sailRecharging")
        helperState = PowerHelperInstall.state()
        adoptSystemLimitOnce()
        keepDisplay = preferences.bool(forKey:"power.keepDisplay")
        lidClosed = preferences.bool(forKey:"power.lidClosed")
        dimOnLid = preferences.object(forKey:"power.dimOnLid") as? Bool ?? true
        duration = preferences.object(forKey:"power.duration") as? Double ?? 0
        awakeIcon = preferences.string(forKey:"power.awakeIcon").flatMap(AwakeIcon.init(rawValue:)) ?? .menuSprite
        awakeTint = preferences.string(forKey:"power.awakeTint").flatMap(AwakeTint.init(rawValue:)) ?? .orange
        awakeOnLaunch = preferences.bool(forKey:"power.awakeOnLaunch")
        rememberAwake = preferences.object(forKey:"power.rememberAwake") as? Bool ?? true
        jiggle = preferences.bool(forKey:"power.jiggle")
        jiggleMinutes = preferences.object(forKey:"power.jiggleMinutes") as? Int ?? 5
        batteryFloor = preferences.integer(forKey:"power.batteryFloor")
        rightClick = preferences.string(forKey:"power.rightClick").flatMap(AwakeRightClick.init(rawValue:)) ?? .toggle
        awakeShortcut = preferences.data(forKey:"power.awakeShortcut").flatMap { try? JSONDecoder().decode(IslandShortcut.self, from: $0) }
        acOnly = preferences.bool(forKey:"power.acOnly")
        pauseWhenLocked = preferences.object(forKey:"power.pauseWhenLocked") as? Bool ?? true
        // Rules are saved, but require Resume after app launch. A restart never
        // silently reenables an indefinite session or hardware control.
        autoAC = preferences.bool(forKey:"power.autoAC")
        autoDisplay = preferences.bool(forKey:"power.autoDisplay")
        appRules = preferences.dictionary(forKey:"power.appRules") as? [String:String] ?? [:]
        automationPaused = hasRules
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didWakeNotification] {
            let isWake = name == NSWorkspace.didWakeNotification
            observers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in MainActor.assumeIsolated {
                if isWake { self?.wokeUp() }; self?.event()
            } })
        }
        for (name, active) in [(NSWorkspace.sessionDidBecomeActiveNotification, true), (NSWorkspace.sessionDidResignActiveNotification, false)] {
            observers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setSessionActive(active) }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main) { [weak self] _ in MainActor.assumeIsolated { self?.event() } })
        observers.append(center.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in MainActor.assumeIsolated {
            self?.handleSleep()
        }})
        for (name,value) in [("com.apple.screenIsLocked",true),("com.apple.screenIsUnlocked",false)] {
            distributed.append(DistributedNotificationCenter.default().addObserver(forName:NSNotification.Name(name),object:nil,queue:.main) { [weak self] _ in MainActor.assumeIsolated { self?.locked = value; self?.reconcileAwake() } })
        }
        if let state = CGSessionCopyCurrentDictionary() as? [String:Any] {
            locked = state["CGSSessionScreenIsLocked"] as? Bool ?? false
            session.sessionActive = state[kCGSessionOnConsoleKey as String] as? Bool ?? true
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<PowerStore>.fromOpaque(context).takeUnretainedValue().event() }
        },context)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(),powerSource,.defaultMode) }
        refreshLocal()
        resumeSaverIfPossible()
        reconcileLimit()
        if ledControl || fanTarget.isManual { send(.init(.status)) }
    }
    /// First run on the macOS limit with the helper on: adopt whatever limit is already set rather than
    /// replacing it, so installing this build never undoes a limit that is working. Without the helper
    /// it waits: a public user who set 80% in System Settings and never opens power controls must find
    /// MenuSprite has written nothing (sailing would otherwise start moving that limit at launch).
    private func adoptSystemLimitOnce() {
        guard usesSystemLimit, helperInstalled, preferences.object(forKey:"power.saverEnabled") == nil else { return }
        let current = MSPowerUI.currentLimit()
        if (21..<100).contains(current) {
            band.upper = current; band.lower = min(band.lower, current - 1)
            saverEnabled = true
            preferences.set(try? JSONEncoder().encode(band),forKey:"power.chargeBand")
        }
        preferences.set(saverEnabled, forKey:"power.saverEnabled")
    }
    /// Each status read is a round trip to macOS's background-task database with signature checks, and
    /// refreshLocal runs on every power event and dashboard tick: ask at most every 30 s unless forced.
    private var helperCheckedAt = Date.distantPast
    private func updateHelperState(force: Bool = false) {
        guard force || Date().timeIntervalSince(helperCheckedAt) > 30 else { return }
        helperCheckedAt = Date()
        let state = PowerHelperInstall.state()
        if state != helperState { helperState = state }
    }
    func opened() { settingsPageOpen = true; updateHelperState(force: true); refresh() }
    func closed() { settingsPageOpen = false; disconnectIfIdle() }
    func observeBattery(_ id: UUID) { batteryObservers.insert(id); refreshBatteryStatus() }
    func stopObservingBattery(_ id: UUID) { batteryObservers.remove(id); disconnectIfIdle() }
    func refreshBatteryStatus() { refreshLocal(); if helperInstalled { send(.init(.status)) } }
    /// One status round trip at launch, so the firmware answer comes from the root helper
    /// rather than from what this unprivileged process happens to be able to read.
    func askHelperForCapability() { if helperInstalled && helperCapability == nil { send(.init(.status)) } }
    func refresh() {
        refreshLocal()
        updateExternal(force: pageOpen)
        if helperInstalled { send(.init(.status)) }
    }
    private func refreshLocal() {
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
            let value = source as String
            externalPowerForAwake = value == kIOPSACPowerValue ? true : (value == kIOPSBatteryPowerValue || value == kIOPMUPSPowerKey ? false : nil)
        } else { externalPowerForAwake = nil }
        let current = BatteryHardware().snapshot()
        snapshot.percent = current.percent; snapshot.pluggedIn = current.pluggedIn
        if let reported = helperCapability {
            snapshot.chargeSupported = reported.charge; snapshot.dischargeSupported = reported.discharge
            snapshot.capability = reported.text
        } else {
            snapshot.chargeSupported = current.chargeSupported; snapshot.dischargeSupported = current.dischargeSupported
            snapshot.capability = current.capability
        }
        snapshot.chargingAllowed = current.chargingAllowed; snapshot.adapterEnabled = current.adapterEnabled
        snapshot.chargeCurrent = current.chargeCurrent; snapshot.batteryVoltage = current.batteryVoltage
        history.record(percent: current.percent, onPower: current.pluggedIn)
        let adapter = pageOpen && current.pluggedIn == true ? PowerAdapterInfo.current() : nil
        if adapter != powerAdapter { powerAdapter = adapter }
        if usesSystemLimit { readLimitState() }
        batteryConflict = NSWorkspace.shared.runningApplications.first { app in
            let name = app.localizedName ?? ""
            return name.localizedCaseInsensitiveContains("AlDente") || name == "batt" || name == "BatteryKid"
        }?.localizedName
        updateHelperState()
        if !helperInstalled { helperStatus = helperState == .needsApproval ? "Waiting for approval in System Settings" : (helperState == .missing ? "Missing from this copy of MenuSprite" : "Off"); snapshot.helperConnected = false }
        updateExternal()
    }
    private func event() {
        refreshLocal(); reconcileAwake()
        // A reconnected adapter is the moment a saved limit can start again.
        if snapshot.pluggedIn != true { lastSaverAttempt = nil }
        reconcileLimit()
        // macOS holds its own limit, so only the SMC path and the LED need the helper polled.
        if helperInstalled && (pageOpen || ledControl || fanTarget.isManual || (saverEnabled && !usesSystemLimit)) { send(.init(.status)) }
    }
    func settingsChanged() {
        preferences.set(try? JSONEncoder().encode(band),forKey:"power.chargeBand")
        for (key,value) in [("keepDisplay",keepDisplay),("lidClosed",lidClosed),("dimOnLid",dimOnLid),("acOnly",acOnly),("pauseWhenLocked",pauseWhenLocked),("autoAC",autoAC),("autoDisplay",autoDisplay)] { preferences.set(value,forKey:"power.\(key)") }
        preferences.set(appRules,forKey:"power.appRules")
        for (key,value) in [("awakeOnLaunch",awakeOnLaunch),("rememberAwake",rememberAwake),("jiggle",jiggle)] { preferences.set(value,forKey:"power.\(key)") }
        preferences.set(duration,forKey:"power.duration"); preferences.set(jiggleMinutes,forKey:"power.jiggleMinutes")
        preferences.set(batteryFloor,forKey:"power.batteryFloor")
        preferences.set(awakeIcon.rawValue,forKey:"power.awakeIcon"); preferences.set(awakeTint.rawValue,forKey:"power.awakeTint")
        preferences.set(rightClick.rawValue,forKey:"power.rightClick")
        preferences.set(awakeShortcut.flatMap { try? JSONEncoder().encode($0) },forKey:"power.awakeShortcut")
        reconcileAwake()
    }
    /// Called once the app is running for real (not in validation modes): the global shortcut,
    /// restoring a Keep Awake session that was active before a restart/reboot, and the optional
    /// start-on-open session.
    func startKeepAwakeServices() {
        history.start(); powerHistory.start()
        applyAwakeShortcut()
        if rememberAwake {
            restoreSavedAwakeState()
        }
        if awakeOnLaunch && !awake { startAwake() }
        // A brightness still owed from a lid closed before a quit or crash comes back once it opens.
        lidDimmer.update(active: false)
    }
    /// Restores a Keep Awake session (and active automation rules) saved before a MenuSprite restart
    /// or Mac reboot. Expired timed sessions are cleared rather than restarted.
    private func restoreSavedAwakeState() {
        var restored = false
        if let data = preferences.data(forKey: "power.awakeState"),
           let saved = try? JSONDecoder().decode(AwakePersistence.self, from: data) {
            if session.restore(saved) {
                manualUntil = session.deadline
                lidAttemptAt = nil
                scheduleExpiry()
                restored = true
            } else {
                saveAwakeState()
            }
        }
        if hasRules && preferences.bool(forKey: "power.automationActive") {
            automationPaused = false
            restored = true
        }
        if restored { reconcileAwake() }
    }
    private func saveAwakeState() {
        if let data = try? JSONEncoder().encode(session.persistence) {
            preferences.set(data, forKey: "power.awakeState")
        }
    }
    /// Registers the saved shortcut; false when another app already owns that combination.
    @discardableResult func applyAwakeShortcut() -> Bool {
        IslandShortcuts.shared.register("keepAwake", awakeShortcut) { [weak self] in self?.toggleAwake() }
    }
    func toggleAwake() { awake ? stopAwake() : startAwake() }
    /// Starts a session of the given length (the saved default when nil).
    func startAwake(for seconds: Double? = nil) {
        session.start(duration: seconds ?? duration); manualUntil = session.deadline
        saveAwakeState()
        lidAttemptAt = nil
        scheduleExpiry()
        reconcileAwake()
    }
    /// The timer for a timed session, by the wall clock: `DispatchTime` stops while the Mac sleeps.
    private func scheduleExpiry() {
        expiry?.cancel(); expiry = nil
        guard let end = manualUntil else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.expireManualSession() }
        }
        expiry = item; DispatchQueue.main.asyncAfter(deadline:.now()+max(0,end.timeIntervalSinceNow),execute:item)
    }
    /// A sleep pauses Keep Awake; it no longer ends it. Before 27 Nov any sleep (a lid closed without
    /// closed-lid mode, the Apple menu's Sleep) cancelled the session, so it was found off after waking.
    private func wokeUp() {
        session.wake(); session.expire()
        if session.manual { scheduleExpiry() } else { manualUntil = nil; expiry?.cancel(); expiry = nil; saveAwakeState() }
        lidAttemptAt = nil
    }
    func stopAwake() {
        session.cancelManual(); manualUntil = nil; expiry?.cancel(); expiry = nil
        saveAwakeState()
        automationPaused = true
        preferences.set(false, forKey: "power.automationActive")
        releaseAssertions(); awakeReason = "MenuSprite is allowing sleep · automation paused"
    }
    private func expireManualSession() {
        session.cancelManual(); manualUntil = nil; expiry = nil
        saveAwakeState()
        reconcileAwake()
    }
    func handleSleep() {
        powerHistory.flush()
        // The session (and its end time) stays: `wokeUp` resumes it or ends it if its time passed.
        expiry?.cancel(); expiry = nil; session.sleep(); releaseAssertions()
        if snapshot.mode != .off || snapshot.lidActive { send(.init(.stopAll)) }
    }
    func setSessionActive(_ active: Bool) { session.sessionActive = active; reconcileAwake() }
    func resumeAfterSleep() { wokeUp(); event() }
    func pauseRules() { automationPaused = true; preferences.set(false, forKey: "power.automationActive"); reconcileAwake() }
    func resumeRules() { automationPaused = false; preferences.set(true, forKey: "power.automationActive"); reconcileAwake() }
    func addAppRule() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.application]; panel.directoryURL = URL(fileURLWithPath:"/Applications"); panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url:url), let id = bundle.bundleIdentifier else { return }
        appRules[id] = bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? url.deletingPathExtension().lastPathComponent
        settingsChanged()
    }
    private var externalDisplay: Bool {
        NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) == 0
        }
    }
    private func reconcileAwake() {
        var reasons: [String] = []
        if session.manual { reasons.append(manualUntil.map { "Until \($0.formatted(date:.omitted,time:.shortened))" } ?? "Until stopped") }
        if !automationPaused {
            if autoAC && externalPowerForAwake == true { reasons.append("Power connected") }
            if autoDisplay && externalDisplay { reasons.append("External display") }
            for app in NSWorkspace.shared.runningApplications {
                if let id = app.bundleIdentifier, let name = appRules[id] { reasons.append(name) }
            }
        }
        if reasons.isEmpty { releaseAssertions(); awakeReason = hasRules && automationPaused ? "MenuSprite is allowing sleep · automation paused" : "MenuSprite is allowing sleep"; return }
        if let reason = session.pauseReason(locked: locked, pauseWhenLocked: pauseWhenLocked, acOnly: acOnly, externalPower: externalPowerForAwake) {
            releaseAssertions(); awakeReason = reason; return
        }
        if batteryFloor > 0, snapshot.pluggedIn == false, let percent = snapshot.percent, percent < batteryFloor {
            releaseAssertions(); awakeReason = "Paused · battery below \(batteryFloor)%"; return
        }
        do {
            if systemAssertion == 0 { systemAssertion = try createAssertion(kIOPMAssertionTypePreventUserIdleSystemSleep, "MenuSprite — keep awake") }
            if keepDisplay && displayAssertion == 0 { displayAssertion = try createAssertion(kIOPMAssertionTypePreventUserIdleDisplaySleep,"MenuSprite — keep display awake") }
            if !keepDisplay && displayAssertion != 0 { IOPMAssertionRelease(displayAssertion); displayAssertion = 0 }
            awake = true; awakeReason = reasons.joined(separator:" · ")
            updateJiggle(); reconcileLid()
        } catch { releaseAssertions(); notice = error.localizedDescription; awakeReason = "Keep-awake could not start" }
    }
    private func createAssertion(_ type: String, _ reason: String) throws -> IOPMAssertionID {
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(type as CFString,IOPMAssertionLevel(kIOPMAssertionLevelOn),reason as CFString,&id)
        guard result == kIOReturnSuccess else { throw PowerFailure("macOS rejected the keep-awake assertion (\(result))") }
        return id
    }
    private func releaseAssertions() {
        for id in assertionIDs { IOPMAssertionRelease(id) }
        systemAssertion = 0; displayAssertion = 0; awake = false
        updateJiggle(); reconcileLid()
    }
    /// Closed-lid mode follows Keep Awake: held while the Mac is kept awake and the setting is on,
    /// handed back the moment Keep Awake stops, pauses or the battery floor is reached.
    private func reconcileLid() {
        guard !Self.offline, helperInstalled, !session.sleeping else { lidDimmer.update(active: false); return }
        let want = awake && lidClosed
        if want && !snapshot.lidActive && !busy {
            if Date().timeIntervalSince(lidAttemptAt ?? .distantPast) > 60 {
                lidAttemptAt = Date()
                send(.init(.startLid, duration: 0), quiet: true)
            }
        } else if !want && snapshot.lidActive && !busy {
            send(.init(.stopLid), quiet: true)
        }
        lidDimmer.update(active: want && snapshot.lidActive && dimOnLid)
    }
    func setLidClosed(_ on: Bool) { lidClosed = on; lidAttemptAt = nil; settingsChanged() }
    /// True when macOS reports `SleepDisabled 1` and MenuSprite is not the one holding it.
    var externalSleepDisabled: Bool { snapshot.sleepDisabled == true && !snapshot.lidActive }
    /// Names a known running sleep-disabling utility if one is open; nil when none is running
    /// (typically a stale `pmset disablesleep 1` left behind by a deleted app).
    var runningSleepDisabler: String? {
        let known = ["vorssaint", "amphetamine", "aldente", "caffeine", "insomniax", "wimoweh", "keepingyouawake", "lungo"]
        return NSWorkspace.shared.runningApplications.first { app in
            let id = (app.bundleIdentifier ?? "").lowercased()
            let name = (app.localizedName ?? "").lowercased()
            return known.contains { id.contains($0) || name.contains($0) }
        }?.localizedName
    }
    /// Explicit user-confirmed reset of an external `pmset disablesleep 1` (e.g. left behind after
    /// deleting another utility). Never called automatically; if Keep Awake + closed-lid mode are
    /// on, `reconcileLid()` cleanly claims it once macOS confirms sleep is re-enabled.
    func resetExternalSleepDisable() {
        lidAttemptAt = nil
        guard helperInstalled else { clearSleepDisableWithAdministratorPrompt(); return }
        send(.init(.clearExternalSleepDisable))
    }

    // MARK: Settings another app left on

    /// Power settings that are on although MenuSprite did not set them, usually left by a deleted app.
    /// Shown on the Power page and in the hub; each is cleared only by a click. See `ExternalOverrides`.
    @Published private(set) var external = ExternalOverrides()
    private var lastExternalRead: Date?
    private var externalFans: [FanState] = []

    /// Re-reads the leftovers. `pmset` and the fan keys are read at most every 20 s (both need no privilege);
    /// the charge switches come from the battery reading that has just been taken.
    func updateExternal(force: Bool = false) {
        guard !Self.offline else { return }
        let now = Date()
        if force || lastExternalRead.map({ now.timeIntervalSince($0) >= 20 }) ?? true {
            lastExternalRead = now
            if let text = Self.output("/usr/bin/pmset", ["-g"]), let disabled = ExternalOverrides.sleepDisabled(pmset: text) {
                snapshot.sleepDisabled = disabled
            }
            externalFans = BatteryHardware().fans()
        }
        let next = ExternalOverrides(
            sleepDisabled: externalSleepDisabled,
            chargingBlocked: ExternalOverrides.chargingBlocked(
                pluggedIn: snapshot.pluggedIn, chargingAllowed: snapshot.chargingAllowed, adapterEnabled: snapshot.adapterEnabled,
                percent: policyPercent, menuSpriteMode: snapshot.mode,
                menuSpriteHolds: dischargeActive || topUpActive || snapshot.recoveryPending || batteryConflict != nil || busy,
                macOSLimit: usesSystemLimit ? (enforced?.limit ?? systemLimit) : nil,
                macOSBusy: macOSCalibrating || macOSManagesCharging),
            fansForced: ExternalOverrides.fansForced(externalFans, menuSpriteHolds: fanTarget.isManual || snapshot.fanTarget?.isManual == true))
        if next != external { external = next }
    }
    /// Sets the firmware's charge and adapter switches back to normal. Needs the power helper (root).
    func allowChargingAgain() {
        guard helperInstalled else {
            notice = "Turn on power controls first. Only MenuSprite's power helper can switch charging back on in the firmware."
            NSSound.beep(); return
        }
        send(.init(.allowCharging))
    }
    /// Hands fans another app left forced back to macOS. Needs the power helper (root).
    func releaseForcedFans() {
        guard helperInstalled else {
            notice = "Turn on power controls first. Only MenuSprite's power helper can hand the fans back to macOS."
            NSSound.beep(); return
        }
        send(.init(.releaseFans))
    }
    /// Without the helper, `pmset disablesleep 0` still works through one administrator prompt from macOS.
    private func clearSleepDisableWithAdministratorPrompt() {
        guard !busy else { return }
        busy = true
        Task { [weak self] in
            let failure = await Self.runAsAdministrator("/usr/bin/pmset disablesleep 0",
                prompt: "MenuSprite will turn system sleep back on. Another app switched it off.")
            guard let self else { return }
            self.busy = false
            self.updateExternal(force: true)
            if let failure { self.notice = failure; NSSound.beep() }
            else if self.snapshot.sleepDisabled == true { self.notice = "macOS still reports system sleep disabled." }
            else { self.notice = nil; self.reconcileLid() }
        }
    }
    /// Runs one fixed shell command through macOS's administrator prompt. Nil on success; nil too when the
    /// person cancels the prompt, which is not an error to report.
    nonisolated private static func runAsAdministrator(_ command: String, prompt: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let script = "do shell script \"\(command)\" with prompt \"\(prompt)\" with administrator privileges"
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                process.standardOutput = pipe; process.standardError = pipe
                do { try process.run() } catch { continuation.resume(returning: error.localizedDescription); return }
                let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                if process.terminationStatus == 0 || text.contains("-128") { continuation.resume(returning: nil) }
                else { continuation.resume(returning: "macOS did not run the change: \(text.trimmingCharacters(in: .whitespacesAndNewlines))") }
            }
        }
    }
    private static func output(_ path: String, _ arguments: [String]) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path); process.arguments = arguments; process.standardOutput = pipe
        guard (try? process.run()) != nil else { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return process.terminationStatus == 0 ? text : nil
    }
    /// Off-screen renders only: show leftovers without reading or sending anything.
    func previewExternal(_ value: ExternalOverrides) {
        guard Self.offline else { return }
        external = value
        if value.sleepDisabled { snapshot.sleepDisabled = true; snapshot.lidActive = false }
    }
    /// One repeating timer while awake with "Move pointer slightly" on; none otherwise.
    private func updateJiggle() {
        let interval = TimeInterval(max(1, jiggleMinutes) * 60)
        guard awake && jiggle else { jiggleTimer?.invalidate(); jiggleTimer = nil; return }
        if let jiggleTimer, jiggleTimer.isValid, jiggleTimer.timeInterval == interval { return }
        jiggleTimer?.invalidate()
        jiggleTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            PointerNudge.nudge(ifIdleFor: min(60, interval / 2))
        }
    }
    /// Menu-facing description of what the hardware is doing, never what was merely asked for.
    var chargeStatus: String {
        switch snapshot.mode {
        case .off:
            if !snapshot.chargeSupported {
                return snapshot.dischargeSupported ? "Charge limit unavailable · discharge on demand" : "Charge control unavailable"
            }
            return saverEnabled ? "Charge limit \(band.upper)% · not applied" : "Charge limit off"
        case .maintain: return "Limiting to \(snapshot.band.lower)–\(snapshot.band.upper)%"
        case .topUp: return "Topping up to 100%"
        case .discharge: return "Discharging to \(snapshot.band.upper)%"
        }
    }
    /// What the pack is doing right now, measured from the firmware rather than
    /// inferred from the last command, so a control that silently stopped shows.
    var flowDescription: String {
        guard let plugged = snapshot.pluggedIn else { return "Power source unknown" }
        if let mA = snapshot.chargeCurrent, mA > 0 {
            let amps = Double(mA) / 1000
            if let mV = snapshot.batteryVoltage, mV > 0 {
                return String(format: "Charging · %.2f A (%.1f W)", amps, amps * Double(mV) / 1000)
            }
            return String(format: "Charging · %.2f A", amps)
        }
        if plugged && snapshot.adapterEnabled == false { return "Running from the battery · cable connected" }
        if plugged { return "Power connected · not charging" }
        return "On battery"
    }
    /// True while MenuSprite itself is holding the adapter off.
    var runningOnBatteryByChoice: Bool { snapshot.mode == .discharge && snapshot.adapterEnabled == false }
    func setSaver(_ on: Bool) {
        saverEnabled = on; aboveLimitHold = nil
        preferences.set(on, forKey: "power.saverEnabled")
        lastSaverAttempt = nil
        if usesSystemLimit {
            if !on { setTopUp(false); setDischarge(false); writeSystemLimit(100) } else { reconcileLimit(force: true) }
            return
        }
        if on { battery(.maintain) } else { stopBattery() }
    }
    /// Choosing a ceiling keeps the resume level a fixed step below it, and re-applies
    /// immediately when the limit is already running so the menu needs no second click.
    func setLimit(_ upper: Int) {
        let upper = min(100, max(21, upper))
        band.upper = upper
        band.lower = min(band.lower, upper - 1)
        if band.lower < 20 { band.lower = 20 }
        if upper > 20 { band.lower = min(band.lower, upper - 1) }
        settingsChanged()
        lastSaverAttempt = nil
        if usesSystemLimit {
            // Choosing a limit ends a top up; a discharge already running carries on to the new limit.
            setTopUp(false)
            if !saverEnabled { saverEnabled = true; preferences.set(true, forKey: "power.saverEnabled") }
            reconcileLimit(force: true); return
        }
        if saverEnabled || snapshot.mode != .off { battery(snapshot.mode == .off ? .maintain : snapshot.mode) }
    }
    /// Re-applies a saved limit once conditions allow it — after a relaunch, a wake or a
    /// reconnected adapter. Throttled so a persistent refusal cannot become a retry loop.
    private func resumeSaverIfPossible() {
        guard !usesSystemLimit, saverEnabled, snapshot.mode == .off, canRequestBattery, band.valid else { return }
        if let last = lastSaverAttempt, Date().timeIntervalSince(last) < 30 { return }
        lastSaverAttempt = Date()
        battery(.maintain)
    }
    func battery(_ mode: BatteryMode) {
        if usesSystemLimit {
            switch mode {
            case .maintain: setSaver(true)
            case .topUp: toggleTopUp()
            case .discharge: toggleDischarge()
            case .off: setSaver(false)
            }
            return
        }
        let allowed = mode == .discharge ? canRequestDischarge : canRequestBattery
        let reason = mode == .discharge ? dischargeReason : batteryRequestReason
        guard allowed, band.valid else { notice = reason ?? "Turn on power controls, connect power and turn off the other battery controller first."; return }
        settingsChanged(); send(.init(.battery,mode:mode,band:band))
    }
    func stopBattery() { send(.init(.stopBattery)) }
    /// Low Power Mode, switched through the helper; macOS announces the change itself
    /// (`NSProcessInfoPowerStateDidChange`), so the battery item redraws from the real state.
    var lowPowerEnabled: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    /// The installed helper rejected a command this build sends: it needs reinstalling.
    private(set) var helperOutdated = false
    // MARK: Fans
    /// Why the fans cannot be controlled from here, or nil when they can.
    var fanControlReason: String? {
        if !helperInstalled { return helperState == .off ? "Power controls are off. Turn them on to control the fans." : helperReason }
        if helperOutdated { return Self.outdatedText }
        return nil
    }
    /// Holds every fan at a percentage of its maximum, or hands them back to macOS.
    func setFans(_ target: FanTarget) {
        guard FanPolicy.valid(target) else { return }
        guard fanControlReason == nil || helperOutdated else { notice = fanControlReason; NSSound.beep(); return }
        fanTarget = target
        preferences.set(target.percent, forKey:"power.fanPercent")
        if busy { fanWriteWaiting = true; return }
        send(.init(.fans))
    }
    /// Off-screen renders only: show the page as it looks with the helper in `state`, reading the battery
    /// but sending nothing.
    func previewHelper(_ state: PowerHelperState) {
        guard Self.offline else { return }
        helperState = state; helperCheckedAt = Date()
        refresh()
        if helperInstalled { snapshot.helperConnected = true; helperStatus = "Connected" }
    }
    /// Off-screen renders only: show a fan state without sending anything.
    func previewFans(_ target: FanTarget, held: Bool) {
        guard Self.offline else { return }
        fanTarget = target; snapshot.helperConnected = true; snapshot.fanTarget = held ? target : .automatic
    }
    /// What the helper reports it is actually holding, which can differ from what was asked.
    var fanStatus: String {
        if let reason = fanControlReason { return reason }
        guard let percent = fanTarget.percent else { return "macOS is managing the fans" }
        if snapshot.helperConnected && snapshot.fanTarget == nil { return Self.outdatedText }
        guard snapshot.fanTarget == fanTarget else { return snapshot.error.map { "Not applied · \($0)" } ?? "Applying…" }
        return percent == 100 ? "Full blast · until you choose Automatic" : "Held at \(percent)% · until you choose Automatic"
    }
    func toggleLowPower() {
        guard helperInstalled else {
            notice = "Low Power Mode is switched through MenuSprite’s power helper. Turn on power controls first."
            NSSound.beep(); return
        }
        send(.init(.lowPower, lowPower: !lowPowerEnabled))
    }
    /// Run from the battery with the cable in through the adapter switch — independent of the
    /// charge limit, down to the chosen level, then hand the adapter back.
    func runOnBattery() {
        guard canRequestDischarge, band.valid else { notice = dischargeReason ?? "Running on battery is unavailable."; return }
        settingsChanged(); send(.init(.battery,mode:.discharge,band:band))
    }

    // MARK: macOS charge limit

    /// The level macOS should hold right now.
    /// Without the helper macOS takes only its own 80–100% steps, so sailing (which picks arbitrary
    /// levels) applies only with it, and a hold above the limit is the step at or above the level.
    var desiredSystemLimit: Int {
        if topUpActive { return 100 }
        if helperInstalled { return sailTarget.limit }
        guard isHoldingAboveLimit, let percent = heldPercent else { return band.upper }
        return min(100, (percent + 4) / 5 * 5)
    }
    private var sailTarget: (limit: Int, recharging: Bool) {
        Sailing.target(limit: band.upper, band: sailingBand, percent: heldPercent, recharging: sailRecharging, drain: dischargeActive)
    }
    /// The pack's level as powerd measures it, which the shown percentage runs ahead of.
    private var policyPercent: Int? { chargeLevel ?? snapshot.percent }
    private var heldPercent: Int? { aboveLimitHold ?? policyPercent }
    /// Plugged in above the limit with no discharge asked for: the cable runs the Mac and the pack stays put.
    var isHoldingAboveLimit: Bool {
        saverEnabled && !topUpActive && !dischargeActive && snapshot.pluggedIn == true && (policyPercent ?? 0) > band.upper
    }
    /// macOS has MenuSprite's value but powerd still charges under the previous one; it switches
    /// at the next whole percent (about two minutes at this Mac's charge rate).
    var limitWaitsForNextStep: Bool {
        guard let enforced, let systemLimit, enforced.limit != systemLimit else { return false }
        return (snapshot.chargeCurrent ?? 0) > 0 || (batteryAmperage ?? 0) > 50
    }
    /// Inside the band: macOS is told to hold the current level rather than top up.
    var isSailing: Bool {
        saverEnabled && !topUpActive && snapshot.pluggedIn == true && sailTarget.limit < band.upper
    }
    /// The pack giving power means something for the MagSafe light. Heavy work borrowing from it inside
    /// the sailing range does not count; Discharge, or a level below that range, does.
    var ledShowsDrain: Bool {
        Sailing.isRealDrain(discharging: dischargeActive || runningOnBatteryByChoice, limit: saverEnabled ? band.upper : nil,
                            band: sailingBand, percent: policyPercent)
    }
    /// macOS is running the Mac from its battery to reach the limit, cable connected.
    var isDraining: Bool {
        // powerd compares its limit with the pack's own level, not the shown one.
        guard snapshot.pluggedIn == true, let percent = policyPercent else { return false }
        // powerd re-registers its policy after a change and briefly records none; fall back to
        // the limit PowerUI reports and the measured current rather than calling that "holding".
        // Its record also lags PowerUI by several seconds after a change, so a record that
        // disagrees with PowerUI is treated as stale.
        if let enforced, systemLimit == nil || enforced.limit == systemLimit { return enforced.drain && percent > enforced.limit }
        guard let systemLimit else { return false }
        return percent > systemLimit && (batteryAmperage ?? 0) < -50
    }
    /// Why the level is climbing past the limit. Nothing is wrong, and nothing here can stop it.
    var calibrationNote: String? {
        macOSCalibrating && saverEnabled ? "macOS is calibrating the battery: it charges to 100% and ignores every limit until that finishes. Your \(band.upper)% limit then applies again." : nil
    }
    /// What the pack and macOS are doing, in the words every surface uses.
    var limitStatus: String {
        guard usesSystemLimit else { return chargeStatus }
        if let batteryConflict { return "\(batteryConflict) is also running" }
        if let calibrationNote { return calibrationNote }
        guard saverEnabled else { return systemLimit.map { $0 < 100 ? "macOS limit \($0)% · not managed by MenuSprite" : "Charge limit off" } ?? "Charge limit off" }
        let target = desiredSystemLimit
        if let systemLimit, systemLimit != target { return "Applying \(target)%… macOS reports \(systemLimit)%" }
        if limitWaitsForNextStep, let percent = snapshot.percent, target <= percent + 1 {
            return "\(target)% set · macOS applies it at the next 1% step"
        }
        guard snapshot.pluggedIn == true, let percent = snapshot.percent else { return "Limit \(band.upper)% · held by macOS when plugged in" }
        if topUpActive { return percent >= 100 ? "Topped up · \(band.upper)% returns when unplugged" : "Topping up to 100%" }
        if isHoldingAboveLimit { return "Holding \(percent)% · above your \(band.upper)% limit, Discharge runs it down" }
        // Above the target macOS drains to it; powerd's record can lag a change by seconds, so the
        // level alone decides the words rather than a stale record.
        let level = policyPercent ?? percent
        if isDraining || level > target { return "Discharging to \(target)% · cable connected" }
        if isSailing { return "Sailing · holding \(percent)%, charges below \(band.upper - sailingBand)%" }
        if (snapshot.chargeCurrent ?? 0) > 0 { return "Charging to \(target)%" }
        return level < target ? "Plugged in · below \(target)%" : "Holding \(percent)%"
    }
    /// Where the bar's marker and the menu-bar tick belong: the limit macOS is enforcing.
    var activeCeiling: Int? {
        guard usesSystemLimit else { return snapshot.controlCeiling }
        // The user's limit, not the level sailing is holding at this moment.
        guard saverEnabled, !topUpActive, band.upper < 100 else { return nil }
        return band.upper
    }
    func toggleTopUp() { setTopUp(!topUpActive); if topUpActive { setDischarge(false) }; reconcileLimit(force: true) }
    /// Discharge drains to the limit; pressing it again stops and holds the level reached.
    func toggleDischarge() {
        guard usesSystemLimit else { battery(snapshot.mode == .discharge ? .maintain : .discharge); return }
        setTopUp(false)
        setDischarge(!dischargeActive)
        if dischargeActive && !saverEnabled { saverEnabled = true; preferences.set(true, forKey: "power.saverEnabled") }
        reconcileLimit(force: true)
    }
    var canDischargeToLimit: Bool {
        usesSystemLimit && canSetLimit && snapshot.pluggedIn == true && !topUpActive && (snapshot.percent ?? 0) > band.upper
    }
    func setSailing(_ band: Int) {
        sailingBand = max(0, min(20, band)); preferences.set(sailingBand, forKey:"power.sailing")
        reconcileLimit(force: true)
    }
    func setLEDControl(_ on: Bool) {
        ledControl = on; preferences.set(on, forKey: "power.magsafeLED")
        send(.init(.status))
        if !on { disconnectIfIdle() }
    }
    // Only a real change restarts the hold: choosing a limit calls setTopUp(false) every time.
    private func setTopUp(_ on: Bool) { if on != topUpActive { aboveLimitHold = nil }; topUpActive = on; preferences.set(on, forKey: "power.topUp") }
    private func setDischarge(_ on: Bool) { if on != dischargeActive { aboveLimitHold = nil }; dischargeActive = on; preferences.set(on, forKey: "power.discharge") }
    private func readLimitState() {
        let limit = MSPowerUI.currentLimit()
        systemLimit = limit > 0 ? limit : nil
        enforced = EnforcedChargeLimit.current()
        let chargingState = MSPowerUI.chargingStateName()
        macOSCalibrating = chargingState == "ChargingUpForGauging"
        macOSManagesCharging = chargingState.map { state in
            ["Gaug", "Optimi", "Engaged", "Paused", "Hold", "Limit", "Inhibit"].contains { state.localizedCaseInsensitiveContains($0) }
        } ?? false
        batteryAmperage = BatteryHardware().batteryFlow()?.amperage
        chargeLevel = BatteryHardware.stateOfCharge()
    }
    /// Keeps macOS's limit on MenuSprite's target. Runs on launch, wake, plug and every power
    /// event; it only writes when the two differ, and never when MenuSprite's limit is off, so
    /// a limit chosen in System Settings is left alone until the user turns MenuSprite's on.
    func reconcileLimit(force: Bool = false) {
        guard usesSystemLimit else { return }
        if snapshot.pluggedIn == false && (topUpActive || dischargeActive) { setTopUp(false); setDischarge(false) }
        // A discharge ends at the limit; from there sailing takes over.
        if dischargeActive, let percent = policyPercent, percent <= band.upper { setDischarge(false) }
        guard saverEnabled, batteryConflict == nil else { aboveLimitHold = nil; return }
        readLimitState()
        // macOS ignores the limit while it calibrates; writing would only chase the climbing level.
        // The first power event after it ends sets the hold where the level landed.
        if macOSCalibrating { aboveLimitHold = nil; return }
        aboveLimitHold = Sailing.hold(current: aboveLimitHold, percent: policyPercent, pluggedIn: snapshot.pluggedIn,
                                      above: !topUpActive && !dischargeActive && (policyPercent ?? 0) > band.upper)
        let sail = sailTarget
        if sail.recharging != sailRecharging { sailRecharging = sail.recharging; preferences.set(sail.recharging, forKey:"power.sailRecharging") }
        // macOS does not charge on battery, so there is nothing to hold; the plug-in event writes.
        if snapshot.pluggedIn != true && !force { return }
        let target = desiredSystemLimit
        // PowerUI reports a write a second or two late, so right after one the value actually
        // sent is the truth; comparing with the stale report let a queued change go unsent.
        let recent = lastLimitWrite.flatMap { Date().timeIntervalSince($0.at) < 15 ? $0.value : nil }
        guard (recent ?? systemLimit) != target else {
            // PowerUI agrees; make sure powerd does too, once its record has had time to catch up.
            if let last = lastLimitWrite, Date().timeIntervalSince(last.at) < 40 { return }
            if enforced?.limit != target { verifyEnforced() }
            return
        }
        if !force, let last = lastLimitWrite, last.value == target, Date().timeIntervalSince(last.at) < 30 { return }
        writeSystemLimit(target)
    }
    private func writeSystemLimit(_ value: Int) {
        // Recorded only once it is really sent; a write deferred behind a busy helper is re-derived later.
        if busy { limitWriteWaiting = true; return }
        lastLimitWrite = (value, Date())
        if MSPowerUI.isEnabled() == 0 { _ = MSPowerUI.enable() }
        let accepted = MSPowerUI.availableLimits().map(\.intValue)
        // Every write goes through the helper when it is installed, so PowerUIAgent always sees a
        // preference change; PowerUI's API is the fallback for the values it accepts, and 100.
        if (!helperInstalled || value == 100), accepted.contains(value), (try? MSPowerUI.setLimit(value)) != nil {
            notice = nil; checkLimitSoon(); return
        }
        guard helperInstalled else {
            notice = "macOS accepts only 80–100% in 5% steps on its own. Turn on power controls for \(value)%."
            return
        }
        // At 100 PowerUIAgent's limit is off and it ignores the stored preference, and turning it
        // back on restores macOS's own saved value (80), not ours. Bring it back on at a value it
        // accepts first, then write ours (measured 25 Sep: 100 → 55 alone never took; 80 → 55 did).
        if MSPowerUI.currentLimit() >= 100, let floor = accepted.min() { _ = try? MSPowerUI.setLimit(floor) }
        send(.init(.chargeLimit, limit: value))
        checkLimitSoon()
    }
    /// PowerUIAgent applies a change a moment after it is written.
    /// PowerUI can report MenuSprite's value while powerd still enforces an older policy — seen
    /// after the limit was turned off and on, and re-writing the same value does not refresh it.
    /// Only a *changed* stored value reaches powerd, so a stuck policy is nudged one step up and,
    /// once PowerUI reports the step, written back (measured 25 Sep: 56 then 55 cleared it).
    private func verifyEnforced() {
        // A check scheduled by an earlier write must not act on a newer one still settling.
        if let last = lastLimitWrite, Date().timeIntervalSince(last.at) < 30 { return }
        readLimitState()
        let target = desiredSystemLimit
        guard usesSystemLimit, saverEnabled, snapshot.pluggedIn == true, target < 100, systemLimit == target,
              enforced?.limit != target, helperInstalled, !busy else { return }
        // While charging, PowerUIAgent hands a new limit to powerd only at the next 1% step
        // (measured 25 Sep, several times); a nudge cannot hurry it and would only rewrite.
        guard !limitWaitsForNextStep else { return }
        if let lastNudge, Date().timeIntervalSince(lastNudge) < 120 {
            notice = "macOS reports \(target)% but is enforcing \(enforced.map { "\($0.limit)%" } ?? "no limit"). Retrying shortly."
            return
        }
        lastNudge = Date()
        lastLimitWrite = (target + 1, Date())
        send(.init(.chargeLimit, limit: target + 1))
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in MainActor.assumeIsolated { self?.reconcileLimit(force: true) } }
    }
    /// powerd's record catches up several seconds later, so the state is read again then too.
    private func checkLimitSoon() {
        limitCheck?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated {
            guard let self else { return }
            self.readLimitState()
            if self.saverEnabled, self.systemLimit != self.desiredSystemLimit {
                self.notice = "macOS did not take \(self.desiredSystemLimit)% (it reports \(self.systemLimit.map { "\($0)%" } ?? "no limit")). Turn power controls off and on again in Power Controls if this persists."
            }
            for delay in [6.0, 14.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in MainActor.assumeIsolated { self?.readLimitState() } }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in MainActor.assumeIsolated { self?.verifyEnforced() } }
        }}
        limitCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: item)
    }
    /// The user turning the limit off in the menu, as opposed to a sleep or unplug stopping it.
    func stopSaver() { setSaver(false) }
    private func connected() -> NSXPCConnection {
        if let connection { return connection }
        let c = NSXPCConnection(machServiceName:PowerIdentity.service,options:.privileged)
        c.setCodeSigningRequirement(PowerIdentity.helperRequirement)
        c.remoteObjectInterface = NSXPCInterface(with:PowerHelperProtocol.self)
        let id = ObjectIdentifier(c)
        c.invalidationHandler = { @Sendable [weak self] in Task { @MainActor in
            // Only the connection this handler belongs to: a newer one may already have replaced it.
            guard let self, self.connection.map(ObjectIdentifier.init) ?? id == id else { return }
            self.connection = nil; self.snapshot.helperConnected = false
        } }
        c.interruptionHandler = { @Sendable [weak self] in Task { @MainActor in self?.snapshot.helperConnected = false; self?.helperStatus = "Helper connection interrupted; recovery runs in the helper" } }
        c.resume(); connection = c; return c
    }
    /// Set by the off-screen render harnesses: nothing may reach the helper (a saved fan speed would apply).
    static var offline = false
    private func send(_ request: PowerRequest, quiet: Bool = false) {
        guard !Self.offline else { return }
        guard helperInstalled else { return }
        guard !refreshing || request.action != .status else { return }
        var request = request
        request.led = ledControl
        request.ledDraining = ledShowsDrain
        request.fans = fanTarget
        let wroteLimit = request.action == .chargeLimit
        let switchedLowPower = request.action == .lowPower || request.action == .fans || request.action == .clearExternalSleepDisable
            || request.action == .allowCharging || request.action == .releaseFans
        let isCommand = request.action != .status && request.action != .heartbeat
        if isCommand {
            // A limit asked for mid-command is not dropped: the latest target is re-applied
            // when the helper answers (dragging right after changing sailing hit this).
            guard !busy else { if request.action == .chargeLimit { limitWriteWaiting = true }; return }
            busy = true
        }
        refreshing = true
        let c = connected()
        let proxy = c.remoteObjectProxyWithErrorHandler { @Sendable [weak self] error in
            let message = error.localizedDescription
            Task { @MainActor in self?.refreshing = false; if isCommand { self?.busy = false }; self?.helperStatus = "Unavailable: \(message)"; self?.snapshot.helperConnected = false; self?.connection?.invalidate(); self?.connection = nil }
        } as? PowerHelperProtocol
        guard let data = try? JSONEncoder().encode(request) else { refreshing = false; if isCommand { busy = false }; return }
        proxy?.perform(data) { @Sendable [weak self] data in Task { @MainActor in
            guard let self else { return }; self.refreshing = false; if isCommand { self.busy = false }
            if isCommand && self.fanWriteWaiting {
                self.fanWriteWaiting = false
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.send(.init(.fans)) } }
            }
            if isCommand && self.limitWriteWaiting {
                self.limitWriteWaiting = false
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.reconcileLimit(force: true) } }
            }
            guard let response = try? JSONDecoder().decode(PowerSnapshot.self,from:data) else { self.notice = "Invalid helper response"; return }
            let lidChanged = response.lidActive != self.snapshot.lidActive
            self.snapshot = response; self.helperStatus = "Connected · signed MenuSprite helper"
            if lidChanged || (self.awake && self.lidClosed && !response.lidActive) {
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.reconcileLid() } }
            }
            self.helperCapability = (response.chargeSupported, response.dischargeSupported, response.capability)
            // A helper older than this build rejects commands it does not know.
            if switchedLowPower { self.helperOutdated = response.error == "Invalid request" }
            self.notice = response.error == "Invalid request" && isCommand
                ? Self.outdatedText
                : response.error
            if isCommand, !quiet, response.error != nil { NSSound.beep() }
            if switchedLowPower { self.refreshLocal(); self.updateExternal(force: true) }
            if response.mode != .off || response.lidActive || response.ledControl == true || response.fanTarget?.isManual == true {
                if self.heartbeat == nil {
                    self.heartbeat = Timer.scheduledTimer(withTimeInterval:20,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.send(.init(.heartbeat)) } }
                    self.heartbeat?.tolerance = 2
                }
                if self.heartbeatActivity == nil {
                    self.heartbeatActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "MenuSprite power controls are holding a setting")
                }
            } else {
                self.heartbeat?.invalidate(); self.heartbeat = nil
                self.endHeartbeatActivity()
                self.resumeSaverIfPossible()
                if wroteLimit { self.readLimitState() }
                if !self.saverEnabled || self.snapshot.mode != .off || self.usesSystemLimit { self.disconnectIfIdle() }
            }
        }}
    }
    private func endHeartbeatActivity() {
        if let heartbeatActivity { ProcessInfo.processInfo.endActivity(heartbeatActivity) }
        heartbeatActivity = nil
    }
    private func disconnectIfIdle() {
        if !pageOpen && snapshot.mode == .off && !snapshot.lidActive && !ledControl && !fanTarget.isManual { connection?.invalidate(); connection = nil; snapshot.helperConnected = false }
    }
    /// The helper rejected a command this build sends. The bundled helper is replaced with the app, so
    /// only the old Terminal-installed one, or an old process still running after an update, does this.
    static let outdatedText = "The power helper is older than this MenuSprite. Choose Update power helper, or quit and reopen MenuSprite."
    // MARK: Turning the helper on and off
    private var approvalDeadline: Date?
    private var approvalTimer: Timer?
    /// Registers the bundled helper, moving the old Terminal-installed one out of the way first.
    /// Only ever called from a click: launching MenuSprite never registers or prompts.
    func enableHelper() {
        if helperState == .needsApproval { PowerHelperInstall.openApproval(); waitForApproval(); return }
        if helperState == .on {
            // An old helper process outlived an app update. Letting go makes it hand back and exit
            // (main.swift), and launchd starts the bundled one on the next request.
            guard helperOutdated else { refresh(); return }
            connection?.invalidate(); connection = nil; snapshot.helperConnected = false; helperOutdated = false
            // It exits 10 s after losing its connection (main.swift); reconnecting sooner would keep it.
            notice = "Restarting the power helper…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in MainActor.assumeIsolated { self?.helperBecameAvailable() } }
            return
        }
        if helperState == .legacy {
            // The old helper restores everything when its one connection goes; the new one is re-sent
            // the saved fan speed and limit once it answers.
            connection?.invalidate(); connection = nil; snapshot.helperConnected = false
            do { try PowerHelperInstall.removeLegacy() }
            catch { notice = error.localizedDescription; updateHelperState(force: true); refreshLocal(); return }
            helperOutdated = false
        }
        do { helperState = try PowerHelperInstall.enable() }
        catch { notice = "macOS did not register the power helper: \(error.localizedDescription)"; updateHelperState(force: true); refreshLocal(); return }
        if helperState == .needsApproval {
            PowerHelperInstall.openApproval()
            notice = "In System Settings, allow MenuSprite under “Allow in the Background” (macOS asks for your password). MenuSprite notices by itself."
            waitForApproval()
        } else { helperBecameAvailable() }
    }
    /// Polled only while the person is on their way through System Settings, for at most five minutes.
    private func waitForApproval() {
        approvalDeadline = Date().addingTimeInterval(300)
        guard approvalTimer == nil else { return }
        approvalTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            self.updateHelperState(force: true); self.refreshLocal()
            if self.helperState == .on { self.stopWaitingForApproval(); self.helperBecameAvailable() }
            else if self.helperState != .needsApproval || Date() > (self.approvalDeadline ?? .distantPast) { self.stopWaitingForApproval() }
        }}
    }
    private func stopWaitingForApproval() { approvalTimer?.invalidate(); approvalTimer = nil; approvalDeadline = nil }
    private func helperBecameAvailable() {
        notice = nil; helperCapability = nil
        adoptSystemLimitOnce()
        refresh()
        resumeSaverIfPossible(); reconcileLimit(force: true)
    }
    /// Hands everything back and unregisters. The saved choices stay for the next time it is turned on.
    func disableHelper() {
        guard helperState == .on || helperState == .needsApproval else { return }
        heartbeat?.invalidate(); heartbeat = nil; endHeartbeatActivity()
        connection?.invalidate(); connection = nil; snapshot.helperConnected = false
        // The helper hands the fans back when it goes; a saved manual speed must not return by itself
        // the next time power controls are turned on.
        fanTarget = .automatic; preferences.removeObject(forKey:"power.fanPercent")
        Task { @MainActor in
            do { try await PowerHelperInstall.disable() } catch { notice = "macOS did not turn the power helper off: \(error.localizedDescription)" }
            stopWaitingForApproval(); helperCapability = nil; updateHelperState(force: true)
            snapshot.mode = .off; snapshot.lidActive = false; snapshot.fanTarget = nil
            refreshLocal()
        }
    }
    func shutdown() {
        powerHistory.flush()
        expiry?.cancel(); heartbeat?.invalidate(); endHeartbeatActivity(); releaseAssertions(); lidDimmer.stop()
        // Invalidating the sole authenticated connection tells the helper to restore.
        connection?.invalidate(); connection = nil
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(),powerSource,.defaultMode) }
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer); NotificationCenter.default.removeObserver(observer) }
        for observer in distributed { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
