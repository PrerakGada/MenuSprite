import AppKit
import SwiftUI

/// Everything about the left strip in one place: on or off, what pointing at it does, what lies under the
/// sprites and the Screen Recording that makes the wallpaper exact. Used compact in the hub's Sprites card
/// and in full on the Sprites window's Left strip page. Spec: `docs/left-strip.md`.
struct LeftStripControls: View {
    @ObservedObject private var placement = SpritePlacement.shared
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 18) {
            Toggle(isOn: $placement.enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the left strip").font(.system(size: compact ? 12 : 13, weight: .semibold))
                    if !compact {
                        Text("Sprites sit over the front app's menus, so the right side keeps its room. Off puts them back on the right; they return when it is on again.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .toggleStyle(.switch).controlSize(compact ? .small : .regular)
            .accessibilityIdentifier("left-strip-enabled")

            Group {
                if placement.enabled && placement.leftCount == 0 {
                    Text(compact
                         ? "No sprites are on the left strip yet. Move one below or from Left strip settings."
                         : "No sprites are on the left strip yet — pick Left on any sprite below to move it there.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                section("Under the sprites") {
                    Picker("Under the sprites", selection: $placement.background) {
                        ForEach(SpritePlacement.Background.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .accessibilityIdentifier("left-strip-background")
                    if placement.background == .wallpaper { ScreenRecordingNote(compact: compact) }
                }
                section("Pointing at the strip") {
                    Picker("Pointing at the strip", selection: $placement.reveal) {
                        ForEach(SpritePlacement.Reveal.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.radioGroup).labelsHidden()
                    if placement.reveal == .hover {
                        let delays = SpritePlacement.hoverDelays.contains(placement.hoverDelay)
                            ? SpritePlacement.hoverDelays
                            : (SpritePlacement.hoverDelays + [placement.hoverDelay]).sorted()
                        Picker("Menus after resting for", selection: $placement.hoverDelay) {
                            ForEach(delays, id: \.self) { Text("\($0.formatted()) s").tag($0) }
                        }
                        .fixedSize()
                    }
                }
            }
            .disabled(!placement.enabled)
            .opacity(placement.enabled ? 1 : 0.5)
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: compact ? 11 : 13, weight: compact ? .medium : .semibold))
                .foregroundStyle(compact ? .secondary : .primary)
            content()
        }
    }
}

/// Whether the Wallpaper background can be exact, and the one button that asks for Screen Recording.
/// MenuSprite never asks for it on its own; the status is re-read whenever MenuSprite comes forward,
/// because the grant is made in System Settings.
struct ScreenRecordingNote: View {
    var compact = false
    @State private var allowed = CGPreflightScreenCaptureAccess()
    @State private var asked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if allowed {
                Label("Screen Recording is on: the strip matches any wallpaper exactly and follows it after every unlock.", systemImage: "checkmark.circle.fill")
                    .labelStyle(NoteLabel(tint: .green))
            } else {
                Label("Needs Screen Recording to match any wallpaper. Without it the strip uses the wallpaper's picture file, and shows glass for Aerials and pictures whose file is gone.", systemImage: "exclamationmark.circle.fill")
                    .labelStyle(NoteLabel(tint: .orange))
                if !compact {
                    Text("MenuSprite reads only the wallpaper and macOS's shading behind the menu bar, never an app's windows: after an app switch or unlock, and every 30 seconds. Nothing is recorded or kept beyond that strip of pixels.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button(asked ? "Open Screen Recording settings" : "Allow Screen Recording…") { allow() }
                        .controlSize(compact ? .small : .regular)
                        .accessibilityIdentifier("left-strip-screen-recording")
                    if asked {
                        Text("Turn on MenuSprite there; macOS then reopens it.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onAppear { allowed = CGPreflightScreenCaptureAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            allowed = CGPreflightScreenCaptureAccess()
        }
    }

    /// The first time, macOS shows its own prompt; after that it only answers no, so the settings pane opens.
    private func allow() {
        PanelInteraction.hold(for: 3)
        if !asked {
            asked = true
            allowed = CGRequestScreenCaptureAccess()
            if allowed { return }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct NoteLabel: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.foregroundStyle(tint)
            configuration.title.font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The Sprites window's Left strip page: the strip's settings and which sprites sit on it.
struct LeftStripPage: View {
    @ObservedObject var store: MonitoringStore
    @ObservedObject private var placement = SpritePlacement.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Left strip").font(.system(size: 20, weight: .semibold, design: .rounded))
                    Text("Use the empty left side of the menu bar for your sprites.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                LeftStripControls()
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sprites on the strip").font(.system(size: 13, weight: .semibold))
                    Text(placement.enabled
                         ? "Drag them on the strip to reorder. A sprite hidden from the menu bar sits nowhere."
                         : "Turn on “Use the left strip” above to place sprites on the left side.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    let sprites = store.sprites
                    if sprites.isEmpty {
                        Text("No sprites yet.").foregroundStyle(.secondary)
                    }
                    ForEach(sprites) { config in
                        HStack(spacing: 10) {
                            Image(systemName: config.symbol).frame(width: 18)
                            Text(config.name).lineLimit(1)
                            if !config.enabled {
                                Text("paused").font(.caption).foregroundStyle(.secondary)
                            } else if !config.showInMenuBar {
                                Text("hidden").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("Side", selection: Binding(get: { placement.isLeft(config.id) }, set: { placement.setLeft(config.id, $0) })) {
                                Text("Left").tag(true)
                                Text("Right").tag(false)
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 110)
                            .disabled(!config.showInMenuBar)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .disabled(!placement.enabled)
                .opacity(placement.enabled ? 1 : 0.5)
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
