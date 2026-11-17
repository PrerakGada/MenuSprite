import Foundation
import IOKit

/// What macOS knows about the connected power adapter. Apple's own adapters publish a name,
/// manufacturer, serial and firmware; a third-party USB-C PD charger usually publishes none of that,
/// only what it negotiated, so every identity field is optional and the card says so plainly.
public struct PowerAdapterInfo: Equatable, Sendable {
    public struct Offer: Equatable, Sendable {
        public let volts: Double
        public let amps: Double
    }
    public var name: String?
    public var manufacturer: String?
    public var model: String?
    public var serial: String?
    public var hardware: String?
    public var firmware: String?
    /// macOS's own word for the kind of charger, e.g. "pd charger".
    public var kind: String?
    public var watts: Int?
    public var volts: Double?
    public var amps: Double?
    /// The voltage steps the charger offers over USB-PD.
    public var offers: [Offer] = []
    /// "MagSafe 3" or "USB-C".
    public var port: String?
    /// The company in the charger's USB-PD identity, when it answers.
    public var chargerVendor: String?
    /// The company in the cable's own marker chip.
    public var cableVendor: String?
    public init() {}

    /// The company behind the charger, from the adapter's own details or its USB-PD identity.
    public var brand: String? { manufacturer ?? chargerVendor }
    public var hasIdentity: Bool { brand != nil || name != nil }
    public var title: String {
        let kindWords = kind?.lowercased().contains("pd") == true ? "USB-C PD charger" : (kind?.capitalized ?? "Power adapter")
        let base = name ?? kindWords
        guard let brand, !base.localizedCaseInsensitiveContains(brand.replacingOccurrences(of: " Inc.", with: "")) else { return base }
        return "\(brand) \(base)"
    }
    /// "20 V · 4.99 A"
    public var negotiated: String? {
        guard let volts, let amps else { return nil }
        return "\(Self.number(volts)) V · \(Self.number(amps)) A"
    }
    /// "5 V 3 A · 9 V 3 A · 20 V 5 A", rounded the way charger labels are.
    public var offersText: String? {
        offers.isEmpty ? nil : offers.map { "\(Self.number($0.volts)) V \(Self.number(($0.amps * 10).rounded() / 10)) A" }.joined(separator: " · ")
    }
    private static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value).replacingOccurrences(of: #"0$"#, with: "", options: .regularExpression)
    }

    /// `AppleSmartBattery`'s `AdapterDetails` dictionary.
    public static func parse(details: [String: Any]) -> PowerAdapterInfo {
        var info = PowerAdapterInfo()
        func text(_ key: String) -> String? {
            let value = (details[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        func milli(_ key: String) -> Double? { (details[key] as? NSNumber).map { $0.doubleValue / 1000 } }
        info.name = text("Name"); info.manufacturer = text("Manufacturer"); info.model = text("Model")
        info.serial = text("SerialString") ?? text("SerialNumber"); info.hardware = text("HwVersion"); info.firmware = text("FwVersion")
        info.kind = text("Description")
        info.watts = (details["Watts"] as? NSNumber)?.intValue
        info.volts = milli("AdapterVoltage"); info.amps = milli("Current")
        info.offers = (details["UsbHvcMenu"] as? [[String: Any]] ?? []).compactMap { step in
            guard let volts = step["MaxVoltage"] as? NSNumber, let amps = step["MaxCurrent"] as? NSNumber else { return nil }
            return Offer(volts: volts.doubleValue / 1000, amps: amps.doubleValue / 1000)
        }
        return info
    }
    /// The USB vendor IDs of companies that sell chargers and cables. Any other shows as its number.
    public static func vendorName(_ id: Int) -> String {
        let known = [0x05AC: "Apple", 0x291A: "Anker", 0x050D: "Belkin", 0x04E8: "Samsung", 0x18D1: "Google", 0x413C: "Dell",
                     0x03F0: "HP", 0x17EF: "Lenovo", 0x045E: "Microsoft", 0x054C: "Sony"]
        return known[id] ?? String(format: "vendor 0x%04X", id)
    }
    /// "Port-MagSafe 3@1/Power In/USB-PD" → ("MagSafe 3", 1).
    static func port(fromDescription text: String) -> (name: String, number: Int?)? {
        guard text.hasPrefix("Port-"), let at = text.firstIndex(of: "@") else { return nil }
        let name = String(text[text.index(text.startIndex, offsetBy: 5)..<at])
        return (name, Int(text[text.index(after: at)...].prefix { $0.isNumber }))
    }

    /// Read from the registry; a few milliseconds, no privilege. Nil when no adapter is connected.
    public static func current() -> PowerAdapterInfo? {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0 else { return nil }
        defer { IOObjectRelease(battery) }
        func batteryProperty(_ name: String) -> Any? { IORegistryEntryCreateCFProperty(battery, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        guard batteryProperty("ExternalConnected") as? Bool == true, let details = batteryProperty("AdapterDetails") as? [String: Any] else { return nil }
        var info = parse(details: details)
        // The port carrying power is the one whose power source won.
        var place: (name: String, number: Int?)?
        each("IOPortFeaturePowerSource") { entry in
            guard place == nil, property(entry, "WinningPowerSourceOption") != nil, let text = property(entry, "Description") as? String else { return }
            place = port(fromDescription: text)
        }
        guard let place else { return info }
        info.port = place.name
        each("IOPortTransportStateCC") { entry in
            guard property(entry, "ParentPortTypeDescription") as? String == place.name,
                  place.number == nil || (property(entry, "ParentBuiltInPortNumber") as? NSNumber)?.intValue == place.number else { return }
            if let id = (property(entry, "Vendor ID (SOP)") as? NSNumber)?.intValue, id != 0 { info.chargerVendor = vendorName(id) }
            if let id = (property(entry, "Vendor ID (SOP1)") as? NSNumber)?.intValue, id != 0 { info.cableVendor = vendorName(id) }
        }
        return info
    }
    private static func property(_ entry: io_object_t, _ name: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    private static func each(_ className: String, _ body: (io_object_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            body(entry); IOObjectRelease(entry)
        }
    }
}
