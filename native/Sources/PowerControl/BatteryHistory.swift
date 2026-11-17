import Foundation

/// One observed moment of the battery: its shown level and whether the Mac was on external power.
public struct BatteryHistoryPoint: Equatable, Sendable {
    public let time: Date
    public let percent: Int
    public let onPower: Bool
    public init(time: Date, percent: Int, onPower: Bool) { self.time = time; self.percent = percent; self.onPower = onPower }
}

/// One bar of the battery chart. `percent` is nil where nothing is known yet.
public struct BatteryHistoryBar: Equatable, Sendable {
    public let start: Date
    public let end: Date
    public let percent: Int?
    public let onPower: Bool
}

/// What a chart window adds up to: the bars, and how much went in and came out, in percentage points.
public struct BatteryHistorySummary: Equatable, Sendable {
    public let bars: [BatteryHistoryBar]
    public let charged: Int
    public let drained: Int
    public let onPowerSeconds: TimeInterval
    public var isEmpty: Bool { bars.allSatisfy { $0.percent == nil } }
}

public enum BatteryHistory {
    /// Two months, so "this month" and 30 days are always complete.
    public static let keptSeconds: TimeInterval = 62 * 86400

    // MARK: Stored form: "epoch,percent,1|0" per line

    public static func line(for point: BatteryHistoryPoint) -> String {
        "\(Int(point.time.timeIntervalSince1970)),\(point.percent),\(point.onPower ? 1 : 0)\n"
    }
    public static func decode(_ text: String) -> [BatteryHistoryPoint] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: ",")
            guard fields.count == 3, let seconds = TimeInterval(fields[0]), let percent = Int(fields[1]), (0...100).contains(percent) else { return nil }
            return BatteryHistoryPoint(time: Date(timeIntervalSince1970: seconds), percent: percent, onPower: fields[2] == "1")
        }
    }
    /// Time-ordered, without repeats of the state before them.
    public static func normalized(_ points: [BatteryHistoryPoint]) -> [BatteryHistoryPoint] {
        var result: [BatteryHistoryPoint] = []
        for point in points.sorted(by: { $0.time < $1.time }) {
            if let last = result.last, last.percent == point.percent, last.onPower == point.onPower { continue }
            result.append(point)
        }
        return result
    }

    // MARK: First fill, from macOS's own power log

    /// One line of `pmset -g log`: `2026-10-31 19:34:39 +0530 Assertions  Summary- [...] Using AC(Charge: 51)`.
    /// The spacing around "Using" and "Charge:" differs by event, and "Batt" is sometimes "BATT".
    public static func parsePowerLog(_ line: String, formatter: DateFormatter) -> BatteryHistoryPoint? {
        guard let using = line.range(of: "Using "), let charge = line.range(of: "Charge:", range: using.upperBound..<line.endIndex),
              line.count >= 25, let time = formatter.date(from: String(line.prefix(25))) else { return nil }
        let digits = line[charge.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }
        guard let percent = Int(digits), (0...100).contains(percent) else { return nil }
        return BatteryHistoryPoint(time: time, percent: percent, onPower: line[using.upperBound...].hasPrefix("AC"))
    }
    public static func powerLogFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter
    }

    // MARK: The chart

    /// The level in each of `intervals`. A level is known between two observations (linear: MenuSprite
    /// records changes, not ticks, so a long gap is a flat stretch or an unattended charge) and after
    /// the last one, never before the first, and never in a bar still to come.
    public static func summary(_ points: [BatteryHistoryPoint], bars intervals: [DateInterval], now: Date = Date()) -> BatteryHistorySummary {
        let windowStart = intervals.first?.start ?? now
        let sorted = points.sorted { $0.time < $1.time }.filter { $0.time <= now }
        var bars: [BatteryHistoryBar] = []
        var cursor = 0
        for interval in intervals {
            let start = interval.start, end = interval.end
            while cursor + 1 < sorted.count, sorted[cursor + 1].time <= end { cursor += 1 }
            let moment = min(end, now)
            guard start <= now, let before = sorted[safe: cursor], before.time <= moment else {
                bars.append(BatteryHistoryBar(start: start, end: end, percent: nil, onPower: false)); continue
            }
            let inside = sorted[cursor...].prefix { $0.time < end }.contains { $0.time >= start && $0.onPower }
            bars.append(BatteryHistoryBar(start: start, end: end, percent: level(at: moment, in: sorted, from: cursor), onPower: before.onPower || inside))
        }
        var seconds: TimeInterval = 0
        for (index, point) in sorted.enumerated() where point.onPower {
            let from = max(point.time, windowStart), to = min(index + 1 < sorted.count ? sorted[index + 1].time : now, now)
            if to > from { seconds += to.timeIntervalSince(from) }
        }
        var levels = sorted.filter { $0.time >= windowStart }.map(\.percent)
        if let first = sorted.first, first.time < windowStart, let opening = levelAny(at: windowStart, in: sorted) { levels.insert(opening, at: 0) }
        let flow = movement(levels)
        return BatteryHistorySummary(bars: bars, charged: flow.charged, drained: flow.drained, onPowerSeconds: seconds)
    }
    private static func level(at moment: Date, in points: [BatteryHistoryPoint], from index: Int) -> Int {
        let before = points[index]
        guard index + 1 < points.count else { return before.percent }
        let after = points[index + 1]
        let span = after.time.timeIntervalSince(before.time)
        guard span > 0, moment > before.time else { return before.percent }
        let share = min(1, moment.timeIntervalSince(before.time) / span)
        return Int((Double(before.percent) + Double(after.percent - before.percent) * share).rounded())
    }
    private static func levelAny(at moment: Date, in points: [BatteryHistoryPoint]) -> Int? {
        guard let index = points.lastIndex(where: { $0.time <= moment }) else { return nil }
        return level(at: moment, in: points, from: index)
    }
    /// Points gained and lost. A hold wobbles a point either way as the shown level rounds, and adding
    /// that up would report charging that never happened, so a turn counts only from 2 points back.
    public static func movement(_ levels: [Int]) -> (charged: Int, drained: Int) {
        guard var settled = levels.first else { return (0, 0) }
        var extreme = settled, rising: Bool?, charged = 0, drained = 0
        func commit() { if extreme > settled { charged += extreme - settled } else { drained += settled - extreme }; settled = extreme }
        for level in levels.dropFirst() {
            switch rising {
            case nil:
                if abs(level - settled) >= 2 { rising = level > settled; extreme = level }
            case true?:
                if level > extreme { extreme = level } else if extreme - level >= 2 { commit(); rising = false; extreme = level }
            case false?:
                if level < extreme { extreme = level } else if level - extreme >= 2 { commit(); rising = true; extreme = level }
            }
        }
        if rising != nil { commit() }
        return (charged, drained)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
