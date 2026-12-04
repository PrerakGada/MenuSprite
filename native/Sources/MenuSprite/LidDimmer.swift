import CoreGraphics
import Foundation
import IOKit

/// Closed-lid mode disables sleep, and with sleep disabled macOS keeps the built-in panel lit under
/// a closed lid: heat and wasted power for nothing anyone can see. While closed-lid mode holds and
/// "Dim the display to zero" is on, this turns the built-in display's brightness to zero when the lid
/// closes and puts it back when the lid opens.
///
/// The brightness to restore is saved in preferences, so a quit, crash or sleep with the lid shut
/// still gets it back the next time the lid is seen open. The lid is read from the power manager's
/// `AppleClamshellState` every two seconds, only while closed-lid mode holds or a level is owed back.
@MainActor final class LidDimmer {
    private static let savedKey = "power.lidSavedBrightness"
    private let preferences: UserDefaults
    /// DisplayServices calls can block, so they never run on the main thread.
    private let queue = DispatchQueue(label: "in.prerakgada.MenuSprite.lid-dimmer", qos: .utility)
    private var timer: Timer?
    private var dimming = false
    private var working = false

    init(preferences: UserDefaults) { self.preferences = preferences }

    private var saved: Double? { preferences.object(forKey: Self.savedKey) as? Double }

    /// `active`: closed-lid mode is holding the Mac awake and dimming is on.
    func update(active: Bool) {
        dimming = active
        let needed = active || saved != nil
        if needed && timer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !needed {
            timer?.invalidate(); timer = nil
        }
        if needed { check() }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func check() {
        guard !working, let closed = Self.lidClosed() else { return }
        let saved = self.saved, dimming = self.dimming
        if closed && !dimming && saved == nil { return }
        if !closed && saved == nil { if !dimming { stop() }; return }
        working = true
        queue.async { [weak self] in
            var store: Double?? = .none   // .some(nil) clears the saved level
            if let display = Self.builtInDisplay() {
                if closed && dimming {
                    let level = DisplayServicesBrightness.level(of: display)
                    if saved == nil, let level, level > 0.001 { store = .some(level) }
                    // Also re-applied if macOS (auto-brightness) raised it again while shut.
                    if let level, level > 0.001 { _ = DisplayServicesBrightness.setLevel(0, of: display) }
                } else if !closed, let saved {
                    if DisplayServicesBrightness.setLevel(saved, of: display) { store = .some(nil) }
                }
            }
            let result = store
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.working = false
                    if case .some(let value) = result {
                        if let value { self.preferences.set(value, forKey: Self.savedKey) }
                        else { self.preferences.removeObject(forKey: Self.savedKey) }
                    }
                    if !self.dimming && self.saved == nil { self.stop() }
                }
            }
        }
    }

    /// Nil on a Mac without a lid or when the state cannot be read.
    nonisolated static func lidClosed() -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { if root != 0 { IOObjectRelease(root) } }
        guard root != 0,
              let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Bool else { return nil }
        return value
    }

    nonisolated static func builtInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}
