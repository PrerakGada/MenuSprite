import Foundation

/// The periods both Battery & Power charts can show. One choice drives both, so the two read together.
public enum HistoryRange: String, CaseIterable, Sendable {
    case hours24, hours48, thisWeek, days7, thisMonth, days30
    public enum Series: Sendable { case battery, power }

    public var title: String {
        switch self {
        case .hours24: "24 Hours"
        case .hours48: "48 Hours"
        case .thisWeek: "This Week"
        case .days7: "7 Days"
        case .thisMonth: "This Month"
        case .days30: "30 Days"
        }
    }
    /// Minutes per bar. Power is stored by the hour, so its bars are whole hours; the battery level
    /// moves faster and has room for finer bars.
    public func stepMinutes(_ series: Series) -> Int {
        switch (self, series) {
        case (.hours24, .battery): 15
        case (.hours48, .battery): 30
        case (.thisWeek, .battery), (.days7, .battery): 180
        case (.thisMonth, .battery), (.days30, .battery): 720
        case (.hours24, .power), (.hours48, .power): 60
        case (.thisWeek, .power), (.days7, .power): 360
        case (.thisMonth, .power), (.days30, .power): 1440
        }
    }
    /// Rolling periods end with the bar holding `now`. "This week" and "This month" show the whole
    /// period, so a bar keeps its width and place from the first day to the last; the rest stays empty.
    public func bars(_ series: Series, now: Date = Date(), calendar: Calendar = .current) -> [DateInterval] {
        let minutes = stepMinutes(series), step = TimeInterval(minutes * 60)
        func next(_ date: Date) -> Date {
            minutes % 1440 == 0 ? calendar.date(byAdding: .day, value: minutes / 1440, to: date) ?? date.addingTimeInterval(step) : date.addingTimeInterval(step)
        }
        var start: Date, end: Date
        switch self {
        case .thisWeek, .thisMonth:
            guard let period = calendar.dateInterval(of: self == .thisWeek ? .weekOfYear : .month, for: now) else { return [] }
            start = period.start; end = period.end
        case .hours24, .hours48, .days7, .days30:
            let days = self == .days7 ? 7.0 : self == .days30 ? 30 : self == .hours48 ? 2 : 1
            // Whole bars on the local clock: India's half-hour offset would otherwise split every hour.
            let offset = TimeInterval(calendar.timeZone.secondsFromGMT(for: now))
            let edge = (((now.timeIntervalSince1970 + offset) / step).rounded(.down) + 1) * step - offset
            end = Date(timeIntervalSince1970: edge)
            start = end.addingTimeInterval(-days * 86400)
        }
        var bars: [DateInterval] = [], cursor = start
        while cursor < end {
            let following = min(next(cursor), end)
            guard following > cursor else { break }
            bars.append(DateInterval(start: cursor, end: following)); cursor = following
        }
        return bars
    }
}
