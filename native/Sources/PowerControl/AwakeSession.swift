import Foundation

/// Saved Keep Awake state across MenuSprite restarts and Mac reboots.
/// `manual` records whether the user had an active Keep Awake session; `deadline` is nil for an
/// indefinite session or the wall-clock expiry for a timed session.
public struct AwakePersistence: Codable, Equatable, Sendable {
    public var manual: Bool
    public var deadline: Date?
    public init(manual: Bool, deadline: Date? = nil) {
        self.manual = manual; self.deadline = deadline
    }
}

public struct AwakeSession: Sendable {
    public private(set) var manual = false
    public private(set) var deadline: Date?
    public private(set) var sleeping = false
    public var sessionActive = true
    public init() {}
    public var persistence: AwakePersistence { AwakePersistence(manual: manual, deadline: deadline) }
    public mutating func start(duration: TimeInterval, now: Date = Date()) {
        manual = true; deadline = duration > 0 ? now.addingTimeInterval(duration) : nil
    }
    /// Restores a saved manual session after an app restart or reboot.
    /// Returns true if the session is still active; an expired timed session is discarded.
    @discardableResult
    public mutating func restore(_ saved: AwakePersistence, now: Date = Date()) -> Bool {
        guard saved.manual else { return false }
        if let end = saved.deadline, now >= end { cancelManual(); return false }
        manual = true; deadline = saved.deadline; return true
    }
    public mutating func cancelManual() { manual = false; deadline = nil }
    public mutating func expire(now: Date = Date()) {
        if let deadline, now >= deadline { cancelManual() }
    }
    /// A sleep pauses the session; it does not end it. The app ends a timed one on wake if its time passed.
    public mutating func sleep() { sleeping = true }
    public mutating func wake() { sleeping = false }
    public func pauseReason(locked: Bool, pauseWhenLocked: Bool, acOnly: Bool, externalPower: Bool?) -> String? {
        if sleeping { return "Paused during sleep" }
        if !sessionActive { return "Paused in an inactive user session" }
        if locked && pauseWhenLocked { return "Paused while locked" }
        if acOnly && externalPower != true { return "Waiting for power" }
        return nil
    }
}
