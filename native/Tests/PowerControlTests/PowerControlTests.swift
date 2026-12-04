import Foundation
import Testing
@testable import PowerControl

@Test func chargeBandHysteresis() throws {
    let band = ChargeBand(lower:50,upper:55)
    for percent in 0...100 {
        for allowed in [false,true] {
            let d = try #require(BatteryPolicy.decide(mode:.maintain,band:band,percent:percent,chargingAllowed:allowed))
            #expect(d.adapter && d.mode == .maintain)
            #expect(d.charge == (percent <= 50 ? true : (percent >= 55 ? false : allowed)))
        }
    }
}
@Test func topUpReturnsToLimitWithoutForcedDischarge() throws {
    let band = ChargeBand()
    for percent in 20..<100 {
        let d = try #require(BatteryPolicy.decide(mode:.topUp,band:band,percent:percent,chargingAllowed:false))
        #expect(d.mode == .topUp && d.adapter && d.charge)
    }
    let done = try #require(BatteryPolicy.decide(mode:.topUp,band:band,percent:100,chargingAllowed:true))
    #expect(done.mode == .maintain && done.adapter && !done.charge)
}
@Test func dischargeReconnectsAtLimit() throws {
    let band = ChargeBand()
    for percent in 56...100 {
        let d = try #require(BatteryPolicy.decide(mode:.discharge,band:band,percent:percent,chargingAllowed:true))
        #expect(d.mode == .discharge && !d.adapter && !d.charge)
    }
    let done = try #require(BatteryPolicy.decide(mode:.discharge,band:band,percent:55,chargingAllowed:false))
    #expect(done.mode == .maintain && done.adapter && !done.charge)
}
@Test func unknownAndInvalidInputsCannotChooseAWritingDecision() {
    for band in [ChargeBand(lower:55,upper:55),.init(lower:90,upper:50),.init(lower:19,upper:55),.init(lower:20,upper:101)] {
        #expect(BatteryPolicy.decide(mode:.maintain,band:band,percent:50,chargingAllowed:true) == nil)
    }
    for percent in [-1,101] { #expect(BatteryPolicy.decide(mode:.maintain,band:.init(),percent:percent,chargingAllowed:true) == nil) }
    #expect(BatteryPolicy.decide(mode:.off,band:.init(),percent:55,chargingAllowed:true) == nil)
}
@Test func requestRejectsUnknownCommands() {
    #expect((try? JSONDecoder().decode(PowerRequest.self,from:Data("{\"action\":\"writeSMC\"}".utf8))) == nil)
}

private final class FakeHardware: PowerHardware {
    var values: [String:[UInt8]] = ["CHTE":[0,0,0,0],"CHIE":[0]]
    var percent = 82
    var plugged: Bool? = true
    var failOn: String?
    var writes: [String] = []
    func read(_ key: String) -> [UInt8]? { values[key] }
    func snapshot() -> PowerSnapshot {
        var s = PowerSnapshot(); s.percent = percent; s.pluggedIn = plugged
        s.chargeSupported = true; s.dischargeSupported = true
        s.chargingAllowed = values["CHTE"] == [0,0,0,0]
        return s
    }
    func chargeValues(allow: Bool) -> [String:[UInt8]] { ["CHTE":[allow ? 0 : 1,0,0,0]] }
    func adapterValues(allow: Bool) -> [String:[UInt8]] { ["CHIE":[allow ? 0 : 8]] }
    func writeControl(_ key: String, _ bytes: [UInt8]) throws {
        if failOn == key { failOn = nil; throw PowerFailure("Injected failure") }
        values[key] = bytes; writes.append(key)
    }
}
private func recoveryURL() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    return dir.appendingPathComponent("recovery.json")
}
@Test @MainActor func partialHardwareWriteFailureRestoresOriginalValues() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,_ in "" })
    h.failOn = "CHIE"
    let response = c.handle(.init(.battery,mode:.discharge))
    #expect(response.mode == .off && response.error != nil)
    #expect(h.values == ["CHTE":[0,0,0,0],"CHIE":[0]])
    #expect(!c.needsRecovery)
}
@Test @MainActor func crashRecoveryAndExternalChangesArePreserved() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    let first = PowerController(hardware:h,recoveryURL:url,execute:{ _,_ in "" })
    #expect(first.handle(.init(.battery,mode:.discharge)).mode == .discharge)
    first.timer?.invalidate() // Simulate a crash; leave the journal and hardware intact.
    let recovered = PowerController(hardware:h,recoveryURL:url,execute:{ _,_ in "" })
    #expect(!recovered.needsRecovery)
    #expect(h.values == ["CHTE":[0,0,0,0],"CHIE":[0]])
    _ = recovered.handle(.init(.battery,mode:.maintain))
    h.values["CHTE"] = [0,0,0,0] // Another controller took over.
    let before = h.writes.count
    try recovered.restoreAll()
    #expect(h.writes.count == before) // No write over a value MenuSprite no longer owns.
    recovered.timer?.invalidate()
}
@Test @MainActor func watchdogAndUnplugRestoreControls() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,_ in "" })
    _ = c.handle(.init(.battery,mode:.discharge))
    c.lastHeartbeat = -.infinity; c.tick()
    #expect(c.mode == .off && !c.needsRecovery && h.values["CHIE"] == [0])
    #expect(c.lastError == PowerController.disconnected)
    // The app being heard from again ends the notice; a wake starts a fresh window.
    #expect(c.handle(.init(.heartbeat)).error == nil)
    c.lastHeartbeat = -.infinity; c.didWake(); c.tick()
    #expect(c.lastError == nil)
    _ = c.handle(.init(.battery,mode:.discharge)); h.plugged = false; c.tick()
    #expect(c.mode == .off && !c.needsRecovery && h.values["CHIE"] == [0])
}
@Test @MainActor func existingSleepDisableIsNeverClaimedOrCleared() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    var writes = 0
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,args in
        if args == ["-g"] { return "SleepDisabled 1" }
        writes += 1; return ""
    })
    let response = c.handle(.init(.startLid))
    #expect(!response.lidActive && response.error != nil)
    try c.restoreAll()
    #expect(writes == 0)
}
@Test @MainActor func closedLidRestoresOnlyItsOwnSetting() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    var disabled = false
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,args in
        if args == ["-g"] { return "SleepDisabled \(disabled ? 1 : 0)" }
        if args.first == "disablesleep" { disabled = args.last == "1" }
        return ""
    })
    #expect(c.handle(.init(.startLid)).lidActive && disabled)
    c.lastHeartbeat = -.infinity; c.tick()
    #expect(!disabled && !c.needsRecovery)
}

@Test @MainActor func closedLidFollowsTheAppNotTheCable() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    var disabled = false, writes = 0
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,args in
        if args == ["-g"] { return "SleepDisabled \(disabled ? 1 : 0)" }
        if args.first == "disablesleep" { disabled = args.last == "1"; writes += 1 }
        return ""
    })
    // On battery it starts, with no deadline of its own (0 = until the app stops it).
    h.plugged = false; h.percent = 40
    #expect(c.handle(.init(.startLid, duration: 0)).lidActive && disabled)
    c.tick(); #expect(disabled)
    // Asked again (a reconnect or a wake) while holding it: no error, nothing rewritten.
    let again = c.handle(.init(.startLid, duration: 0))
    #expect(again.lidActive && again.error == nil && writes == 1)
    // A cable that reads as unknown never drops it; a nearly flat battery does.
    h.plugged = nil; c.tick(); #expect(disabled)
    h.plugged = false; h.percent = 5; c.tick(); #expect(!disabled && !c.needsRecovery)
    // And it will not start that low.
    #expect(!c.handle(.init(.startLid, duration: 0)).lidActive && !disabled)
    // A deadline the app asks for still ends it.
    h.plugged = true; h.percent = 80
    #expect(c.handle(.init(.startLid, duration: 60)).lidActive)
    c.deadline = Date().addingTimeInterval(-1); c.tick(); #expect(!disabled)
}

@Test @MainActor func unknownOriginalFirmwareStateIsNeverOverwritten() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    h.values["CHTE"] = [9,0,0,0]
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,_ in "" })
    let result = c.handle(.init(.battery,mode:.maintain))
    #expect(result.mode == .off && result.error != nil && h.writes.isEmpty)
    #expect(h.values["CHTE"] == [9,0,0,0])
}
@Test @MainActor func corruptRecoveryJournalBlocksControlAndRemoval() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    try Data("broken".utf8).write(to:url)
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,_ in "" })
    let result = c.handle(.init(.battery,mode:.discharge))
    #expect(result.recoveryPending && result.error != nil && h.writes.isEmpty)
    #expect(throws:PowerFailure.self) { try c.restoreAll() }
    #expect(try String(contentsOf:url,encoding:.utf8) == "broken")
}

@Test @MainActor func failedUpdateOfAnOwnedValueStillRestoresOriginal() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
    let c = PowerController(hardware:h,recoveryURL:url,execute:{ _,_ in "" })
    _ = c.handle(.init(.battery,mode:.maintain))
    #expect(h.values["CHTE"] == [1,0,0,0])
    h.failOn = "CHTE"
    let response = c.handle(.init(.battery,mode:.topUp))
    #expect(response.mode == .off && response.error != nil)
    #expect(h.values["CHTE"] == [0,0,0,0] && !c.needsRecovery)
}

@Test func displayedCeilingDistinguishesTopUpAndInactiveTarget() {
    var snapshot = PowerSnapshot()
    #expect(snapshot.controlCeiling == nil)
    snapshot.mode = .maintain
    #expect(snapshot.controlCeiling == 55)
    snapshot.mode = .topUp
    #expect(snapshot.controlCeiling == 100)
    snapshot.mode = .discharge
    #expect(snapshot.controlCeiling == 55)
}

// MARK: - Adapter-only firmware
//
// Nebula (M5 Max, macOS 27) publishes CHIE as the only writable charge-related
// SMC key: every charge-inhibit candidate is present but read-only, so a charge
// limit cannot be held while an on-demand discharge still can.

/// Presence is not capability. A key can be readable and refuse every write.
@Test func onlyWritableKeysCountAsControls() {
    #expect(BatteryHardware.KeyInfo(size: 1, attributes: 0xd4).writable)   // CHIE, proven by a real write
    #expect(!BatteryHardware.KeyInfo(size: 1, attributes: 0x94).writable)  // CHIB/CHIC, refused with 0x86
    #expect(!BatteryHardware.KeyInfo(size: 1, attributes: 0x84).writable)
    #expect(!BatteryHardware.KeyInfo(size: 4, attributes: 0x95).writable)
}

@Test func adapterOnlyFirmwareSaysWhatItCanAndCannotDo() {
    let adapterOnly = BatteryHardware.capability(charge: [], adapter: "CHIE")
    #expect(adapterOnly.contains("CHIE"))
    #expect(adapterOnly.contains("battery"))
    #expect(BatteryHardware.capability(charge: [], adapter: nil) == "Charge control unavailable for this firmware")
    #expect(BatteryHardware.capability(charge: ["CHTE"], adapter: "CHIE").contains("CHTE / CHIE"))
}

private final class AdapterOnlyHardware: PowerHardware {
    var values: [String:[UInt8]] = ["CHIE":[0]]
    var percent = 90
    var plugged = true
    var writes: [String] = []
    func read(_ key: String) -> [UInt8]? { values[key] }
    func snapshot() -> PowerSnapshot {
        var s = PowerSnapshot(); s.percent = percent; s.pluggedIn = plugged
        s.chargeSupported = false          // no writable charge-inhibit key
        s.dischargeSupported = true        // the adapter switch exists
        s.adapterEnabled = values["CHIE"] == [0]
        return s
    }
    func chargeValues(allow: Bool) -> [String:[UInt8]] { [:] }
    func adapterValues(allow: Bool) -> [String:[UInt8]] { ["CHIE":[allow ? 0 : 8]] }
    func writeControl(_ key: String, _ bytes: [UInt8]) throws { values[key] = bytes; writes.append(key) }
}

@Test @MainActor func dischargeRunsWithoutAnyChargeKey() throws {
    let h = AdapterOnlyHardware(), url = try recoveryURL()
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _,_ in "" })
    _ = c.handle(.init(.battery, mode: .discharge, band: .init(lower: 50, upper: 55)))
    #expect(c.snapshot().mode == .discharge)
    #expect(h.values["CHIE"] == [8], "the adapter must actually be switched off")
    #expect(c.snapshot().error == nil)
}

/// Reaching the target hands control back instead of settling into a band this
/// firmware has no way to hold.
@Test @MainActor func dischargeStopsAtTheTargetOnAdapterOnlyFirmware() throws {
    let h = AdapterOnlyHardware(), url = try recoveryURL()
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _,_ in "" })
    _ = c.handle(.init(.battery, mode: .discharge, band: .init(lower: 50, upper: 55)))
    #expect(h.values["CHIE"] == [8])
    h.percent = 55
    c.tick()
    #expect(c.snapshot().mode == .off)
    #expect(h.values["CHIE"] == [0], "the adapter must be reconnected at the target")
}

@Test @MainActor func aChargeLimitIsRefusedWhenNoChargeKeyExists() throws {
    let h = AdapterOnlyHardware(), url = try recoveryURL()
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _,_ in "" })
    let s = c.handle(.init(.battery, mode: .maintain, band: .init(lower: 50, upper: 55)))
    #expect(s.mode == .off)
    #expect(s.error?.contains("charge limit") == true)
    #expect(h.writes.isEmpty, "nothing may be written for a control the firmware cannot run")
}

/// Asking to discharge to a level already reached is a no-op, not an adapter cut.
@Test @MainActor func dischargeBelowTheTargetIsRefused() throws {
    let h = AdapterOnlyHardware(), url = try recoveryURL()
    h.percent = 40
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _,_ in "" })
    let s = c.handle(.init(.battery, mode: .discharge, band: .init(lower: 30, upper: 55)))
    #expect(s.mode == .off)
    #expect(h.writes.isEmpty)
}

@Test func lowPowerRequestsRoundTripAndOlderRequestsStillDecode() throws {
    let request = try JSONDecoder().decode(PowerRequest.self, from: JSONEncoder().encode(PowerRequest(.lowPower, lowPower: true)))
    #expect(request.action == .lowPower && request.lowPower == true)
    // An app older than this control sends no `lowPower` key at all.
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PowerRequest(.status))) as! [String: Any]
    json.removeValue(forKey: "lowPower")
    #expect(try JSONDecoder().decode(PowerRequest.self, from: JSONSerialization.data(withJSONObject: json)).lowPower == nil)
}

@Test @MainActor func explicitClearExternalSleepDisableResetsLeftoverStateAndAllowsStartLid() throws {
    let h = FakeHardware(), url = try recoveryURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var disabled = true
    var pmsetCalls: [[String]] = []
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _, args in
        pmsetCalls.append(args)
        if args == ["-g"] { return "SleepDisabled \(disabled ? 1 : 0)" }
        if args == ["disablesleep", "0"] { disabled = false; return "" }
        if args == ["disablesleep", "1"] { disabled = true; return "" }
        return ""
    })

    // Automatic startLid still refuses an external SleepDisabled 1 without touching pmset.
    let blocked = c.handle(.init(.startLid, duration: 0))
    #expect(!blocked.lidActive && blocked.sleepDisabled == true && blocked.error != nil)
    #expect(!pmsetCalls.contains(["disablesleep", "0"]))

    // Explicit user-confirmed reset clears SleepDisabled 1 and restores normal sleep.
    let cleared = c.handle(.init(.clearExternalSleepDisable))
    #expect(!cleared.lidActive && cleared.sleepDisabled == false && cleared.error == nil)
    #expect(pmsetCalls.contains(["disablesleep", "0"]))

    // Afterwards, MenuSprite can cleanly take ownership of closed-lid mode.
    let owned = c.handle(.init(.startLid, duration: 0))
    #expect(owned.lidActive && owned.sleepDisabled == true && owned.error == nil)
    try c.restoreAll()
    #expect(!disabled)
}
