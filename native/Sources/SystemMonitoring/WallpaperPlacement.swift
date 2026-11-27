import Foundation

/// Where macOS draws a desktop picture on a screen, and which picture of a dynamic HEIC is showing, so the
/// left strip can paint the wallpaper's own pixels over the app's menus. Pure, so it is tested without a screen.
/// Spec: `docs/left-strip.md` § Look.
public enum WallpaperPlacement {
    /// How the picture is fitted, from `NSWorkspace.desktopImageOptions`.
    public enum Fit: Equatable, Sendable {
        /// Fill Screen: scaled up or down to cover the screen, cropped at the long side.
        case fill
        /// Fit to Screen: scaled to fit inside, the fill colour around it.
        case fit
        /// Stretch to Fill Screen.
        case stretch
        /// Centre: drawn at its own size.
        case centre

        /// `NSImageScaling` raw value and the allow-clipping flag, as `desktopImageOptions` reports them.
        public init(scaling: Int?, allowClipping: Bool?) {
            switch scaling {
            case 1: self = .stretch
            case 2: self = .centre
            case 0: self = .fit
            default: self = (allowClipping ?? true) ? .fill : .fit
            }
        }
    }

    /// The picture's rectangle measured from the screen's top-left corner, in the same units as `screen`.
    public static func rect(image: (width: Double, height: Double), screen: (width: Double, height: Double), fit: Fit) -> (x: Double, y: Double, width: Double, height: Double) {
        guard image.width > 0, image.height > 0 else { return (0, 0, screen.width, screen.height) }
        let size: (Double, Double)
        switch fit {
        case .stretch: return (0, 0, screen.width, screen.height)
        case .centre: size = (image.width, image.height)
        case .fill:
            let scale = max(screen.width / image.width, screen.height / image.height)
            size = (image.width * scale, image.height * scale)
        case .fit:
            let scale = min(screen.width / image.width, screen.height / image.height)
            size = (image.width * scale, image.height * scale)
        }
        return ((screen.width - size.0) / 2, (screen.height - size.1) / 2, size.0, size.1)
    }

    /// The picture of a time-of-day HEIC (`apple_desktop:h24`) showing at `dayFraction` (0 = midnight):
    /// the last entry at or before it, wrapping to the day's last entry before the first one.
    public static func timedIndex(_ entries: [(time: Double, index: Int)], dayFraction: Double) -> Int? {
        let sorted = entries.sorted { $0.time < $1.time }
        guard let last = sorted.last else { return nil }
        return sorted.last(where: { $0.time <= dayFraction })?.index ?? last.index
    }

    /// How much darker the real bar is than the bare capture, per pixel column, from two captures of the
    /// bar's rows: `bare` without the menu bar's own window, `bar` with it. Each column's median luma is
    /// compared, so menu titles (a minority of any column's rows) do not count; the result is smoothed over
    /// `radius` columns and never negative. All zeros when the shading is not in the menu bar's window.
    /// Pixels are 4 bytes; `channels` gives the byte offsets of red, green and blue.
    public static func columnShading(bare: [UInt8], bar: [UInt8], width: Int, height: Int, bytesPerRow: Int,
                                     channels: (Int, Int, Int), radius: Int = 6) -> [Double] {
        guard width > 0, height > 0, bare.count >= bytesPerRow * height, bar.count >= bytesPerRow * height else { return [] }
        func median(_ pixels: [UInt8], _ x: Int) -> Double {
            var lumas = (0..<height).map { y -> Double in
                let i = y * bytesPerRow + x * 4
                return 0.2126 * Double(pixels[i + channels.0]) + 0.7152 * Double(pixels[i + channels.1]) + 0.0722 * Double(pixels[i + channels.2])
            }
            lumas.sort()
            return lumas[lumas.count / 2]
        }
        let raw = (0..<width).map { max(0, median(bare, $0) - median(bar, $0)) }
        return (0..<width).map { x in
            let range = max(0, x - radius)...min(width - 1, x + radius)
            return range.reduce(0) { $0 + raw[$1] } / Double(range.count)
        }
    }
}
