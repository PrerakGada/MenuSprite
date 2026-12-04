import Foundation
import Testing
@testable import AIAccounts

private actor MockAntigravityRunner: AntigravityUsageRunning {
    nonisolated let installed: Bool
    private var responses: [Result<UsageSnapshot, UsageError>]
    private(set) var calls = 0

    init(installed: Bool = true, responses: [Result<UsageSnapshot, UsageError>]) {
        self.installed = installed
        self.responses = responses
    }

    nonisolated func isInstalled() -> Bool { installed }

    func fetchUsage(now: Date) async throws -> UsageSnapshot {
        calls += 1
        let next = responses.isEmpty ? .failure(.invalidResponse) : responses.removeFirst()
        return try next.get()
    }
}

@Test func antigravitySnapshotParsesBucketsAndEpochZeroResets() throws {
    let now = Date(timeIntervalSince1970: 1_796_263_100) // 2026-12-03T01:58:20Z
    let json = """
    {
      "status": "SUCCESS",
      "command": {
        "name": "usage",
        "data": {
          "groups": [
            {
              "name": "Gemini Models",
              "buckets": [
                {
                  "id": "gemini-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 0.925,
                  "reset_time": "2026-12-08T14:20:20Z"
                },
                {
                  "id": "gemini-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 0.80,
                  "reset_time": "2026-12-03T06:50:20Z"
                }
              ]
            },
            {
              "name": "Claude and GPT models",
              "buckets": [
                {
                  "id": "3p-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 1,
                  "reset_time": "1970-01-01T00:00:00Z"
                },
                {
                  "id": "3p-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 0.65,
                  "reset_time": "2026-12-03T05:58:20Z"
                }
              ]
            }
          ]
        }
      }
    }
    """
    let snapshot = try AntigravityUsageCLI.snapshot(from: Data(json.utf8), now: now)
    #expect(snapshot.provider == .antigravity)
    #expect(snapshot.windows.map(\.id) == ["session", "weekly", "thirdPartySession", "thirdPartyWeekly"])

    let session = try #require(snapshot.window("session"))
    #expect(abs(session.usedPercent - 20.0) < 0.001)
    #expect(session.windowSeconds == 18_000)
    #expect(session.resetsAt != nil)

    let weekly = try #require(snapshot.window("weekly"))
    #expect(abs(weekly.usedPercent - 7.5) < 0.001)
    #expect(weekly.windowSeconds == 604_800)
    #expect(weekly.resetsAt != nil)

    let thirdPartyWeekly = try #require(snapshot.window("thirdPartyWeekly"))
    #expect(thirdPartyWeekly.usedPercent == 0)
    #expect(thirdPartyWeekly.resetsAt == nil)

    let thirdPartySession = try #require(snapshot.window("thirdPartySession"))
    #expect(abs(thirdPartySession.usedPercent - 35.0) < 0.001)
    #expect(thirdPartySession.resetsAt != nil)

    // Pace evaluation works on both 5-hour and weekly Antigravity windows.
    let sessionPace = try #require(UsagePace.evaluate(session, now: now))
    #expect(sessionPace.bucket == 1 && sessionPace.bucketCount == 5 && sessionPace.level == .onTrack)
    let weeklyPace = try #require(UsagePace.evaluate(weekly, now: now))
    #expect(weeklyPace.bucket == 2 && weeklyPace.bucketCount == 7 && weeklyPace.level == .onTrack)
}

@Test func antigravityMetricsMapValuesAndSkipSpend() throws {
    let now = Date(timeIntervalSince1970: 1_796_263_100)
    let snapshot = UsageSnapshot(
        provider: .antigravity,
        accountEmail: nil,
        plan: nil,
        windows: [
            UsageWindow(id: "session", label: "Gemini 5h", usedPercent: 12, resetsAt: now.addingTimeInterval(3600), windowSeconds: 18_000),
            UsageWindow(id: "weekly", label: "Gemini 7d", usedPercent: 45, resetsAt: now.addingTimeInterval(86_400), windowSeconds: 604_800),
            UsageWindow(id: "thirdPartyWeekly", label: "3P 7d", usedPercent: 0, resetsAt: nil, windowSeconds: 604_800)
        ],
        fetchedAt: now
    )
    let values = AIUsageMetrics.values(for: .antigravity, result: .success(snapshot), now: now)
    #expect(values["ai.antigravity.session"] == .percent(12))
    #expect(values["ai.antigravity.weekly"] == .percent(45))
    #expect(values["ai.antigravity.sessionReset"] == .seconds(3600))
    #expect(values["ai.antigravity.weeklyReset"] == .seconds(86_400))
    #expect(values["ai.antigravity.thirdPartyWeekly"] == .percent(0))
    #expect(values["ai.antigravity.spendToday"] == nil)
    #expect(AIUsageMetrics.provider(for: "ai.antigravity.weekly") == .antigravity)
}

@Test func antigravitySnapshotErrorsAndUnknownBuckets() throws {
    let now = Date(timeIntervalSince1970: 1_796_263_100)
    let unauth = #"{"status":"ERROR","error":"User is not signed in"}"#
    #expect(throws: UsageError.notLoggedIn) {
        try AntigravityUsageCLI.snapshot(from: Data(unauth.utf8), now: now)
    }

    let rateLimited = #"{"status":"ERROR","message":"Rate limit exceeded (429)"}"#
    #expect(throws: UsageError.rateLimited(retryAfterSeconds: nil)) {
        try AntigravityUsageCLI.snapshot(from: Data(rateLimited.utf8), now: now)
    }

    let customBucket = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Experimental","buckets":[
      {"id":"exp-weekly","window":"weekly","remaining_fraction":0.25,"reset_time":"2026-12-08T00:00:00Z"}
    ]}]}}}
    """
    let snapshot = try AntigravityUsageCLI.snapshot(from: Data(customBucket.utf8), now: now)
    #expect(AIUsageMetrics.discoveredWindows(snapshot).map(\.id) == ["ai.antigravity.expWeekly"])
    #expect(snapshot.window("expWeekly")?.usedPercent == 75)
}

@Test func antigravityUsageServiceCachesServesLastGoodAndHonorsInstallState() async throws {
    let base = Date(timeIntervalSince1970: 1_796_263_100)
    let snapshot = UsageSnapshot(
        provider: .antigravity,
        accountEmail: nil,
        plan: nil,
        windows: [
            UsageWindow(id: "session", label: "Gemini 5h", usedPercent: 10, resetsAt: base.addingTimeInterval(14_400), windowSeconds: 18_000),
            UsageWindow(id: "weekly", label: "Gemini 7d", usedPercent: 25, resetsAt: base.addingTimeInterval(432_000), windowSeconds: 604_800)
        ],
        fetchedAt: base
    )
    let runner = MockAntigravityRunner(responses: [.success(snapshot), .failure(.connectionFailed)])
    let clock = LockedClock(base)
    let service = UsageService(
        paths: .sandbox(root: URL(fileURLWithPath: NSTemporaryDirectory()), keychainPrefix: "ag-test-"),
        keychain: InMemoryKeychain(),
        http: FakeTransport { _, _ in UsageFixtures.response(500, [:]) },
        antigravity: runner,
        now: { clock.now }
    )

    let first = await service.activeUsage(.antigravity, force: false)
    #expect(first == .success(snapshot))
    #expect(await runner.calls == 1)

    // Within cache window: no second CLI run.
    clock.advance(by: 60)
    let cached = await service.activeUsage(.antigravity, force: false)
    #expect(cached == .success(snapshot))
    #expect(await runner.calls == 1)

    // Forced refresh fails transiently -> keeps last good values with a notice.
    let fallback = await service.activeUsage(.antigravity, force: true)
    let fallbackSnapshot = try fallback.get()
    #expect(fallbackSnapshot.window("weekly")?.usedPercent == 25)
    #expect(fallbackSnapshot.notice != nil)
    #expect(await runner.calls == 2)

    // When agy is not installed, activeUsage returns notLoggedIn without calling fetchUsage.
    let missingRunner = MockAntigravityRunner(installed: false, responses: [])
    let missingService = UsageService(
        paths: .sandbox(root: URL(fileURLWithPath: NSTemporaryDirectory()), keychainPrefix: "ag-missing-"),
        keychain: InMemoryKeychain(),
        http: FakeTransport { _, _ in UsageFixtures.response(500, [:]) },
        antigravity: missingRunner,
        now: { base }
    )
    #expect(await missingService.activeUsage(.antigravity, force: false) == .failure(.notLoggedIn))
    #expect(await missingRunner.calls == 0)
}

@Test func antigravityDoesNotParticipateInSwitchingOrSpend() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("ag-switch-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let switcher = AccountSwitcher(paths: .sandbox(root: temp, keychainPrefix: "ag-"), keychain: InMemoryKeychain())
    await #expect(throws: SwitchingError.unsupportedProvider(.antigravity)) {
        try await switcher.switchAccount(.antigravity, to: "user@example.com")
    }
    let spend = SpendService(paths: .sandbox(root: temp))
    #expect(await spend.summary(.antigravity, force: true) == nil)
}

private final class LockedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(by seconds: TimeInterval) { lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock() }
}
