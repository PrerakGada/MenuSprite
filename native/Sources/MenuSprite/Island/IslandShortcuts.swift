import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A global keyboard shortcut: a key code plus Command/Option/Control/Shift.
struct IslandShortcut: Codable, Hashable, Sendable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags.RawValue

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers).intersection([.command, .option, .control, .shift]) }

    var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        return value
    }

    /// "⌃⌥⌘V"-style text.
    var display: String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text + Self.keyName(keyCode)
    }

    static func keyName(_ code: UInt32) -> String {
        switch Int(code) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: break
        }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let layout = unsafeBitCast(data, to: CFData.self)
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = CFDataGetBytePtr(layout).withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { pointer in
            UCKeyTranslate(pointer, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "?" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// Registers global shortcuts with the system's hot-key service. No permission is needed; a shortcut
/// another app already owns simply fails to register and `register` returns false.
@MainActor
final class IslandShortcuts {
    static let shared = IslandShortcuts()
    private struct Entry {
        var shortcut: IslandShortcut
        var action: () -> Void
        var id: UInt32?
        var ref: EventHotKeyRef?
    }
    private var handlers: [UInt32: () -> Void] = [:]
    private var entries: [String: Entry] = [:]
    private var suspendedCount = 0
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    /// Registers (or replaces) the shortcut named `name`. Pass nil to remove it.
    @discardableResult
    func register(_ name: String, _ shortcut: IslandShortcut?, action: @escaping () -> Void) -> Bool {
        unregister(name)
        guard let shortcut else { return true }
        var entry = Entry(shortcut: shortcut, action: action)
        if suspendedCount > 0 {
            entries[name] = entry
            return true
        }
        guard bind(&entry) else { return false }
        entries[name] = entry
        return true
    }

    func unregister(_ name: String) {
        guard let entry = entries.removeValue(forKey: name) else { return }
        unbind(entry)
    }

    /// Temporarily releases active hot-keys while a recorder captures a new combination so an
    /// already-registered shortcut does not intercept its own keys.
    func suspend() {
        suspendedCount += 1
        guard suspendedCount == 1 else { return }
        for (name, var entry) in entries {
            unbind(entry)
            entry.id = nil
            entry.ref = nil
            entries[name] = entry
        }
    }

    func resume() {
        guard suspendedCount > 0 else { return }
        suspendedCount -= 1
        guard suspendedCount == 0 else { return }
        for (name, var entry) in entries {
            if bind(&entry) { entries[name] = entry }
            else { entries[name] = nil }
        }
    }

    private func bind(_ entry: inout Entry) -> Bool {
        installHandler()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D535052), id: id) // "MSPR"
        let status = RegisterEventHotKey(entry.shortcut.keyCode, entry.shortcut.carbonModifiers, hotKeyID, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        entry.id = id
        entry.ref = ref
        handlers[id] = entry.action
        return true
    }

    private func unbind(_ entry: Entry) {
        if let ref = entry.ref { UnregisterEventHotKey(ref) }
        if let id = entry.id { handlers[id] = nil }
    }

    private func installHandler() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let id = hotKey.id
            let shortcuts = Unmanaged<IslandShortcuts>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { shortcuts.handlers[id]?() } }
            return noErr
        }, 1, &spec, context, &eventHandler)
    }
}

/// A small recorder: click, press a combination with at least one of ⌘⌥⌃, and it is saved; ⌫ or × clears.
struct IslandShortcutRecorder: View {
    @Binding var shortcut: IslandShortcut?
    @State private var recording = false
    @State private var monitors: [Any] = []
    @State private var resignObserver: NSObjectProtocol?
    @State private var suppressNextStart = false
    @State private var suppressCleanup: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if suppressNextStart {
                    clearSuppression()
                    return
                }
                recording ? stop() : start()
            } label: {
                Text(recording ? "Type shortcut…" : (shortcut?.display ?? "Record shortcut"))
                    .frame(minWidth: 110)
            }
            if shortcut != nil && !recording {
                Button {
                    shortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear shortcut")
                .accessibilityLabel("Clear shortcut")
            }
        }
        .onDisappear {
            stop()
            clearSuppression()
        }
    }

    private func start() {
        guard !recording else { return }
        clearSuppression()
        recording = true
        IslandShortcuts.shared.suspend()
        if let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == UInt16(kVK_Escape) { stop(); return nil }
            if event.keyCode == UInt16(kVK_Delete), flags.isEmpty { stop(); shortcut = nil; return nil }
            guard !flags.intersection([.command, .option, .control]).isEmpty else { NSSound.beep(); return nil }
            stop()
            shortcut = IslandShortcut(keyCode: UInt32(event.keyCode), modifiers: flags.rawValue)
            return nil
        }) { monitors.append(key) }
        if let localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in
            let isLeft = event.type == .leftMouseDown
            stop()
            if isLeft { armClickSuppression() }
            return event
        }) { monitors.append(localClick) }
        if let globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { stop() }
        }) { monitors.append(globalClick) }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { stop() }
        }
    }

    private func stop() {
        guard recording else { return }
        recording = false
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        IslandShortcuts.shared.resume()
    }

    /// Suppresses the recorder button's `mouseUp` action for the click that just cancelled recording,
    /// clearing right after that `mouseUp` (or app deactivation) so subsequent clicks start normally.
    private func armClickSuppression() {
        clearSuppression()
        suppressNextStart = true
        var cleanupMonitors: [Any] = []
        var resign: NSObjectProtocol?
        let teardown: @MainActor () -> Void = {
            for monitor in cleanupMonitors { NSEvent.removeMonitor(monitor) }
            cleanupMonitors = []
            if let observer = resign { NotificationCenter.default.removeObserver(observer) }
            resign = nil
        }
        let finishAfterMouseUp: @MainActor () -> Void = {
            teardown()
            DispatchQueue.main.async {
                suppressNextStart = false
                suppressCleanup = nil
            }
        }
        if let localUp = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp, handler: { event in
            finishAfterMouseUp()
            return event
        }) { cleanupMonitors.append(localUp) }
        if let globalUp = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { _ in
            MainActor.assumeIsolated { finishAfterMouseUp() }
        }) { cleanupMonitors.append(globalUp) }
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { clearSuppression() }
        }
        suppressCleanup = teardown
    }

    private func clearSuppression() {
        suppressCleanup?()
        suppressCleanup = nil
        suppressNextStart = false
    }
}
