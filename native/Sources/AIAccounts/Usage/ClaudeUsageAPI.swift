import Foundation

struct ClaudeTokenResponse: Sendable, Equatable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Double?
}

/// Anthropic's OAuth usage endpoint — the source behind Claude Code's own usage screen and OpenUsage.
enum ClaudeUsageAPI {
    /// `cedar_ember=1` asks the endpoint to include the banked resets the account holds, as Claude
    /// Code's own `/limit-reset` read does. Everything else in the body is unchanged.
    static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage?cedar_ember=1")!
    /// The program name Claude Code sends when it spends a banked reset.
    static let resetProgram = "cedar_ember"
    static let tokenURL = URL(string: "https://platform.claude.com/v1/oauth/token")!
    static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    static let scopes = "user:profile user:inference user:sessions:claude_code user:mcp_servers user:file_upload"
    static let userAgent = "claude-code/2.1.268"
    static let sessionSeconds: Double = 18_000
    static let weekSeconds: Double = 604_800

    static func usageRequest(accessToken: String) -> HTTPRequest {
        HTTPRequest(method: "GET", url: usageURL, headers: [
            "Authorization": "Bearer \(accessToken.trimmingCharacters(in: .whitespacesAndNewlines))",
            "Accept": "application/json",
            "Content-Type": "application/json",
            "anthropic-beta": "oauth-2025-04-20",
            "User-Agent": userAgent
        ], timeout: 10)
    }

    static func refreshRequest(refreshToken: String) -> HTTPRequest {
        let body: [String: Any] = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID, "scope": scopes]
        return HTTPRequest(method: "POST", url: tokenURL, headers: ["Content-Type": "application/json"],
                           body: try? JSONSerialization.data(withJSONObject: body), timeout: 15)
    }

    static func parseRefresh(_ response: HTTPResponse) throws -> ClaudeTokenResponse {
        if response.statusCode == 400 || response.statusCode == 401 {
            let body = UsageParse.object(response.body)
            let code = (body?["error"] as? String) ?? (body?["error_description"] as? String)
            // Without a recognized OAuth code the failure may be a proxy page, not an expired login.
            throw code == "invalid_grant" ? UsageError.sessionExpired : UsageError.requestFailed(status: response.statusCode)
        }
        guard response.isSuccess else { throw UsageError.requestFailed(status: response.statusCode) }
        guard let body = UsageParse.object(response.body), let access = body["access_token"] as? String, !access.isEmpty else {
            throw UsageError.invalidResponse
        }
        return ClaudeTokenResponse(accessToken: access, refreshToken: body["refresh_token"] as? String,
                                   expiresIn: UsageParse.number(body["expires_in"]))
    }

    static func snapshot(from response: HTTPResponse, credential: ClaudeCredential, email: String?, now: Date) throws -> UsageSnapshot {
        guard let body = UsageParse.object(response.body) else { throw UsageError.invalidResponse }
        var windows: [UsageWindow] = []
        func append(_ value: Any?, id: String, label: String, seconds: Double) {
            guard let object = value as? [String: Any], let used = UsageParse.number(object["utilization"]) else { return }
            windows.append(UsageWindow(id: id, label: label, usedPercent: used, resetsAt: UsageParse.date(object["resets_at"]), windowSeconds: seconds))
        }
        append(body["five_hour"], id: "session", label: "Session", seconds: sessionSeconds)
        append(body["seven_day"], id: "weekly", label: "Weekly", seconds: weekSeconds)
        append(body["seven_day_sonnet"], id: "sonnet", label: "Sonnet", seconds: weekSeconds)
        // Model-scoped weekly limits moved from `seven_day_<model>` keys into `limits[]`, and which
        // models appear there is the server's choice — map every one rather than the names we knew about.
        for scoped in scopedWeeklyWindows(body["limits"]) {
            windows.removeAll { $0.id == scoped.id }
            windows.append(scoped)
        }
        return UsageSnapshot(provider: .claude, accountEmail: email,
                             plan: UsageParse.claudePlan(subscriptionType: credential.subscriptionType, rateLimitTier: credential.rateLimitTier),
                             windows: windows, extraUsage: extraUsage(body), resetCredits: bankedResets(body["cedar_ember"]),
                             breakdown: breakdownRows(body["seven_day_breakdown"]), fetchedAt: now)
    }

    // MARK: Banked resets

    /// The `cedar_ember` block: the grants the account holds. Nil when the block is missing or the
    /// account is not eligible and holds nothing, so "no resets" is never claimed for an account the
    /// server did not answer for. Paused grants and spent ones are left out.
    static func bankedResets(_ value: Any?) -> ResetCredits? {
        guard let block = value as? [String: Any] else { return nil }
        let eligible = block["eligible"] as? Bool ?? false
        let cooldownUntil = UsageParse.date(block["cooldown_until"])
        let grants = (block["grants"] as? [Any] ?? []).compactMap { entry -> ResetGrant? in
            guard let grant = entry as? [String: Any], let id = UsageParse.text(grant["id"]),
                  let left = UsageParse.number(grant["resets_left"]), left >= 1,
                  grant["paused"] as? Bool != true else { return nil }
            let usable = grant["usable_now"] as? Bool ?? false
            let reason = usable ? nil : resetBlockedReason(UsageParse.text(grant["unavailable_reason"]),
                                                          requiresLimit: grant["use_requires_limit"] as? Bool ?? true,
                                                          cooldownUntil: cooldownUntil)
            return ResetGrant(id: id, label: UsageParse.text(grant["label"]) ?? "", left: Int(left),
                              expiresAt: UsageParse.date(grant["ends_at"]), usableNow: usable, unavailableReason: reason)
        }
        guard eligible || !grants.isEmpty else { return nil }
        return ResetCredits(available: grants.reduce(0) { $0 + $1.left },
                            expiries: grants.compactMap(\.expiresAt).sorted(), grants: grants)
    }

    /// The server's reason a grant cannot be spent yet, in the board's words.
    static func resetBlockedReason(_ code: String?, requiresLimit: Bool, cooldownUntil: Date?) -> String? {
        switch code {
        case "needs_limit": return "Usable once you reach a limit"
        case "cooldown":
            return cooldownUntil.map { "Usable again \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Cooling down"
        case "blocked_five_hour": return "Can't clear the 5-hour limit"
        case "blocked_seven_day": return "Can't clear the weekly limit"
        case "blocked_opus": return "Can't clear the Opus limit"
        case "blocked_sonnet": return "Can't clear the Sonnet limit"
        case "blocked_other": return "Can't clear the limit you're at"
        case "cannot_clear": return "Nothing for it to clear yet"
        case "unavailable": return "Not available right now"
        case nil: return requiresLimit ? "Usable once you reach a limit" : "Not usable right now"
        default: return "Not usable right now"
        }
    }

    /// Spends one use of a grant — the request Claude Code's `/limit-reset` sends. The request ID lets
    /// the server recognise a repeat of the same claim.
    static func resetRequest(accessToken: String, organizationID: String, grantID: String, requestID: String) -> HTTPRequest? {
        guard organizationID.allSatisfy({ $0.isHexDigit || $0 == "-" }),
              let url = URL(string: "https://api.anthropic.com/api/organizations/\(organizationID)/reset_rate_limits") else { return nil }
        let body: [String: Any] = ["program": resetProgram, "grant_id": grantID, "request_id": requestID]
        return HTTPRequest(method: "POST", url: url, headers: [
            "Authorization": "Bearer \(accessToken.trimmingCharacters(in: .whitespacesAndNewlines))",
            "Accept": "application/json",
            "Content-Type": "application/json",
            "anthropic-beta": "oauth-2025-04-20",
            "User-Agent": userAgent
        ], body: try? JSONSerialization.data(withJSONObject: body), timeout: 25)
    }

    static func resetOutcome(_ response: HTTPResponse) -> ResetUseOutcome {
        switch response.statusCode {
        case 429: return ResetUseOutcome(didReset: false, message: "Anthropic is rate limiting requests. Try again in a minute.")
        case 401, 403: return ResetUseOutcome(didReset: false, message: "Anthropic refused this login. Sign in again with Claude Code.")
        default: break
        }
        guard response.isSuccess, let body = UsageParse.object(response.body) else {
            return ResetUseOutcome(didReset: false, message: "The reset request failed (HTTP \(response.statusCode)). Nothing was used.")
        }
        let left = UsageParse.number(body["resets_left"]).map { Int($0) }
        switch body["result"] as? String {
        case "reset":
            return ResetUseOutcome(didReset: true, message: "Claude limit reset." + (left.map { " \($0) left." } ?? ""))
        case "already_used": return ResetUseOutcome(didReset: false, message: "That reset was already used.")
        case "not_limited": return ResetUseOutcome(didReset: false, message: "Nothing to reset yet: you haven't reached a limit. The reset is still yours.")
        case "cooldown":
            let until = UsageParse.date(body["cooldown_until"]).map { " until \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
            return ResetUseOutcome(didReset: false, message: "Resets are cooling down\(until). The reset is still yours.")
        case "ineligible": return ResetUseOutcome(didReset: false, message: "This account can't use a reset right now.")
        default: return ResetUseOutcome(didReset: false, message: "Anthropic didn't reset the limit. Reload to see what's left.")
        }
    }

    /// Every `kind: "weekly_scoped"` limit, identified by its model's display name. `session` and
    /// `weekly_all` entries in the same array repeat `five_hour`/`seven_day`, so they are left alone.
    private static func scopedWeeklyWindows(_ limits: Any?) -> [UsageWindow] {
        guard let entries = limits as? [Any] else { return [] }
        return entries.compactMap { entry -> UsageWindow? in
            guard let object = entry as? [String: Any], object["kind"] as? String == "weekly_scoped",
                  let model = (object["scope"] as? [String: Any])?["model"] as? [String: Any],
                  let display = UsageParse.text(model["display_name"]),
                  let used = UsageParse.number(object["percent"]) else { return nil }
            let id = display.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !id.isEmpty else { return nil }
            return UsageWindow(id: id, label: display, usedPercent: used,
                               resetsAt: UsageParse.date(object["resets_at"]), windowSeconds: weekSeconds)
        }
    }

    /// `spend` is the newer dollar-denominated shape; `extra_usage` is the older cents-based one. An
    /// allowance that is switched off still reports a real $0.00 — the record exists, it is just disabled.
    private static func extraUsage(_ body: [String: Any]) -> ExtraUsageSpend? {
        if let spend = body["spend"] as? [String: Any] {
            let exponent = UsageParse.number((spend["used"] as? [String: Any])?["exponent"]) ?? 2
            return ExtraUsageSpend(enabled: spend["enabled"] as? Bool ?? false,
                                   usedDollars: minorUnits(spend["used"], exponent: exponent) ?? 0,
                                   limitDollars: minorUnits(spend["limit"], exponent: exponent),
                                   percent: UsageParse.number(spend["percent"]),
                                   disabledReason: UsageParse.text(spend["disabled_reason"]))
        }
        guard let extra = body["extra_usage"] as? [String: Any] else { return nil }
        let usedCents = UsageParse.number(extra["used_credits"]) ?? 0
        let limitCents = UsageParse.number(extra["monthly_limit"])
        return ExtraUsageSpend(enabled: extra["is_enabled"] as? Bool ?? false, usedDollars: usedCents / 100,
                               limitDollars: (limitCents ?? 0) > 0 ? (limitCents ?? 0) / 100 : nil,
                               percent: UsageParse.number(extra["utilization"]),
                               disabledReason: UsageParse.text(extra["disabled_reason"]))
    }

    /// `{amount_minor, exponent}`, or a bare number in the same minor units. The currency code is not
    /// modelled: these readings are labelled in dollars, which is what the endpoint reports here.
    private static func minorUnits(_ value: Any?, exponent: Double) -> Double? {
        if let object = value as? [String: Any] {
            guard let minor = UsageParse.number(object["amount_minor"]) else { return nil }
            return minor / pow(10, UsageParse.number(object["exponent"]) ?? exponent)
        }
        return UsageParse.number(value).map { $0 / pow(10, exponent) }
    }

    /// The weekly window's split across surfaces (Claude Code, chats, Cowork, other).
    private static func breakdownRows(_ value: Any?) -> [UsageBreakdownRow] {
        guard let object = value as? [String: Any], let rows = object["rows"] as? [Any] else { return [] }
        return rows.compactMap { row -> UsageBreakdownRow? in
            guard let entry = row as? [String: Any], let key = UsageParse.text(entry["key"]),
                  let percent = UsageParse.number(entry["percent"]) else { return nil }
            return UsageBreakdownRow(id: key, label: UsageParse.text(entry["display_name"]) ?? key, percent: percent)
        }
    }
}
