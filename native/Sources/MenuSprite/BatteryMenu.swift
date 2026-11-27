import AppKit
import SystemMonitoring
import PowerControl

/// The secondary-click menu on a menu-bar sprite. A battery item carries the charge
/// controls, so the limit can be turned on, moved or stopped without opening anything;
/// every other sprite gets the small sprite menu only.
///
/// Availability is reported, never assumed: when a control cannot run, the menu says
/// why in the same words the Battery & Power dashboard uses, instead of hiding it or
/// offering a button that silently does nothing.
@MainActor
final class SpriteContextMenu: NSObject, NSMenuDelegate {
    private let power: PowerStore
    private let store: MonitoringStore
    private var config: SpriteConfiguration
    private let openDashboard: () -> Void
    private let configure: () -> Void
    /// Presets in the band Prerak's own policy uses, plus the usual ceilings.
    static let presets = [50, 55, 60, 70, 80, 90, 100]

    init(power: PowerStore, store: MonitoringStore, config: SpriteConfiguration,
         openDashboard: @escaping () -> Void, configure: @escaping () -> Void) {
        self.power = power; self.store = store; self.config = config
        self.openDashboard = openDashboard; self.configure = configure
    }

    func menu(for config: SpriteConfiguration) -> NSMenu {
        self.config = config
        let menu = NSMenu()
        menu.autoenablesItems = false
        if config.isBatteryItem { addBatterySection(to: menu) }
        if config.opensFanBoard { addFanSection(to: menu) }
        switch config.connectivityBoard {
        case .wifi: addWiFiSection(to: menu)
        case .bluetooth: addBluetoothSection(to: menu)
        case nil: break
        }
        add(menu, "Configure sprite…", #selector(configureSprite))
        add(menu, config.enabled ? "Pause readings" : "Resume readings", #selector(togglePaused))
        add(menu, SpritePlacement.shared.showsLeft(config.id) ? "Move to right side" : "Move to left side", #selector(togglePlacement))
        if SpritePlacement.shared.showsLeft(config.id) {
            let choices = NSMenu()
            for reveal in SpritePlacement.Reveal.allCases {
                let item = NSMenuItem(title: reveal.title, action: #selector(chooseReveal(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = reveal.rawValue
                item.state = SpritePlacement.shared.reveal == reveal ? .on : .off
                choices.addItem(item)
            }
            choices.addItem(.separator())
            for background in SpritePlacement.Background.allCases {
                let item = NSMenuItem(title: background.title, action: #selector(chooseBackground(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = background.rawValue
                item.state = SpritePlacement.shared.background == background ? .on : .off
                choices.addItem(item)
            }
            let holder = NSMenuItem(title: "Left strip", action: nil, keyEquivalent: "")
            holder.submenu = choices
            menu.addItem(holder)
        }
        add(menu, "Hide from menu bar", #selector(hideItem))
        return menu
    }

    /// Wi-Fi on or off, and what it is joined to, straight from right-click.
    private func addWiFiSection(to menu: NSMenu) {
        guard let wifi = ConnectivityReader.wifi() else { add(menu, "This Mac has no Wi-Fi", nil); menu.addItem(.separator()); return }
        switch wifi.state {
        case .off: add(menu, "Wi-Fi is off", nil)
        case .disconnected: add(menu, "Not connected", nil)
        case .connected: add(menu, [wifi.network, wifi.rssi.map { "\(WiFiSignal.quality(rssi: $0)) signal" }].compactMap { $0 }.joined(separator: " · "), nil)
        }
        add(menu, wifi.powered ? "Turn Wi-Fi Off" : "Turn Wi-Fi On", #selector(toggleWiFi))?.representedObject = !wifi.powered
        menu.addItem(.separator())
    }
    /// Bluetooth on or off and a disconnect per connected device. Without Bluetooth access there is
    /// nothing to read, so the menu offers the board, which asks.
    private func addBluetoothSection(to menu: NSMenu) {
        let bluetooth = ConnectivityReader.bluetooth()
        guard bluetooth.access == .allowed else {
            add(menu, "Allow Bluetooth Access…", #selector(showDashboard))
            menu.addItem(.separator()); return
        }
        if bluetooth.powered {
            for device in bluetooth.connected {
                let level = device.battery.headline.map { " · \($0)%" } ?? ""
                add(menu, "Disconnect \(device.name)\(level)", #selector(disconnectDevice(_:)))?.representedObject = device.address
            }
            if bluetooth.connected.isEmpty { add(menu, "Nothing connected", nil) }
        }
        add(menu, bluetooth.powered ? "Turn Bluetooth Off" : "Turn Bluetooth On", #selector(toggleBluetooth))?.representedObject = !bluetooth.powered
        menu.addItem(.separator())
    }
    @objc private func toggleWiFi(_ sender: NSMenuItem) {
        let on = sender.representedObject as? Bool ?? true
        Task.detached(priority: .userInitiated) { try? ConnectivityReader.setWiFiPower(on) }
    }
    @objc private func toggleBluetooth(_ sender: NSMenuItem) {
        let on = sender.representedObject as? Bool ?? true
        Task.detached(priority: .userInitiated) { try? ConnectivityReader.setBluetoothPower(on) }
    }
    @objc private func disconnectDevice(_ sender: NSMenuItem) {
        guard let address = sender.representedObject as? String else { return }
        Task.detached(priority: .userInitiated) { try? ConnectivityReader.setConnected(address, false) }
    }

    /// The fan presets straight from right-click, without opening the board.
    private func addFanSection(to menu: NSMenu) {
        add(menu, power.fanStatus, nil)
        let choices: [(String, FanTarget)] = [("Automatic", .automatic)]
            + FanTarget.presets.map { ($0 == 100 ? "Full blast" : "Fans at \($0)%", .percent($0)) }
        let enabled = power.helperInstalled
        for (title, target) in choices {
            guard let item = add(menu, title, #selector(chooseFans(_:))) else { continue }
            item.representedObject = target.percent ?? 0
            item.state = power.fanTarget == target ? .on : .off
            item.isEnabled = enabled
        }
        if let percent = power.fanTarget.percent, !FanTarget.presets.contains(percent) {
            add(menu, "Custom · \(percent)%", nil)?.state = .on
        }
        if let action = power.helperActionTitle, !power.helperInstalled || power.helperOutdated {
            add(menu, action, #selector(enableHelper))
        }
        menu.addItem(.separator())
    }
    @objc private func chooseFans(_ sender: NSMenuItem) {
        let percent = sender.representedObject as? Int ?? 0
        power.setFans(percent == 0 ? .automatic : .percent(percent))
    }

    private func addBatterySection(to menu: NSMenu) {
        let level = power.snapshot.percent.map { "Battery \($0)%" }
            ?? store.readings["battery.charge"]?.number.map { String(format: "Battery %.0f%%", $0) }
            ?? "Battery level unavailable"
        let state = store.readings["battery.state"]?.text
        add(menu, state.map { "\(level) · \($0)" } ?? level, nil)
        add(menu, power.limitStatus, nil)
        menu.addItem(.separator())
        add(menu, "Low Power Mode", #selector(toggleLowPower))?.state = power.lowPowerEnabled ? .on : .off
        if power.helperOutdated {
            add(menu, "Power helper needs updating for this", nil)
            add(menu, power.helperActionTitle ?? "Update power helper…", #selector(enableHelper))
        }
        menu.addItem(.separator())

        if let reason = power.batteryRequestReason {
            add(menu, reason, nil)
            if !power.helperInstalled, let action = power.helperActionTitle {
                add(menu, action, #selector(enableHelper))
            }
            // A charge limit and a discharge need different firmware. When only
            // the adapter switch exists, still offer the control that works.
            if power.canRequestDischarge { addDischargeItem(to: menu) }
        } else if power.usesSystemLimit {
            addSystemLimitSection(to: menu)
        } else {
            let limiting = power.snapshot.mode == .maintain
            let toggle = add(menu, "Limit charging to \(power.band.upper)%", #selector(toggleSaver))
            toggle?.state = power.saverEnabled || limiting ? .on : .off

            let limits = NSMenu()
            limits.autoenablesItems = false
            for preset in Self.presets {
                let item = NSMenuItem(title: "\(preset)%", action: #selector(chooseLimit(_:)), keyEquivalent: "")
                item.target = self; item.tag = preset
                item.state = power.band.upper == preset ? .on : .off
                limits.addItem(item)
            }
            limits.addItem(.separator())
            let custom = NSMenuItem(title: "Other…", action: #selector(showDashboard), keyEquivalent: "")
            custom.target = self; limits.addItem(custom)
            let limitItem = NSMenuItem(title: "Charge limit", action: nil, keyEquivalent: "")
            limitItem.submenu = limits
            menu.addItem(limitItem)

            let topUp = add(menu, "Top up to 100% once", #selector(topUp))
            topUp?.state = power.snapshot.mode == .topUp ? .on : .off
            if power.snapshot.dischargeSupported { addDischargeItem(to: menu) }
        }
        menu.addItem(.separator())
        add(menu, "Battery & Power…", #selector(showDashboard))
        menu.addItem(.separator())
    }

    /// macOS's own limit: a limit that holds through sleep, plus Top Up and Discharge on it.
    private func addSystemLimitSection(to menu: NSMenu) {
        let toggle = add(menu, power.saverEnabled ? "Charge limit \(power.band.upper)% · on" : "Limit charging to \(power.band.upper)%", #selector(toggleSaver))
        toggle?.state = power.saverEnabled ? .on : .off
        addLimitPresets(to: menu)
        let sailing = NSMenu(); sailing.autoenablesItems = false
        for choice in Sailing.choices {
            let item = NSMenuItem(title: choice == 0 ? "Off · exact limit" : "\(choice)% · charge below \(max(0, power.band.upper - choice))%",
                                  action: #selector(chooseSailing(_:)), keyEquivalent: "")
            item.target = self; item.tag = choice; item.state = power.sailingBand == choice ? .on : .off
            sailing.addItem(item)
        }
        let sailItem = NSMenuItem(title: power.sailingBand == 0 ? "Sailing off" : "Sailing \(power.sailingBand)%", action: nil, keyEquivalent: "")
        sailItem.submenu = sailing; menu.addItem(sailItem)
        let topUp = add(menu, power.topUpActive ? "Stop top up" : "Top up to 100% once", #selector(topUp))
        topUp?.state = power.topUpActive ? .on : .off
        topUp?.isEnabled = power.topUpActive || power.snapshot.pluggedIn == true
        let draining = power.dischargeActive
        let discharge = add(menu, draining ? "Stop discharging (hold here)" : "Discharge to \(power.band.upper)%", #selector(discharge))
        discharge?.state = draining ? .on : .off
        discharge?.isEnabled = draining || power.canDischargeToLimit
        if power.helperInstalled {
            let led = add(menu, "MagSafe light shows charge state", #selector(toggleLED))
            led?.state = power.ledControl ? .on : .off
        } else if let action = power.helperActionTitle {
            // macOS takes 80–100% in 5% steps on its own; any other limit and discharge need the helper.
            add(menu, action, #selector(enableHelper))
        }
    }

    private func addLimitPresets(to menu: NSMenu) {
        let limits = NSMenu()
        limits.autoenablesItems = false
        for preset in Self.presets {
            let item = NSMenuItem(title: "\(preset)%", action: #selector(chooseLimit(_:)), keyEquivalent: "")
            item.target = self; item.tag = preset
            item.state = power.band.upper == preset ? .on : .off
            limits.addItem(item)
        }
        limits.addItem(.separator())
        let custom = NSMenuItem(title: "Other… (drag the line in Battery & Power)", action: #selector(showDashboard), keyEquivalent: "")
        custom.target = self; limits.addItem(custom)
        let limitItem = NSMenuItem(title: "Charge limit", action: nil, keyEquivalent: "")
        limitItem.submenu = limits
        menu.addItem(limitItem)
    }

    /// "Run on battery" reads as the action it is; the old wording described the
    /// firmware write rather than what the Mac does.
    private func addDischargeItem(to menu: NSMenu) {
        let running = power.snapshot.mode == .discharge
        let item = add(menu, running ? "Stop running on battery" : "Run on battery down to \(power.band.upper)%",
                       #selector(discharge))
        item?.state = running ? .on : .off
        item?.isEnabled = running || (power.snapshot.percent ?? 0) > power.band.upper
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?) -> NSMenuItem? {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        item.isEnabled = action != nil
        menu.addItem(item)
        return item
    }

    @objc private func toggleSaver() {
        power.setSaver(power.usesSystemLimit ? !power.saverEnabled : !(power.saverEnabled || power.snapshot.mode == .maintain))
    }
    @objc private func chooseLimit(_ sender: NSMenuItem) { power.setLimit(sender.tag) }
    @objc private func topUp() {
        if power.usesSystemLimit { power.toggleTopUp() } else { power.battery(power.snapshot.mode == .topUp ? .maintain : .topUp) }
    }
    @objc private func chooseSailing(_ sender: NSMenuItem) { power.setSailing(sender.tag) }
    @objc private func toggleLED() { power.setLEDControl(!power.ledControl) }
    @objc private func discharge() {
        if power.usesSystemLimit { power.toggleDischarge(); return }
        // Stopping a discharge must not fall back to a charge limit the firmware
        // may be unable to hold; hand control back to macOS instead.
        if power.snapshot.mode == .discharge { power.stopBattery() } else { power.battery(.discharge) }
    }
    @objc private func enableHelper() { power.enableHelper() }
    @objc private func toggleLowPower() { power.toggleLowPower() }
    @objc private func showDashboard() { openDashboard() }
    @objc private func configureSprite() { configure() }
    @objc private func togglePaused() { store.setEnabled(config.id, !config.enabled) }
    @objc private func hideItem() { store.setMenuBar(config.id, false) }
    @objc private func chooseReveal(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let reveal = SpritePlacement.Reveal(rawValue: raw) else { return }
        SpritePlacement.shared.reveal = reveal
    }
    @objc private func chooseBackground(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let background = SpritePlacement.Background(rawValue: raw) else { return }
        SpritePlacement.shared.background = background
    }
    /// Deferred: moving rebuilds the sprite's item, and this runs while its menu is still unwinding.
    @objc private func togglePlacement() {
        let id = config.id
        DispatchQueue.main.async { SpritePlacement.shared.setLeft(id, !SpritePlacement.shared.showsLeft(id)) }
    }
}
