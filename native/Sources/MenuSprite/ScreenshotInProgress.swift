import AppKit
import CoreGraphics

/// A screenshot being taken: macOS's own (⇧⌘3/4/5) or a capture app. Its crosshair, toolbar and overlay
/// are another app's windows, so the boards' outside-click and app-switch dismissal would read the first
/// click of a screenshot as the user leaving and close the very board being captured.
@MainActor
enum ScreenshotInProgress {
    /// Built-in macOS screenshot UI processes that only run during capture (and briefly for the corner preview).
    static let appleCaptureBundleIDs: Set<String> = [
        "com.apple.screencaptureui", "com.apple.screenshot.launcher", "com.apple.Screenshot",
    ]
    /// Third-party capture apps that stay running in the background and have normal editor/history/status windows.
    /// Only their high-layer capture overlays count as an active screenshot — never their normal windows or status items.
    static let thirdPartyCaptureBundleIDs: Set<String> = [
        "com.engaze.screenroll", "pl.maketheweb.cleanshotx", "cc.ffitch.shottr",
    ]
    static let bundleIDs: Set<String> = appleCaptureBundleIDs.union(thirdPartyCaptureBundleIDs)
    /// A capture ends by handing the front back to another app and only then takes the picture
    /// (Screenroll reactivates the previous app as its overlay closes), so app-switch dismissal
    /// must outlive that brief handover.
    static let grace: TimeInterval = 2
    /// Maximum age of `seenAt` that can start a post-capture grace period on app-switch;
    /// prevents a screenshot taken a minute ago from blocking dismissal later.
    static let maxGraceReach: TimeInterval = 15
    private static var seenAt: Date?
    /// When a check first found the capture gone; the grace runs from here for app-switch handovers.
    private static var endedAt: Date?

    static func isAppleCaptureApp(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier else { return false }
        return appleCaptureBundleIDs.contains(id)
    }

    static func isThirdPartyCaptureApp(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier else { return false }
        return thirdPartyCaptureBundleIDs.contains(id) || id.hasPrefix("com.TechSmith.Snagit")
    }

    static func isCaptureApp(_ app: NSRunningApplication?) -> Bool {
        isAppleCaptureApp(app) || isThirdPartyCaptureApp(app)
    }

    /// True ONLY when a screenshot overlay is actively on screen right now (no post-capture grace window).
    /// Used for explicit user mouse-down clicks outside a board so clicks are never eaten after a screenshot ends.
    static var isActiveNow: Bool {
        let now = Date()
        if isAppleCaptureApp(NSWorkspace.shared.frontmostApplication) || captureOverlayOnScreen() {
            seenAt = now
            endedAt = nil
            return true
        }
        // An explicit click after the overlay is gone means the user is done capturing.
        seenAt = nil
        endedAt = nil
        return false
    }

    /// True while a capture overlay is on screen right now, or for a brief grace window after it just closed
    /// so the previous app reactivating right before the shutter fires does not dismiss the board.
    static var isInProgress: Bool {
        let now = Date()
        if isAppleCaptureApp(NSWorkspace.shared.frontmostApplication) || captureOverlayOnScreen() {
            seenAt = now
            endedAt = nil
            return true
        }
        guard let seen = seenAt, now.timeIntervalSince(seen) < maxGraceReach else {
            seenAt = nil; endedAt = nil
            return false
        }
        let ended = endedAt ?? now
        endedAt = ended
        if now.timeIntervalSince(ended) < grace { return true }
        seenAt = nil; endedAt = nil
        return false
    }

    /// Pure window-classification predicate: returns true only for a visible, non-status-bar overlay window
    /// that represents an active screenshot selection/crosshair/toolbar, never a normal editor window,
    /// small floating thumbnail, hidden sentinel, or menu-bar status item on any display.
    static func isCaptureOverlayWindow(layer: Int, alpha: Double, bounds: CGRect?, isAppleCapture: Bool,
                                       statusLayer: Int, normalLayer: Int) -> Bool {
        guard alpha > 0.01, let bounds else { return false }
        guard bounds.width >= 30, bounds.height >= 30 else { return false }
        // Menu-bar status items sit at statusLayer on every display (regardless of Y offset).
        guard layer != statusLayer else { return false }
        // Normal app windows (editor, history roll, settings) sit at or below normalLayer.
        guard layer > normalLayer else { return false }
        if isAppleCapture {
            // macOS ⇧⌘4/⇧⌘5 overlays sit above statusLayer, or the ⇧⌘5 toolbar is wide (>= 300 pt).
            // The small post-screenshot corner thumbnail (~160×100 at floating layer) is excluded.
            return layer > statusLayer || bounds.width >= 300 || bounds.height >= 200
        }
        // Third-party capture apps: floating pinned thumbnails sit at floating level (<= statusLayer);
        // active capture dimmers/crosshairs/overlays sit above statusLayer.
        return layer > statusLayer && bounds.width >= 200 && bounds.height >= 40
    }

    private static func captureOverlayOnScreen() -> Bool {
        var pidIsApple: [pid_t: Bool] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if isAppleCaptureApp(app) { pidIsApple[app.processIdentifier] = true }
            else if isThirdPartyCaptureApp(app) { pidIsApple[app.processIdentifier] = false }
        }
        guard !pidIsApple.isEmpty,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        let normalLayer = Int(CGWindowLevelForKey(.normalWindow))
        return windows.contains { window in
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let isApple = pidIsApple[pid] else { return false }
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
            let rect = (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            return isCaptureOverlayWindow(layer: layer, alpha: alpha, bounds: rect, isAppleCapture: isApple,
                                          statusLayer: statusLayer, normalLayer: normalLayer)
        }
    }
}
