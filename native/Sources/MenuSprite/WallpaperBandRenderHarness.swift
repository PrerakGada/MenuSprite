import AppKit
import SystemMonitoring

/// The left strip's wallpaper band drawn to PNG files without showing anything: the current desktop
/// picture's band (when its file is readable) and the band of each picture given, placed as Fill Screen.
///
///     MenuSprite --wallpaper-band-render <dir> [picture …]
@MainActor
enum WallpaperBandRenderHarness {
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--wallpaper-band-render"), arguments.indices.contains(index + 1) else { return }
        let directory = URL(fileURLWithPath: arguments[index + 1])
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let screen = NSScreen.main else { print("no screen"); exit(1) }
        let bar = max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
        var report = ["Screen \(screen.frame.size) @\(screen.backingScaleFactor)x, bar \(bar) pt",
                      "Screen Recording: \(CGPreflightScreenCaptureAccess() ? "granted" : "not granted")",
                      "Desktop picture: \(NSWorkspace.shared.desktopImageURL(for: screen)?.path ?? "none")"]
        var sources: [(String, WallpaperBand.FileSource)] = []
        if let url = NSWorkspace.shared.desktopImageURL(for: screen), FileManager.default.isReadableFile(atPath: url.path) {
            let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
            sources.append(("desktop", .init(url: url, fit: .init(scaling: (options[.imageScaling] as? NSNumber)?.intValue,
                                                                  allowClipping: (options[.allowClipping] as? NSNumber)?.boolValue), fill: nil)))
        } else {
            report.append("Desktop picture file unreadable: the strip shows glass unless Screen Recording is allowed")
        }
        for (n, path) in arguments.dropFirst(index + 2).enumerated() where !path.hasPrefix("--") {
            sources.append(("picture-\(n + 1)", .init(url: URL(fileURLWithPath: path), fit: .fill, fill: nil)))
        }
        for (name, source) in sources {
            let start = Date()
            for (label, dark) in [("light", false), ("dark", true)] {
                guard let image = WallpaperBand.render(file: source, screenSize: screen.frame.size, scale: screen.backingScaleFactor,
                                                       barHeight: bar, dark: dark, date: Date()) else { report.append("\(name): unreadable"); break }
                let file = directory.appendingPathComponent("\(name)-\(label).png")
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
                report.append("\(name) \(label): \(image.width)×\(image.height) from \(source.url.lastPathComponent) → \(file.lastPathComponent)")
            }
            report.append("\(name): \(String(format: "%.2f", Date().timeIntervalSince(start))) s for both")
        }
        Task { @MainActor in
            // The settings: the Sprites window's Left strip page and the hub card, light and dark, on a scratch store.
            let store = MonitoringStore(configurationURL: directory.appendingPathComponent("scratch-monitoring.json"))
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                await SpriteStudioRenderHarness.snapshot(LeftStripPage(store: store).frame(width: 700, height: 760),
                                                         appearance: appearance, size: NSSize(width: 700, height: 760),
                                                         to: directory.appendingPathComponent("page-\(name).png"))
                await SpriteStudioRenderHarness.snapshot(HubCard(title: "Left strip") { LeftStripControls(compact: true) }.padding(12).frame(width: 380),
                                                         appearance: appearance, size: NSSize(width: 380, height: 300),
                                                         to: directory.appendingPathComponent("hub-card-\(name).png"))
            }
            report.append("Settings: page-light/dark.png, hub-card-light/dark.png")
            // The exact source, when this process may read the screen (run from a terminal that may).
            if CGPreflightScreenCaptureAccess(), let display = screen.displayID {
                let start = Date()
                if let image = await WallpaperBand.capture(display: display, screenWidth: screen.frame.width,
                                                           scale: screen.backingScaleFactor, barHeight: bar) {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: directory.appendingPathComponent("screen.png"))
                    report.append("screen: \(image.width)×\(image.height) in \(String(format: "%.2f", Date().timeIntervalSince(start))) s → screen.png")
                } else { report.append("screen: capture failed") }
            }
            let text = report.joined(separator: "\n")
            try? text.write(to: directory.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
            print(text)
            exit(0)
        }
        NSApplication.shared.run()
    }
}
