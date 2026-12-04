import Foundation

/// Anthropic's own answer to "whose login is this". Once Claude Code rotates its tokens no saved copy
/// matches the live login, and `~/.claude.json` can still name a previous account, so a switch or save
/// asks the OAuth profile endpoint before filing the live login under an email.
public enum LiveClaudeIdentity: Sendable, Equatable {
    case verified(tokenFingerprint: String, email: String)
    /// Anthropic rejected the login and refreshing it reported an expired session: nothing worth saving.
    case expired(tokenFingerprint: String)
    /// No answer (offline, server error, unexpected response). Nothing is filed under a guess.
    case unconfirmed(String)
}

enum ClaudeProfileAPI {
    static let url = URL(string: "https://api.anthropic.com/api/oauth/profile")!

    enum Answer: Sendable, Equatable {
        case email(String)
        case rejected
        case failed(String)
    }

    static func request(accessToken: String) -> HTTPRequest {
        HTTPRequest(method: "GET", url: url, headers: [
            "Authorization": "Bearer \(accessToken.trimmingCharacters(in: .whitespacesAndNewlines))",
            "Accept": "application/json",
            "anthropic-beta": "oauth-2025-04-20",
            "User-Agent": ClaudeUsageAPI.userAgent
        ], timeout: 10)
    }

    /// The plan's name as Anthropic shows it ("Ultra", "Max"), from `organization.plan_display_name`.
    /// The login's own `subscriptionType`/`rateLimitTier` are written once at sign-in and do not name
    /// newer plans: on 27 Nov 2026 an Ultra login still read "max" / "default_claude_max_20x".
    static func planName(_ response: HTTPResponse) -> String? {
        guard response.isSuccess, let body = UsageParse.object(response.body),
              let organization = body["organization"] as? [String: Any] else { return nil }
        if let name = CredentialJSON.nonEmpty(organization["plan_display_name"]) { return name }
        guard let label = CredentialJSON.nonEmpty(organization["plan_display_label"]) else { return nil }
        return label.hasSuffix(" plan") ? String(label.dropLast(5)) : label
    }

    /// The organization a login belongs to, which a reset claim is addressed to.
    static func organizationID(accessToken: String, http: any HTTPTransport) async -> String? {
        guard let response = try? await http.send(request(accessToken: accessToken)), response.isSuccess,
              let body = UsageParse.object(response.body) else { return nil }
        return CredentialJSON.nonEmpty((body["organization"] as? [String: Any])?["uuid"])
    }

    static func answer(_ credential: ClaudeCredential, http: any HTTPTransport) async -> Answer {
        let response: HTTPResponse
        do {
            response = try await http.send(request(accessToken: credential.accessToken))
        } catch {
            return .failed("Could not reach Anthropic to confirm which Claude account is signed in.")
        }
        if response.statusCode == 401 || response.statusCode == 403 { return .rejected }
        guard response.isSuccess, let body = UsageParse.object(response.body),
              let email = CredentialJSON.nonEmpty((body["account"] as? [String: Any])?["email"]),
              AIAccountPaths.isUsableEmail(email) else {
            return .failed("Anthropic did not confirm which Claude account is signed in (HTTP \(response.statusCode)).")
        }
        return .email(email)
    }
}

extension AccountSwitcher {
    /// Nil when no verifier is configured or nothing is signed in; the state file is trusted then.
    /// Runs outside the credential gate. A rejected token is never refreshed from here: the CLI owns
    /// the live login and renews it itself, so the answer is "unconfirmed" until it does.
    func confirmLiveClaudeIdentity() async -> LiveClaudeIdentity? {
        guard let http, let credential = (try? readLiveClaude()).flatMap(ClaudeCredential.init(json:)) else { return nil }
        switch await ClaudeProfileAPI.answer(credential, http: http) {
        case .email(let email):
            VerifiedClaudeLogins.shared.remember(email, forFingerprint: credential.tokenFingerprint)
            return .verified(tokenFingerprint: credential.tokenFingerprint, email: email)
        case .failed(let reason):
            return .unconfirmed(reason)
        case .rejected:
            guard let usage else { return .unconfirmed("Anthropic rejected the signed-in Claude login.") }
            let refresh = await usage.activeUsage(.claude, force: true)
            if let current = (try? readLiveClaude()).flatMap(ClaudeCredential.init(json:)),
               current.tokenFingerprint != credential.tokenFingerprint,
               case .email(let email) = await ClaudeProfileAPI.answer(current, http: http) {
                return .verified(tokenFingerprint: current.tokenFingerprint, email: email)
            }
            if case .failure(.sessionExpired) = refresh { return .expired(tokenFingerprint: credential.tokenFingerprint) }
            if case .failure(.awaitingCLIRenewal) = refresh {
                return .unconfirmed("The signed-in Claude login has expired; Claude Code renews it the next time it runs.")
            }
            return .unconfirmed("Anthropic rejected the signed-in Claude login.")
        }
    }
}
