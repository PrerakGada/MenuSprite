import Foundation

/// One hour of the Mac's measured system power, on the local clock.
public struct PowerSlot: Equatable, Sendable {
    public let start: Date
    /// Seconds observed in this hour. A sleeping Mac adds none.
    public var seconds: Double = 0
    public var wattHours: Double = 0
    /// The part drawn while on battery.
    public var batteryWattHours: Double = 0
    public var minimum: Double = .infinity
    public var maximum: Double = 0
    public init(start: Date) { self.start = start }
    public mutating func add(watts: Double, seconds elapsed: Double, onPower: Bool) {
        let energy = watts * elapsed / 3600
        seconds += elapsed; wattHours += energy
        if !onPower { batteryWattHours += energy }
        minimum = min(minimum, watts); maximum = max(maximum, watts)
    }
}

/// One bar of the power chart.
public struct PowerBar: Equatable, Sendable {
    public let start: Date
    public let end: Date
    public var wattHours: Double = 0
    public var batteryWattHours: Double = 0
    public var seconds: Double = 0
    public var minimum: Double?
    public var maximum: Double?
    public var average: Double? { seconds > 0 ? wattHours * 3600 / seconds : nil }
}

public struct PowerHistorySummary: Equatable, Sendable {
    public let bars: [PowerBar]
    public let wattHours: Double
    public let batteryWattHours: Double
    public let peak: Double?
    public var average: Double? {
        let seconds = bars.reduce(0) { $0 + $1.seconds }
        return seconds > 0 ? wattHours * 3600 / seconds : nil
    }
    public var isEmpty: Bool { bars.allSatisfy { $0.seconds == 0 } }
}

public enum PowerHistory {
    /// Two months, so "this month" and 30 days are always complete.
    public static let keptSeconds: TimeInterval = 62 * 86400
    /// Longest gap between two samples still counted as awake time, for a timer macOS delayed.
    public static let longestSampleGap = 90.0

    public static func slotStart(for time: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .hour, for: time)?.start ?? time
    }
    public static func line(for slot: PowerSlot) -> String {
        String(format: "%d,%.0f,%.3f,%.3f,%.2f,%.2f\n", Int(slot.start.timeIntervalSince1970), slot.seconds, slot.wattHours,
               slot.batteryWattHours, slot.minimum.isFinite ? slot.minimum : 0, slot.maximum)
    }
    /// Time-ordered. A slot written twice keeps its last, fullest copy.
    public static func decode(_ text: String) -> [PowerSlot] {
        var slots: [TimeInterval: PowerSlot] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: ",").compactMap { Double($0) }
            guard fields.count == 6 else { continue }
            var slot = PowerSlot(start: Date(timeIntervalSince1970: fields[0]))
            slot.seconds = fields[1]; slot.wattHours = fields[2]; slot.batteryWattHours = fields[3]
            slot.minimum = fields[4]; slot.maximum = fields[5]
            slots[fields[0]] = slot
        }
        return slots.values.sorted { $0.start < $1.start }
    }
    public static func summary(_ slots: [PowerSlot], bars intervals: [DateInterval]) -> PowerHistorySummary {
        var bars = intervals.map { PowerBar(start: $0.start, end: $0.end) }
        var index = 0
        for slot in slots.sorted(by: { $0.start < $1.start }) where slot.seconds > 0 {
            while index < bars.count, slot.start >= bars[index].end { index += 1 }
            guard index < bars.count, slot.start >= bars[index].start else { continue }
            bars[index].wattHours += slot.wattHours; bars[index].batteryWattHours += slot.batteryWattHours
            bars[index].seconds += slot.seconds
            bars[index].minimum = min(bars[index].minimum ?? .infinity, slot.minimum)
            bars[index].maximum = max(bars[index].maximum ?? 0, slot.maximum)
        }
        return PowerHistorySummary(bars: bars, wattHours: bars.reduce(0) { $0 + $1.wattHours },
                                   batteryWattHours: bars.reduce(0) { $0 + $1.batteryWattHours },
                                   peak: bars.compactMap(\.maximum).max())
    }
}
