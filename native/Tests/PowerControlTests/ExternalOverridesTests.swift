import Foundation
import Testing
@testable import PowerControl

/// Firmware with CHTE (charge) and CHIE (adapter), and two fans, as on Apple Silicon.
private final class LeftoverHardware: PowerHardware {
    var values: [String:[UInt8]] = ["CHTE":[0,0,0,0],"CHIE":[0]]
    var percent = 40
    var plugged: Bool? = true
    var stuckFan: Int?
    var fanStates = [0, 1].map { FanState(index: $0, rpm: 2400, minimum: 2317, maximum: 7826, target: 2400, manual: false, controllable: true) }
    var writes: [String] = []
    func read(_ key: String) -> [UInt8]? { values[key] }
    func snapshot() -> PowerSnapshot {
        var s = PowerSnapshot(); s.percent = percent; s.pluggedIn = plugged
        s.chargeSupported = true; s.dischargeSupported = true
        s.chargingAllowed = values["CHTE"] == [0,0,0,0]
        s.adapterEnabled = values["CHIE"] == [0]
        return s
    }
    func chargeValues(allow: Bool) -> [String:[UInt8]] { ["CHTE":[allow ? 0 : 1,0,0,0]] }
    func adapterValues(allow: Bool) -> [String:[UInt8]] { ["CHIE":[allow ? 0 : 8]] }
    func writeControl(_ key: String, _ bytes: [UInt8]) throws { values[key] = bytes; writes.append(key) }
    func fans() -> [FanState] { fanStates }
    func writeFan(_ index: Int, rpm: Double?) throws {
        if stuckFan == index { return }
        fanStates[index].manual = rpm != nil
        if let rpm { fanStates[index].target = rpm }
    }
}
private func journal() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("recovery.json")
}

@Test func chargingBlockIsALeftoverOnlyWhenNeitherMenuSpriteNorMacOSHoldsIt() {
    func blocked(plugged: Bool? = true, charge: Bool? = false, adapter: Bool? = true, percent: Int? = 40, mode: BatteryMode = .off,
                 holds: Bool = false, limit: Int? = nil, busy: Bool = false) -> Bool {
        ExternalOverrides.chargingBlocked(pluggedIn: plugged, chargingAllowed: charge, adapterEnabled: adapter, percent: percent,
                                          menuSpriteMode: mode, menuSpriteHolds: holds, macOSLimit: limit, macOSBusy: busy)
    }
    #expect(blocked())
    #expect(blocked(charge: true, adapter: false)) // Adapter switched off: the Mac runs from its battery.
    #expect(!blocked(charge: true, adapter: true))
    #expect(!blocked(charge: nil, adapter: nil)) // Firmware without the keys says nothing.
    #expect(!blocked(plugged: false))
    #expect(!blocked(mode: .maintain)) // MenuSprite's own SMC limit.
    #expect(!blocked(holds: true)) // MenuSprite's discharge, top up or recovery.
    #expect(!blocked(busy: true)) // macOS calibrating or managing charging itself.
    // macOS's own limit stops charging at it, and may run from the battery above it.
    #expect(!blocked(percent: 79, limit: 80))
    #expect(!blocked(percent: 90, limit: 80))
    #expect(blocked(percent: 60, limit: 80))
    #expect(blocked(percent: 60, limit: 100))
    #expect(!blocked(percent: nil, limit: 80))
}

@Test func forcedFansAreALeftoverOnlyWhenMenuSpriteIsNotHoldingThem() {
    var fans = [0, 1].map { FanState(index: $0, rpm: 2400, minimum: 2317, maximum: 7826, target: 2400, manual: false, controllable: true) }
    #expect(!ExternalOverrides.fansForced(fans, menuSpriteHolds: false))
    fans[1].manual = true
    #expect(ExternalOverrides.fansForced(fans, menuSpriteHolds: false))
    #expect(!ExternalOverrides.fansForced(fans, menuSpriteHolds: true))
    fans[1].controllable = false
    #expect(!ExternalOverrides.fansForced(fans, menuSpriteHolds: false))
}

@Test func sleepDisabledIsReadFromPmset() {
    #expect(ExternalOverrides.sleepDisabled(pmset: "System-wide power settings:\n SleepDisabled\t\t1\nCurrently in use:\n sleep 1") == true)
    #expect(ExternalOverrides.sleepDisabled(pmset: " SleepDisabled 0") == false)
    #expect(ExternalOverrides.sleepDisabled(pmset: "Currently in use:\n sleep 1") == nil)
    #expect(ExternalOverrides(sleepDisabled: true, fansForced: true).count == 2)
    #expect(!ExternalOverrides().any)
}

@Test @MainActor func allowChargingClearsAnotherAppsBlockAdapterFirst() throws {
    let h = LeftoverHardware(), url = try journal()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    h.values = ["CHTE":[1,0,0,0],"CHIE":[8]] // A removed battery app left both switches off.
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _, _ in "" })
    let response = c.handle(.init(.allowCharging))
    #expect(response.error == nil)
    #expect(h.values == ["CHTE":[0,0,0,0],"CHIE":[0]])
    #expect(h.writes == ["CHIE", "CHTE"])
    #expect(!c.needsRecovery && c.mode == .off)
}

@Test @MainActor func allowChargingRefusesWhileMenuSpritesOwnLimitRunsOrAnotherAppIsOpen() throws {
    let h = LeftoverHardware(), url = try journal()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    h.percent = 80
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _, _ in "" })
    #expect(c.handle(.init(.battery, mode: .maintain, band: .init(lower: 50, upper: 55))).mode == .maintain)
    #expect(h.values["CHTE"] == [1,0,0,0])
    let refused = c.handle(.init(.allowCharging))
    #expect(refused.error != nil && h.values["CHTE"] == [1,0,0,0])
    c.timer?.invalidate()

    let h2 = LeftoverHardware(), url2 = try journal()
    defer { try? FileManager.default.removeItem(at: url2.deletingLastPathComponent()) }
    h2.values["CHTE"] = [1,0,0,0]
    let running = PowerController(hardware: h2, recoveryURL: url2, execute: { _, args in
        args == ["-axo","comm="] ? "/Applications/AlDente Pro.app/Contents/MacOS/AlDente Pro\n" : ""
    })
    #expect(running.handle(.init(.allowCharging)).error != nil)
    #expect(h2.values["CHTE"] == [1,0,0,0])
}

@Test @MainActor func anotherAppsLeftoverBlockIsNeverRestoredWhenMenuSpriteStops() throws {
    let h = LeftoverHardware(), url = try journal()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    h.values["CHTE"] = [1,0,0,0] // Left by a removed app; the level is below the resume point.
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _, _ in "" })
    #expect(c.handle(.init(.battery, mode: .maintain, band: .init(lower: 50, upper: 55))).mode == .maintain)
    #expect(h.values["CHTE"] == [0,0,0,0]) // MenuSprite lets it charge up to the limit.
    _ = c.handle(.init(.stopBattery))
    #expect(h.values["CHTE"] == [0,0,0,0]) // and stopping does not put the leftover block back.
    #expect(!c.needsRecovery)
    c.timer?.invalidate()
}

@Test @MainActor func releaseFansHandsForcedFansBackButNotMenuSpritesOwn() throws {
    let h = LeftoverHardware(), url = try journal()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    h.fanStates[0].manual = true; h.fanStates[0].target = 7826 // A removed fan app left fan 1 at full speed.
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _, _ in "" })
    let released = c.handle(.init(.releaseFans))
    #expect(released.error == nil && h.fanStates.allSatisfy { !$0.manual })

    _ = c.handle(.init(.status, fans: .percent(90)))
    #expect(h.fanStates.allSatisfy { $0.manual })
    let refused = c.handle(.init(.releaseFans, fans: .percent(90)))
    #expect(refused.error != nil && h.fanStates.allSatisfy { $0.manual })
    _ = c.handle(.init(.stopAll))
    c.timer?.invalidate()
}

@Test @MainActor func releaseFansReportsAFanThatStaysForced() throws {
    let h = LeftoverHardware(), url = try journal()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    h.fanStates[1].manual = true; h.stuckFan = 1 // Still being written by a fan app that is running.
    let c = PowerController(hardware: h, recoveryURL: url, execute: { _, _ in "" })
    #expect(c.handle(.init(.releaseFans)).error?.contains("Fan 2") == true)
}
