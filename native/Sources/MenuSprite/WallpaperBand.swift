import AppKit
import ImageIO
import ScreenCaptureKit
import SystemMonitoring
import UniformTypeIdentifiers

/// The wallpaper along the top of a screen, where the menu bar sits, so the left strip can lie over the
/// app's menus without looking like a separate thing. macOS 26+ draws the menu bar without a background,
/// so the wallpaper's own pixels there make the strip disappear into the bar.
///
/// Two sources, best first:
/// - **The screen** when MenuSprite already has Screen Recording: the bar's rows of the display without the
///   menu titles, captured on every likely change and every two minutes (about 0.1 s, 0.9 MB kept). Exact for every
///   kind of wallpaper, including Aerials that settle on a new frame at every unlock, shuffles and dynamic
///   HEICs, and it includes the shading macOS lays behind the bar.
///   Screen Recording is never asked for here; the hub's Left strip card offers it.
/// - **The picture file** otherwise (`NSWorkspace.desktopImageURL`): decoded once at the size needed,
///   placed the way the desktop places it, the right picture of a time-of-day HEIC, with the bar's shading
///   imitated (`shadeLikeTheMenuBar`). Not for Aerials,
///   which have no still file, nor for a file that no longer exists.
/// With neither, `band` stays nil and the strip falls back to glass. Spec: `docs/left-strip.md` § Look.
@MainActor
final class WallpaperBand {
    enum Source: String { case screen, file }
    struct Band {
        let image: CGImage
        let display: CGDirectDisplayID
        let scale: CGFloat
        let source: Source
    }

    private(set) var band: Band?
    /// A new band is ready; the strip re-lays itself out.
    var changed: (() -> Void)?
    /// Bumped whenever the wallpaper may have changed: unlock, wake, space or screen change, app switch (15 s apart), every two minutes.
    private var generation = 0
    private var requested: String?
    private var work: Task<Void, Never>?
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            // A space slides in over about half a second; look again once it has settled.
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.invalidate(); self?.invalidate(after: [0.8]) }
            }))
        }
        observers.append((NotificationCenter.default, NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.invalidate() }
        }))
        // Aerials and "change picture when waking or logging in" move on at the lock screen; the desktop
        // settles a moment after the unlock, so look then and once more after it has finished.
        let distributed = DistributedNotificationCenter.default()
        observers.append((distributed, distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.invalidate(); self?.invalidate(after: [1.5, 5.0])
            }
        }))
        // A capture taken while something passed over the desktop (a system dialog dimming the screen, a
        // relaunch after the Screen Recording grant: seen 27 Nov, the strip kept a half-dark copy) must not
        // linger, so look again on app switches, at most every 15 s.
        observers.append((workspace, workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, ProcessInfo.processInfo.systemUptime - self.lastInvalidated >= 15 else { return }
                self.invalidate(after: [0.3])
            }
        }))
        // Shuffles, time-of-day pictures and anything else that changes on its own clock, with no
        // notification to hear. Two small captures every two minutes.
        let timer = Timer(timeInterval: 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.invalidate() } }
        timer.tolerance = 20
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func tearDown() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        timer?.invalidate(); timer = nil
        work?.cancel(); work = nil
        band = nil
    }

    private var lastInvalidated: TimeInterval = 0

    func invalidate() {
        lastInvalidated = ProcessInfo.processInfo.systemUptime
        generation += 1
        changed?()
    }

    private func invalidate(after delays: [Double]) {
        for delay in delays {
            Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(delay)); self?.invalidate() }
        }
    }

    /// Makes sure a band for this screen and bar height is current or on its way. Cheap when nothing changed:
    /// it runs on every strip layout.
    func request(screen: NSScreen, barHeight: CGFloat) {
        guard let display = screen.displayID else { return }
        let key = "\(display)-\(barHeight)-\(generation)"
        guard key != requested else { return }
        requested = key
        let frame = screen.frame, scale = screen.backingScaleFactor
        let file = Self.fileSource(for: screen)
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        work?.cancel()
        work = Task { @MainActor [weak self] in
            var made: Band?
            if CGPreflightScreenCaptureAccess(),
               let image = await Self.capture(display: display, screenWidth: frame.width, scale: scale, barHeight: barHeight) {
                made = Band(image: image, display: display, scale: scale, source: .screen)
            } else if let file {
                let image = await Task.detached(priority: .utility) {
                    Self.render(file: file, screenSize: frame.size, scale: scale, barHeight: barHeight, dark: dark, date: Date())
                }.value
                made = image.map { Band(image: $0, display: display, scale: scale, source: .file) }
            }
            guard let self, !Task.isCancelled, self.requested == key else { return }
            // An unreadable source keeps the last good band rather than flashing to glass, unless it was another screen's.
            if made != nil || self.band?.display != display { self.band = made }
            self.changed?()
        }
    }

    // MARK: The screen

    /// The screen under the menu bar as it would look with no menu titles. On macOS 27 the titles of every
    /// app, and the status items, are drawn by the window server's own "Menubar" window (seen 27 Nov 2026:
    /// leaving out the front app removed nothing; the window's owner is the window server's process, not nil), so the bar's rows are captured once without that window
    /// and MenuSprite's own (the strip), and once with the menu bar but still without MenuSprite. If macOS's
    /// legibility shading belongs to the Menubar window, the bare shot lacks it (on macOS 27.2 it does not: it is
    /// the "underbelly" window, which stays in, and the bare shot matched the screen within 2/255); the second shot gives how
    /// much darker each column really is, and that is laid back on (`WallpaperPlacement.columnShading`).
    /// Run only on a desktop space: in a full-screen space the bar is black and so is the strip.
    nonisolated static func capture(display: CGDirectDisplayID, screenWidth: CGFloat, scale: CGFloat, barHeight: CGFloat) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let target = content.displays.first(where: { $0.displayID == display }) else { return nil }
        let own = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        // Owned by the window server's own process (no bundle ID), at the main menu level. Without it found,
        // a capture would hold the very menu titles the strip hides, so there is no screen band at all.
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let menuBar = content.windows.filter { $0.title == "Menubar" && $0.windowLayer == menuLevel }
        guard !menuBar.isEmpty else { return nil }
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(x: 0, y: 0, width: screenWidth, height: barHeight)
        configuration.width = Int((screenWidth * scale).rounded())
        configuration.height = Int((barHeight * scale).rounded())
        configuration.showsCursor = false
        guard let bare = try? await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: target, excludingWindows: own + menuBar), configuration: configuration) else { return nil }
        guard let bar = try? await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: target, excludingWindows: own), configuration: configuration) else { return bare }
        return shade(bare, like: bar) ?? bare
    }

    /// `bare` darkened column by column to match `bar`, every channel by the same amount, as macOS does.
    nonisolated static func shade(_ bare: CGImage, like bar: CGImage) -> CGImage? {
        let width = bare.width, height = bare.height
        guard bar.width == width, bar.height == height,
              let space = bare.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        func context() -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let bareContext = context(), let barContext = context(),
              let bareData = bareContext.data?.assumingMemoryBound(to: UInt8.self),
              let barData = barContext.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        bareContext.draw(bare, in: rect); barContext.draw(bar, in: rect)
        let count = width * height * 4
        let shading = WallpaperPlacement.columnShading(bare: Array(UnsafeBufferPointer(start: bareData, count: count)),
                                                       bar: Array(UnsafeBufferPointer(start: barData, count: count)),
                                                       width: width, height: height, bytesPerRow: width * 4, channels: (0, 1, 2))
        guard shading.contains(where: { $0 >= 1 }) else { return bare }
        for y in 0..<height {
            for x in 0..<width where shading[x] >= 0.5 {
                let p = bareData + y * width * 4 + x * 4
                for c in 0..<3 { p[c] = UInt8(max(0, Double(p[c]) - shading[x]).rounded()) }
            }
        }
        return bareContext.makeImage()
    }

    // MARK: The picture file

    struct FileSource: Sendable {
        let url: URL
        let fit: WallpaperPlacement.Fit
        let fill: CGColor?
    }

    /// The desktop picture's file and how it is placed, when it is a still picture that exists.
    private static func fileSource(for screen: NSScreen) -> FileSource? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen), url.isFileURL,
              !url.path.contains("/aerials/"),
              let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        let fit = WallpaperPlacement.Fit(scaling: (options[.imageScaling] as? NSNumber)?.intValue,
                                         allowClipping: (options[.allowClipping] as? NSNumber)?.boolValue)
        let fill = (options[.fillColor] as? NSColor)?.usingColorSpace(.sRGB)?.cgColor
        return FileSource(url: url, fit: fit, fill: fill)
    }

    /// The top `barHeight` points of the screen as the desktop draws `file`, at the screen's pixel size.
    /// Only the size needed is decoded, and only the bar's rows are kept.
    nonisolated static func render(file: FileSource, screenSize: CGSize, scale: CGFloat, barHeight: CGFloat, dark: Bool, date: Date) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil) else { return nil }
        let index = pictureIndex(source, dark: dark, date: date)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue else { return nil }
        let placed = WallpaperPlacement.rect(image: (pixelWidth / scale, pixelHeight / scale),
                                             screen: (screenSize.width, screenSize.height), fit: file.fit)
        let needed = min(1, placed.width * scale / pixelWidth)
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((max(pixelWidth, pixelHeight) * needed).rounded(.up)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let picture = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary) else { return nil }
        let width = Int((screenSize.width * scale).rounded()), height = Int((barHeight * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.setFillColor(file.fill ?? CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        // The context holds only the screen's top rows; its origin is bottom-left.
        context.draw(picture, in: CGRect(x: placed.x * scale, y: Double(height) - (placed.y + placed.height) * scale,
                                         width: placed.width * scale, height: placed.height * scale))
        shadeLikeTheMenuBar(context)
        return context.makeImage()
    }

    /// macOS 27 darkens light wallpaper behind the menu bar so its white text stays readable. Measured on
    /// 27 Nov 2026 (macOS 27.2.1) by comparing the screen with the bare wallpaper: every channel drops by
    /// the same amount, about three quarters of how far the pixel's luma is above 110 of 255, and dark
    /// pixels are left alone (192,168,161 → 145,121,114; 49,83,125 unchanged). The screen source needs none
    /// of this; it captures the shading itself.
    private nonisolated static func shadeLikeTheMenuBar(_ context: CGContext) {
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return }
        for row in 0..<context.height {
            let line = data + row * context.bytesPerRow
            for x in 0..<context.width {
                // premultipliedFirst, little-endian host order unspecified: bytes are A R G B.
                let p = line + x * 4
                let r = Double(p[1]), g = Double(p[2]), b = Double(p[3])
                let drop = 0.75 * max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b - 110)
                guard drop > 0 else { continue }
                p[1] = UInt8(max(0, r - drop)); p[2] = UInt8(max(0, g - drop)); p[3] = UInt8(max(0, b - drop))
            }
        }
    }

    /// Which picture of a dynamic HEIC is on the desktop: the time-of-day schedule when it has one, else its
    /// light or dark picture. A sun-position HEIC is placed by the light/dark pair, which is close but not exact.
    private nonisolated static func pictureIndex(_ source: CGImageSource, dark: Bool, date: Date) -> Int {
        guard CGImageSourceGetCount(source) > 1, let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return 0 }
        var plists: [String: [String: Any]] = [:]
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { _, tag in
            if let name = CGImageMetadataTagCopyName(tag) as String?, ["h24", "solar", "apr"].contains(name),
               let text = CGImageMetadataTagCopyValue(tag) as? String, let data = Data(base64Encoded: text),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                plists[name] = plist
            }
            return true
        }
        let count = CGImageSourceGetCount(source)
        func valid(_ index: Int?) -> Int? { index.flatMap { (0..<count).contains($0) ? $0 : nil } }
        if let timed = plists["h24"]?["ti"] as? [[String: Any]] {
            let entries = timed.compactMap { entry -> (time: Double, index: Int)? in
                guard let t = (entry["t"] as? NSNumber)?.doubleValue, let i = (entry["i"] as? NSNumber)?.intValue else { return nil }
                return (t, i)
            }
            let start = Calendar.current.startOfDay(for: date)
            if let index = valid(WallpaperPlacement.timedIndex(entries, dayFraction: date.timeIntervalSince(start) / 86_400)) { return index }
        }
        let pair = (plists["h24"]?["ap"] ?? plists["solar"]?["ap"] ?? plists["apr"]) as? [String: Any]
        return valid((pair?[dark ? "d" : "l"] as? NSNumber)?.intValue) ?? 0
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
}
