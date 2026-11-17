import Foundation
import Testing
@testable import AIAccounts

// Shapes taken from Claude Code 2.1.326's own parser for the `cedar_ember` block and claim reply,
// and from the open-source Codex client's reset-credit types (17 November 2026).

private func cedarBlock(grants: [Any], eligible: Bool = true) -> [String: Any] {
    ["eligible": eligible, "at_limit": false, "grants": grants, "next_grant_id": "full_reset_nov"]
}

private func grant(_ id: String, label: String, left: Int, usable: Bool, reason: Any = NSNull(), paused: Bool = false) -> [String: Any] {
    ["id": id, "label": label, "resets_total": 1, "resets_left": left, "ends_at": "2026-12-10T22:00:00Z",
     "clears": ["five_hour", "seven_day"], "paused": paused, "usable_now": usable, "use_requires_limit": true,
     "percent_used": [:] as [String: Any], "blocking": [] as [Any], "type": "full", "unavailable_reason": reason]
}

@Test func claudeBankedResetsAreReadFromTheCedarEmberBlock() throws {
    var body = UsageFixtures.claudeUsageBody()
    body["cedar_ember"] = cedarBlock(grants: [
        grant("full_reset_nov", label: "Full reset", left: 1, usable: true),
        grant("fable_weekly", label: "Fable reset", left: 2, usable: false, reason: "needs_limit"),
        grant("spent", label: "Old", left: 0, usable: false),
        grant("paused", label: "Paused", left: 1, usable: true, paused: true)
    ])
    let credential = try #require(ClaudeCredential(json: UsageFixtures.claudeCredential()))
    let snapshot = try ClaudeUsageAPI.snapshot(from: UsageFixtures.response(200, body), credential: credential, email: nil, now: UsageFixtures.now)
    let resets = try #require(snapshot.resetCredits)
    #expect(resets.available == 3)
    #expect(resets.grants.map(\.id) == ["full_reset_nov", "fable_weekly"])
    #expect(resets.grants[0].usableNow && resets.grants[0].unavailableReason == nil)
    #expect(resets.grants[0].expiresAt == UsageParse.date("2026-12-10T22:00:00Z"))
    #expect(resets.grants[1].unavailableReason == "Usable once you reach a limit")
    #expect(AIUsageMetrics.values(for: .claude, result: .success(snapshot), now: UsageFixtures.now)["ai.claude.resets"] == .count(3))
}

@Test func claudeWithoutTheBlockOrIneligibleReportsNoResets() throws {
    let credential = try #require(ClaudeCredential(json: UsageFixtures.claudeCredential()))
    let plain = try ClaudeUsageAPI.snapshot(from: UsageFixtures.response(200, UsageFixtures.claudeUsageBody()),
                                            credential: credential, email: nil, now: UsageFixtures.now)
    #expect(plain.resetCredits == nil)
    var body = UsageFixtures.claudeUsageBody()
    body["cedar_ember"] = ["eligible": false, "ineligible_reason": "tier"] as [String: Any]
    let ineligible = try ClaudeUsageAPI.snapshot(from: UsageFixtures.response(200, body), credential: credential, email: nil, now: UsageFixtures.now)
    #expect(ineligible.resetCredits == nil)
    body["cedar_ember"] = cedarBlock(grants: [])
    let eligibleEmpty = try ClaudeUsageAPI.snapshot(from: UsageFixtures.response(200, body), credential: credential, email: nil, now: UsageFixtures.now)
    #expect(eligibleEmpty.resetCredits?.available == 0)
}

@Test func claudeResetIsClaimedLikeClaudeCodeDoes() async throws {
    let sandbox = UsageSandbox(); defer { sandbox.cleanup() }
    try sandbox.setClaudeState(email: "developer@example.com")
    try sandbox.setLiveClaude(UsageFixtures.claudeCredential())
    let profile = UsageFixtures.response(200, ["account": ["email": "developer@example.com"], "organization": ["uuid": "0f1e2d3c-aaaa-bbbb-cccc-1234567890ab"]] as [String: Any])
    let claimed = UsageFixtures.response(200, ["result": "reset", "resets_left": 0, "cleared": ["five_hour", "seven_day"]] as [String: Any])
    let http = FakeTransport { request, _ in request.url.path.hasSuffix("/profile") ? profile : claimed }
    let outcome = await sandbox.service(http).useReset(.claude, savedEmail: nil, grantID: "full_reset_nov")
    #expect(outcome.didReset)
    #expect(outcome.message == "Claude limit reset. 0 left.")
    #expect(http.requests.count == 2)
    let claim = try #require(http.requests.last)
    #expect(claim.method == "POST")
    #expect(claim.url.absoluteString == "https://api.anthropic.com/api/organizations/0f1e2d3c-aaaa-bbbb-cccc-1234567890ab/reset_rate_limits")
    #expect(claim.headers["Authorization"] == "Bearer access-1")
    let sent = try #require(UsageParse.object(claim.body ?? Data()))
    #expect(sent["program"] as? String == "cedar_ember")
    #expect(sent["grant_id"] as? String == "full_reset_nov")
    let requestID = try #require(sent["request_id"] as? String)
    #expect(requestID.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil)
}

@Test func claudeClaimRepliesAreStatedPlainly() {
    func outcome(_ status: Int, _ body: [String: Any] = [:]) -> ResetUseOutcome {
        ClaudeUsageAPI.resetOutcome(UsageFixtures.response(status, body))
    }
    #expect(outcome(200, ["result": "not_limited"]).didReset == false)
    #expect(outcome(200, ["result": "not_limited"]).message.contains("still yours"))
    #expect(outcome(200, ["result": "already_used"]).message == "That reset was already used.")
    #expect(outcome(429).message.contains("rate limiting"))
    #expect(outcome(403).message.contains("Sign in again"))
    #expect(outcome(500).message.contains("Nothing was used"))
}

@Test func anExpiredLiveLoginSpendsNothing() async throws {
    let sandbox = UsageSandbox(); defer { sandbox.cleanup() }
    try sandbox.setClaudeState(email: "developer@example.com")
    try sandbox.setLiveClaude(UsageFixtures.claudeCredential(expiresIn: -60))
    let http = FakeTransport { _, _ in UsageFixtures.response(200, [:]) }
    let outcome = await sandbox.service(http).useReset(.claude, savedEmail: nil, grantID: "full_reset_nov")
    #expect(!outcome.didReset)
    #expect(http.requests.isEmpty)
    #expect(outcome.message.hasSuffix("Nothing was used."))
}

@Test func codexResetIsConsumedLikeTheCodexClientDoes() async throws {
    let sandbox = UsageSandbox(); defer { sandbox.cleanup() }
    try sandbox.setCodexAuth(UsageFixtures.codexAuth(accessExpiry: UsageFixtures.now.timeIntervalSince1970 + 86_400))
    let reply = UsageFixtures.response(200, ["code": "reset", "windows_reset": 2] as [String: Any])
    let http = FakeTransport { _, _ in reply }
    let outcome = await sandbox.service(http).useReset(.codex, savedEmail: nil, grantID: nil)
    #expect(outcome.didReset)
    #expect(outcome.message == "Codex limits reset (2 windows).")
    let request = try #require(http.requests.first)
    #expect(http.requests.count == 1)
    #expect(request.method == "POST")
    #expect(request.url.absoluteString == "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits/consume")
    #expect(request.headers["ChatGPT-Account-Id"] == "acct-1")
    #expect(request.headers["Content-Type"] == "application/json")
    let sent = try #require(UsageParse.object(request.body ?? Data()))
    #expect((sent["redeem_request_id"] as? String)?.count == 36)
    #expect(sent["credit_id"] == nil)

    #expect(CodexUsageAPI.consumeOutcome(UsageFixtures.response(200, ["code": "nothing_to_reset"])).message.contains("still yours"))
    #expect(CodexUsageAPI.consumeOutcome(UsageFixtures.response(200, ["code": "no_credit"])).didReset == false)
}
