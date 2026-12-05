import Foundation

/// Power settings that are on although MenuSprite did not set them, typically left behind by another
/// utility (Amphetamine, AlDente, batt, Macs Fan Control, TG Pro…) that was deleted while its setting
/// was still active. They outlive the app: macOS has no switch for them, and MenuSprite's own controls
/// refuse to fight a setting they do not own, so without this the Mac stays stuck. Each one is cleared
/// only when the person clicks, never automatically.
public struct ExternalOverrides: Equatable, Sendable {
    /// `pmset disablesleep 1` (`SleepDisabled 1`) that MenuSprite's closed-lid mode is not holding.
    public var sleepDisabled = false
    /// The firmware's charge or adapter switch is off while MenuSprite controls neither and macOS has
    /// no reason of its own (its charge limit, calibration) to hold the battery there.
    public var chargingBlocked = false
    /// A fan is in the firmware's forced mode and MenuSprite is not the one holding it.
    public var fansForced = false

    public init(sleepDisabled: Bool = false, chargingBlocked: Bool = false, fansForced: Bool = false) {
        self.sleepDisabled = sleepDisabled; self.chargingBlocked = chargingBlocked; self.fansForced = fansForced
    }

    public var any: Bool { sleepDisabled || chargingBlocked || fansForced }
    public var count: Int { [sleepDisabled, chargingBlocked, fansForced].filter { $0 }.count }

    /// Whether the firmware's charging block belongs to someone other than MenuSprite and macOS.
    /// - Parameters:
    ///   - menuSpriteMode: the helper's battery mode; anything but `.off` is MenuSprite's own hold.
    ///   - menuSpriteHolds: MenuSprite's own discharge, top up or a recovery in progress.
    ///   - macOSLimit: the limit macOS enforces (or reports); within 2 points of it the block is macOS's.
    ///   - macOSBusy: macOS is calibrating the gauge, or otherwise managing charging itself.
    public static func chargingBlocked(pluggedIn: Bool?, chargingAllowed: Bool?, adapterEnabled: Bool?, percent: Int?,
                                       menuSpriteMode: BatteryMode, menuSpriteHolds: Bool,
                                       macOSLimit: Int?, macOSBusy: Bool) -> Bool {
        guard pluggedIn == true, menuSpriteMode == .off, !menuSpriteHolds, !macOSBusy else { return false }
        guard chargingAllowed == false || adapterEnabled == false else { return false }
        if let limit = macOSLimit, limit < 100 {
            // At or near its own limit macOS stops charging (and may run from the battery above it).
            guard let percent, percent < limit - 2 else { return false }
        }
        return true
    }

    /// Whether some fan is forced by something other than MenuSprite.
    public static func fansForced(_ fans: [FanState], menuSpriteHolds: Bool) -> Bool {
        !menuSpriteHolds && fans.contains { $0.controllable && $0.manual }
    }

    /// `SleepDisabled` from `pmset -g` output; nil when the line is missing.
    public static func sleepDisabled(pmset text: String) -> Bool? {
        for line in text.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0.isWhitespace })
            if fields.count == 2, fields[0] == "SleepDisabled" { return fields[1] == "1" }
        }
        return nil
    }
}
