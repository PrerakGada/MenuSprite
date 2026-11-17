import Foundation

/// Whether something is an app the person is using or work the Mac does by itself. Grouping only: it
/// never changes which processes an app owns. Finer categories were removed on 1 Nov 2026 (Prerak:
/// "work, chat and those things are not accurate").
public enum PowerSide: String, Sendable, Codable {
    case foreground, background
}

/// The one Info.plist fact classification needs. Read once per bundle path.
public struct BundleFacts: Sendable, Equatable {
    public let identifier: String?
    /// `LSUIElement` or `LSBackgroundOnly`: a menu-bar or background agent, with no Dock icon.
    public let agent: Bool
    public init(identifier: String?, agent: Bool) { self.identifier = identifier; self.agent = agent }
    public static func read(bundlePath: String) -> BundleFacts? {
        let url = URL(fileURLWithPath: bundlePath).appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        func flag(_ key: String) -> Bool {
            if let value = plist[key] as? Bool { return value }
            if let value = plist[key] as? NSNumber { return value.boolValue }
            if let value = plist[key] as? String { return value == "1" || value.lowercased() == "true" || value.lowercased() == "yes" }
            return false
        }
        return BundleFacts(identifier: plist["CFBundleIdentifier"] as? String, agent: flag("LSUIElement") || flag("LSBackgroundOnly"))
    }
}

public enum PowerSides {
    static let devRoots: Set<String> = ["Developer", "Projects", "projects", "repos", "GitHub", "DeveloperProjects"]
    static func isDevelopmentPath(_ path: String) -> Bool {
        let markers = ["/Xcode.app/", "/Xcode-beta.app/", "/CommandLineTools/", "/.nvm/", "/.bun/", "/.cargo/", "/.rustup/",
                       "/.pyenv/", "/.volta/", "/fvm/", "/flutter/", "/homebrew/", "/.local/share/mise/", "/go/bin/"]
        return markers.contains { path.contains($0) }
    }
    static func inDevelopmentFolder(_ directory: String?) -> Bool {
        guard let directory else { return false }
        let parts = directory.split(separator: "/").map(String.init)
        return parts.count >= 3 && parts[0] == "Users" && devRoots.contains(parts[2])
    }
    /// An app with a Dock presence is foreground, and so is what the person started from a terminal:
    /// Claude Code, a virtual machine, a runtime or a tool. Everything else is the Mac's own background.
    public static func classify(_ consumer: MemoryConsumer, facts: BundleFacts?) -> PowerSide {
        if consumer.id == ClaudeCode.groupID || consumer.id == ClaudeCode.serviceID || consumer.id.hasPrefix(ClaudeCode.sessionPrefix) { return .foreground }
        if consumer.bundlePath != nil {
            return facts?.agent == true || facts?.identifier == "in.prerakgada.MenuSprite" ? .background : .foreground
        }
        for process in consumer.processes {
            if ProcessPresentation.isVirtualMachine(process.executablePath) { return .foreground }
            if ProcessPresentation.runtime(name: process.name, path: process.executablePath) != nil { return .foreground }
            if isDevelopmentPath(process.executablePath) || inDevelopmentFolder(process.context?.workingDirectory) { return .foreground }
        }
        return .background
    }
}

/// Where the Mac's measured system power goes, for the right side of the power flow: always the same
/// few pills in the same order, so the column never reshuffles. Every figure is a reading: app CPU
/// energy, then the rest of the system figure. Nothing is scaled to fit.
public struct PowerBreakdown: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// The foreground app drawing the most, all its processes combined.
        case app(id: String, iconPath: String?, symbol: String)
        case otherApps
        case background
        /// System power CPU energy does not account for: display, GPU, memory, radios and the macOS
        /// processes MenuSprite may not read, plus the adapter's conversion losses and USB accessories.
        case restOfMac
        /// No per-app readings yet: the whole system figure.
        case system
    }
    public struct Entry: Sendable, Equatable, Identifiable {
        public let kind: Kind
        public let title: String
        public let watts: Double
        public init(kind: Kind, title: String, watts: Double) { self.kind = kind; self.title = title; self.watts = watts }
        public var id: String {
            switch kind {
            case .app(let id, _, _): "app:" + id
            case .otherApps: "others"
            case .background: "background"
            case .restOfMac: "rest"
            case .system: "system"
            }
        }
    }
    public let entries: [Entry]
    /// Sum of the app CPU energy behind the app pills.
    public let attributed: Double
    /// An app at this draw stands out in the list.
    public static let heavyWatts = 2.0
    public static let otherAppsTitle = "Other apps"
    public static let backgroundTitle = "Background"
    public static let restTitle = "Display & system"
    public init(entries: [Entry], attributed: Double) { self.entries = entries; self.attributed = attributed }
    /// `rows` are the ranked top-level consumers with their CPU watts. With no rows the system
    /// figure stays whole, as before per-app readings arrive.
    public static func make(system: Double?, outside: Double?, rows: [ProcessConsumerRate], side: (MemoryConsumer) -> PowerSide) -> PowerBreakdown {
        let live = rows.filter { $0.value.isFinite && $0.value > 0 }
        guard !live.isEmpty else {
            return PowerBreakdown(entries: system.map { [Entry(kind: .system, title: "System", watts: $0)] } ?? [], attributed: 0)
        }
        var foreground: [ProcessConsumerRate] = [], background = 0.0
        for row in live { if side(row.consumer) == .foreground { foreground.append(row) } else { background += row.value } }
        foreground.sort { $0.value > $1.value }
        let attributed = live.reduce(0) { $0 + $1.value }
        var entries: [Entry] = []
        if let top = foreground.first {
            let presentation = top.consumer.presentation
            entries.append(Entry(kind: .app(id: top.id, iconPath: presentation.iconBundlePath, symbol: presentation.symbol), title: presentation.title, watts: top.value))
        }
        entries.append(Entry(kind: .otherApps, title: otherAppsTitle, watts: foreground.dropFirst().reduce(0) { $0 + $1.value }))
        entries.append(Entry(kind: .background, title: backgroundTitle, watts: background))
        if let system { entries.append(Entry(kind: .restOfMac, title: restTitle, watts: max(0, system - attributed + max(0, outside ?? 0)))) }
        return PowerBreakdown(entries: entries, attributed: attributed)
    }
}
