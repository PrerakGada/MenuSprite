import Foundation
import Testing
@testable import PowerControl

private let now = Date(timeIntervalSince1970: 1_793_500_000)
private func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
private let india: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }()
private func window(_ range: HistoryRange, _ series: HistoryRange.Series = .battery) -> [DateInterval] { range.bars(series, now: now, calendar: india) }

@Test func powerLogLinesInEveryFormat() {
    let formatter = BatteryHistory.powerLogFormatter()
    let ac = BatteryHistory.parsePowerLog("2026-10-31 19:34:39 +0530 Assertions          \tSummary- [System: PrevIdle] Using AC(Charge: 51)          ", formatter: formatter)
    #expect(ac?.percent == 51); #expect(ac?.onPower == true)
    #expect(ac?.time == formatter.date(from: "2026-10-31 19:34:39 +0530"))
    let sleep = BatteryHistory.parsePowerLog("2026-10-31 13:20:32 +0530 Sleep               \tEntering Sleep state due to 'Maintenance Sleep':TCPKeepAlive=active Using Batt (Charge:61%) 16 secs", formatter: formatter)
    #expect(sleep?.percent == 61); #expect(sleep?.onPower == false)
    #expect(BatteryHistory.parsePowerLog("2026-10-31 13:20:32 +0530 Assertions  PID 247 Created", formatter: formatter) == nil)
    #expect(BatteryHistory.parsePowerLog("Using AC(Charge: 51)", formatter: formatter) == nil)
}

@Test func storedFormRoundTripsAndSkipsDamage() {
    let point = BatteryHistoryPoint(time: Date(timeIntervalSince1970: 1_000), percent: 55, onPower: true)
    #expect(BatteryHistory.decode(BatteryHistory.line(for: point) + "garbage\n1,900,1\n") == [point])
}

@Test func normalizedDropsRepeats() {
    let points = [BatteryHistoryPoint(time: ago(2), percent: 50, onPower: true), BatteryHistoryPoint(time: ago(3), percent: 50, onPower: true),
                  BatteryHistoryPoint(time: ago(1), percent: 50, onPower: false)]
    #expect(BatteryHistory.normalized(points).map(\.time) == [ago(3), ago(1)])
}

@Test func movementIgnoresTheWobbleOfAHold() {
    #expect(BatteryHistory.movement([93, 92, 93, 92, 93, 92]) == (0, 0))
    #expect(BatteryHistory.movement([51, 100, 93]).charged == 49)
    #expect(BatteryHistory.movement([51, 100, 93]).drained == 7)
    #expect(BatteryHistory.movement([60, 51, 100, 93]) == (49, 16))
    #expect(BatteryHistory.movement([]) == (0, 0))
}

@Test func summaryOfTheDayInPrerakScreenshot() {
    let points = [BatteryHistoryPoint(time: ago(20), percent: 60, onPower: false), BatteryHistoryPoint(time: ago(19.6), percent: 51, onPower: true),
                  BatteryHistoryPoint(time: ago(17.5), percent: 92, onPower: true), BatteryHistoryPoint(time: ago(15), percent: 100, onPower: true),
                  BatteryHistoryPoint(time: ago(2), percent: 100, onPower: false), BatteryHistoryPoint(time: ago(1), percent: 93, onPower: true)]
    let summary = BatteryHistory.summary(points, bars: window(.hours24), now: now)
    #expect(summary.bars.count == 96)
    #expect(summary.charged == 49); #expect(summary.drained == 16)
    #expect(abs(summary.onPowerSeconds - (17.6 + 1) * 3600) < 1)
    #expect(summary.bars.first?.percent == nil)       // nothing known 24 h ago
    #expect(summary.bars.last?.percent == 93)
    let middle = summary.bars.first { $0.start >= ago(18.6) }
    #expect(middle?.onPower == true)
    #expect((middle?.percent ?? 0) > 60 && (middle?.percent ?? 100) < 80) // charging, interpolated
    #expect(summary.bars.contains { $0.start >= ago(1.9) && $0.end <= ago(1.1) && !$0.onPower })
}

@Test func summaryStartsPartWayThroughALongerRecord() {
    let points = [BatteryHistoryPoint(time: ago(40), percent: 80, onPower: false), BatteryHistoryPoint(time: ago(10), percent: 50, onPower: false)]
    let summary = BatteryHistory.summary(points, bars: window(.hours24), now: now)
    #expect(summary.bars.allSatisfy { $0.percent != nil })
    #expect(summary.drained == 14)     // 64 at the window's start, by interpolation, down to 50
    #expect(summary.charged == 0)
}

@Test func emptyHistoryIsEmpty() {
    #expect(BatteryHistory.summary([], bars: window(.hours48), now: now).isEmpty)
}

@Test func barsSitOnWholeLocalHoursInIndia() {
    let bars = window(.hours24, .power)
    #expect(bars.count == 24)
    #expect(india.component(.minute, from: bars[0].start) == 0)
    #expect(bars.last!.start <= now && now < bars.last!.end)
}
@Test func everyRangeCoversItsPeriod() {
    #expect(window(.hours24).count == 96)
    #expect(window(.hours48).count == 96)
    #expect(window(.hours48, .power).count == 48)
    #expect(window(.days7).count == 56)
    #expect(window(.days7, .power).count == 28)
    #expect(window(.days30, .power).count == 30)
    #expect(window(.days30).count == 60)
}
@Test func thisMonthAndWeekDrawTheWholePeriod() {
    let days = india.range(of: .day, in: .month, for: now)!.count
    let month = window(.thisMonth, .power)
    #expect(month.count == days)
    #expect(india.component(.day, from: month[0].start) == 1)
    #expect(month.last!.end > now)
    #expect(window(.thisWeek, .power).count == 28)
}
@Test func futureBarsStayEmpty() {
    let points = [BatteryHistoryPoint(time: now.addingTimeInterval(-40 * 86400), percent: 50, onPower: true), BatteryHistoryPoint(time: ago(1), percent: 60, onPower: true)]
    let summary = BatteryHistory.summary(points, bars: window(.thisMonth), now: now)
    #expect(summary.bars.last?.percent == nil || summary.bars.last!.start <= now)
    #expect(summary.bars.filter { $0.start > now }.allSatisfy { $0.percent == nil })
}

@Test func aSlotAddsEnergyAndRange() {
    var slot = PowerSlot(start: now)
    slot.add(watts: 40, seconds: 1800, onPower: true); slot.add(watts: 20, seconds: 1800, onPower: false)
    #expect(slot.wattHours == 30); #expect(slot.batteryWattHours == 10)
    #expect(slot.minimum == 20); #expect(slot.maximum == 40); #expect(slot.seconds == 3600)
}
@Test func powerFileKeepsTheLastCopyOfASlot() {
    var early = PowerSlot(start: Date(timeIntervalSince1970: 3600)); early.add(watts: 10, seconds: 60, onPower: true)
    var later = early; later.add(watts: 30, seconds: 60, onPower: false)
    let other = { () -> PowerSlot in var s = PowerSlot(start: Date(timeIntervalSince1970: 7200)); s.add(watts: 5, seconds: 30, onPower: true); return s }()
    let decoded = PowerHistory.decode(PowerHistory.line(for: early) + "junk\n" + PowerHistory.line(for: other) + PowerHistory.line(for: later))
    #expect(decoded.count == 2)
    #expect(decoded[0].seconds == 120); #expect(decoded[0].maximum == 30)
    #expect(abs(decoded[0].batteryWattHours - later.batteryWattHours) < 0.001)
}
@Test func powerBarsAddUpHoursAndKeepTheExtremes() {
    let bars = window(.days7, .power)
    func slot(_ start: Date, _ low: Double, _ high: Double) -> PowerSlot {
        var s = PowerSlot(start: start); s.add(watts: low, seconds: 1800, onPower: true); s.add(watts: high, seconds: 1800, onPower: false); return s
    }
    let bar = bars[bars.count - 2]
    let summary = PowerHistory.summary([slot(bar.start, 10, 30), slot(bar.start.addingTimeInterval(3600), 20, 60)], bars: bars)
    let result = summary.bars[bars.count - 2]
    #expect(result.wattHours == 60); #expect(result.batteryWattHours == 45)
    #expect(result.minimum == 10); #expect(result.maximum == 60); #expect(result.average == 30)
    #expect(summary.wattHours == 60); #expect(summary.peak == 60); #expect(summary.average == 30)
    #expect(summary.bars[0].average == nil)
}
@Test func noPowerRecordIsEmpty() {
    #expect(PowerHistory.summary([], bars: window(.hours24, .power)).isEmpty)
}
