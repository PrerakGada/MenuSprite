import AgentProtocol
import CryptoKit
import Foundation

/// Strict gating so off-screen render harnesses, headless validators, and test runs never initiate live network traffic.
public enum CommunityCatalogGating {
    public static func allowsNetwork(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["SWIFT_TESTING_ENABLED"] != nil {
            return false
        }
        for arg in arguments where arg.hasPrefix("--") {
            if arg.hasSuffix("-render") || arg.hasPrefix("--render-")
                || arg.hasSuffix("-validate") || arg.hasSuffix("-measure")
                || arg == "--agent-sandbox" || arg == "--data-dir" {
                return false
            }
        }
        return true
    }
}

/// One entry in MenuSprite's Discover / Community catalog index.
public struct CommunityEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: SpriteBundleKind
    public var title: String
    public var summary: String
    public var author: SpriteBundleAuthor
    public var category: String
    public var tags: [String]
    public var icon: String
    public var version: String
    public var minAppVersion: String?
    public var hasCommands: Bool
    public var requires: [String]
    /// Static stand-in values for rendering a crisp preview chip without running commands.
    public var previewValues: [String: JSONValue]?
    /// Lightweight inline `SpriteSpec` face object so cards can render live/static previews before downloading.
    public var faceSpec: JSONValue?
    /// Optional embedded `.menusprite` payload for bundled starter items (works 100% offline).
    public var embeddedBundle: JSONValue?
    /// HTTPS URL to download the full `.menusprite` file.
    public var bundleURL: String?
    /// Expected lowercase 64-char hex SHA-256 of the downloaded `.menusprite` bytes.
    public var sha256: String?
    public var featured: Bool?

    public init(
        id: String,
        kind: SpriteBundleKind = .sprite,
        title: String,
        summary: String,
        author: SpriteBundleAuthor,
        category: String,
        tags: [String] = [],
        icon: String = "sparkles",
        version: String = "1.0.0",
        minAppVersion: String? = nil,
        hasCommands: Bool = false,
        requires: [String] = [],
        previewValues: [String: JSONValue]? = nil,
        faceSpec: JSONValue? = nil,
        embeddedBundle: JSONValue? = nil,
        bundleURL: String? = nil,
        sha256: String? = nil,
        featured: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.author = author
        self.category = category
        self.tags = tags
        self.icon = icon
        self.version = version
        self.minAppVersion = minAppVersion
        self.hasCommands = hasCommands
        self.requires = requires
        self.previewValues = previewValues
        self.faceSpec = faceSpec
        self.embeddedBundle = embeddedBundle
        self.bundleURL = bundleURL
        self.sha256 = sha256
        self.featured = featured
    }
}

/// Top-level JSON index served from `menusprite.prerakgada.in/community/index.json` or bundled in Resources.
public struct CommunityIndex: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var updatedAt: String
    public var featured: [String]
    public var items: [CommunityEntry]

    public init(schemaVersion: Int = 1, updatedAt: String = "", featured: [String] = [], items: [CommunityEntry] = []) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.featured = featured
        self.items = items
    }

    public var categories: [String] {
        var seen: Set<String> = []
        return items.map(\.category).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public var featuredItems: [CommunityEntry] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = featured.compactMap { byID[$0] }
        if !ordered.isEmpty { return ordered }
        return items.filter { $0.featured == true }
    }

    /// Pure search and filter over catalog items.
    public func filter(
        query: String = "",
        category: String? = nil,
        kind: SpriteBundleKind? = nil,
        safeOnly: Bool = false
    ) -> [CommunityEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if let category, !category.isEmpty, item.category.caseInsensitiveCompare(category) != .orderedSame {
                return false
            }
            if let kind, item.kind != kind {
                return false
            }
            if safeOnly && item.hasCommands {
                return false
            }
            guard !needle.isEmpty else { return true }
            let haystack = ([item.title, item.summary, item.category, item.author.name, item.id] + item.tags + item.requires)
                .joined(separator: " ")
            return haystack.localizedStandardContains(needle)
        }
    }
}

/// Mockable HTTP transport for community index and `.menusprite` bundle downloads.
public protocol CommunityHTTPTransport: Sendable {
    func fetch(request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Ephemeral URLSession transport: no cookies, 15 s timeout, rejects redirects away from HTTPS.
public struct URLSessionCommunityTransport: CommunityHTTPTransport {
    public static let defaultTimeout: TimeInterval = 15

    public init() {}

    public func fetch(request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = Self.defaultTimeout
        config.timeoutIntervalForResource = Self.defaultTimeout
        let delegate = HTTPSRedirectGuardDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CommunityError.invalidCatalog("Non-HTTP response.")
        }
        return (data, http)
    }
}

private final class HTTPSRedirectGuardDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard request.url?.scheme?.lowercased() == "https" else { return nil }
        return request
    }
}

/// Errors produced when loading the community index or downloading a `.menusprite` bundle.
public enum CommunityError: Error, Sendable, Equatable, CustomStringConvertible {
    case insecureURL(String)
    case payloadTooLarge(bytes: Int, limit: Int)
    case sha256Mismatch(expected: String, actual: String)
    case httpStatus(Int)
    case invalidCatalog(String)
    case networkDisabled
    case missingBundleSource

    public var description: String {
        switch self {
        case .insecureURL(let raw):
            return "Only https:// URLs are allowed for MenuSprite imports (got “\(raw)”)."
        case .payloadTooLarge(let bytes, let limit):
            return "Download is \(bytes / 1024) KiB, exceeding the \(limit / (1024 * 1024)) MiB safety cap."
        case .sha256Mismatch(let expected, let actual):
            return "Integrity check failed (SHA-256 mismatch: expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .httpStatus(let code):
            return "Server returned HTTP \(code)."
        case .invalidCatalog(let detail):
            return "Could not read community catalog: \(detail)"
        case .networkDisabled:
            return "Network access is disabled in this mode."
        case .missingBundleSource:
            return "This catalog entry has neither an embedded bundle nor a download URL."
        }
    }
}

/// Where a loaded `CommunityIndex` came from.
public enum CommunityCatalogSource: String, Sendable, Equatable {
    case remote
    case cache
    case bundled
}

/// Result of loading the community catalog.
public struct CommunityCatalogLoadResult: Sendable, Equatable {
    public var index: CommunityIndex
    public var source: CommunityCatalogSource
    public var error: String?

    public init(index: CommunityIndex, source: CommunityCatalogSource, error: String? = nil) {
        self.index = index
        self.source = source
        self.error = error
    }
}

/// Lazy HTTPS community catalog client with ETag caching, offline starter fallback, and SHA-256 verification.
public struct CommunityCatalogClient: Sendable {
    public static let defaultIndexURL = URL(string: "https://menusprite.prerakgada.in/community/index.json")!
    public static let defaultCacheTTL: TimeInterval = 6 * 3600
    public static let starterResourceName = "StarterCommunityCatalog"

    public var indexURL: URL
    public var cacheDirectory: URL
    public var cacheTTL: TimeInterval
    public var transport: any CommunityHTTPTransport
    public var now: @Sendable () -> Date

    public init(
        indexURL: URL = CommunityCatalogClient.defaultIndexURL,
        cacheDirectory: URL = CommunityCatalogClient.defaultCacheDirectory(),
        cacheTTL: TimeInterval = CommunityCatalogClient.defaultCacheTTL,
        transport: any CommunityHTTPTransport = URLSessionCommunityTransport(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.indexURL = indexURL
        self.cacheDirectory = cacheDirectory
        self.cacheTTL = cacheTTL
        self.transport = transport
        self.now = now
    }

    public static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MenuSprite", isDirectory: true)
    }

    /// Lowercase 64-character hex SHA-256 digest.
    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Validates that a remote import URL uses HTTPS and has a valid host.
    public static func validateRemoteURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            throw CommunityError.insecureURL(raw)
        }
        return url
    }

    /// Loads the offline starter catalog bundled inside `Contents/Resources/StarterCommunityCatalog.json`.
    public static func loadBundledCatalog(
        bundle: Bundle = .main,
        resourceName: String = starterResourceName,
        explicitURL: URL? = nil
    ) throws -> CommunityIndex {
        let url = explicitURL ?? bundle.url(forResource: resourceName, withExtension: "json")
        guard let url else {
            throw CommunityError.invalidCatalog("Starter catalog resource \(resourceName).json not found.")
        }
        let data = try Data(contentsOf: url)
        return try decodeIndex(data)
    }

    /// Loads the community index lazily: fresh cache (<6 h) → remote HTTPS with ETag → stale cache → bundled fallback.
    public func loadIndex(
        forceRefresh: Bool = false,
        allowNetwork: Bool = CommunityCatalogGating.allowsNetwork(),
        bundledFallback: CommunityIndex? = nil
    ) async -> CommunityCatalogLoadResult {
        let cached = readCache()
        let fallback = bundledFallback ?? (try? Self.loadBundledCatalog()) ?? CommunityIndex()

        if !forceRefresh, let cached, now().timeIntervalSince(cached.meta.fetchedAt) < cacheTTL {
            return CommunityCatalogLoadResult(index: cached.index, source: .cache, error: nil)
        }
        guard allowNetwork else {
            if let cached { return CommunityCatalogLoadResult(index: cached.index, source: .cache, error: nil) }
            return CommunityCatalogLoadResult(index: fallback, source: .bundled, error: nil)
        }

        do {
            let url = try Self.validateRemoteURL(indexURL.absoluteString)
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("MenuSprite", forHTTPHeaderField: "User-Agent")
            if let etag = cached?.meta.etag, !etag.isEmpty {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }

            let (data, response) = try await transport.fetch(request: request)
            if response.statusCode == 304, let cached {
                writeCacheMeta(CacheMeta(etag: response.value(forHTTPHeaderField: "ETag") ?? cached.meta.etag, fetchedAt: now()))
                return CommunityCatalogLoadResult(index: cached.index, source: .cache, error: nil)
            }
            guard (200...299).contains(response.statusCode) else {
                throw CommunityError.httpStatus(response.statusCode)
            }
            guard data.count <= SpriteBundleFormat.maxBundleBytes else {
                throw CommunityError.payloadTooLarge(bytes: data.count, limit: SpriteBundleFormat.maxBundleBytes)
            }
            let index = try Self.decodeIndex(data)
            let etag = response.value(forHTTPHeaderField: "ETag")
            writeCache(data: data, meta: CacheMeta(etag: etag, fetchedAt: now()))
            return CommunityCatalogLoadResult(index: index, source: .remote, error: nil)
        } catch {
            if let cached {
                return CommunityCatalogLoadResult(index: cached.index, source: .cache, error: "\(error)")
            }
            return CommunityCatalogLoadResult(index: fallback, source: .bundled, error: "\(error)")
        }
    }

    /// Resolves a `.menusprite` bundle for a catalog entry, preferring embedded bundles when offline
    /// and verifying SHA-256 for every remote download.
    public func fetchBundle(
        for entry: CommunityEntry,
        allowNetwork: Bool = CommunityCatalogGating.allowsNetwork()
    ) async throws -> SpriteBundle {
        if let embedded = entry.embeddedBundle, (entry.bundleURL == nil || !allowNetwork) {
            return try SpriteBundle.decode(embedded)
        }
        if let urlString = entry.bundleURL {
            do {
                return try await fetchBundle(from: urlString, expectedSHA256: entry.sha256, allowNetwork: allowNetwork)
            } catch {
                if let embedded = entry.embeddedBundle {
                    return try SpriteBundle.decode(embedded)
                }
                throw error
            }
        }
        if let embedded = entry.embeddedBundle {
            return try SpriteBundle.decode(embedded)
        }
        throw CommunityError.missingBundleSource
    }

    /// Downloads and validates a `.menusprite` bundle from an HTTPS URL, enforcing the 4 MiB cap and optional SHA-256.
    public func fetchBundle(
        from urlString: String,
        expectedSHA256: String? = nil,
        allowNetwork: Bool = CommunityCatalogGating.allowsNetwork()
    ) async throws -> SpriteBundle {
        let url = try Self.validateRemoteURL(urlString)
        guard allowNetwork else { throw CommunityError.networkDisabled }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("\(SpriteBundleFormat.mimeType), application/json", forHTTPHeaderField: "Accept")
        request.setValue("MenuSprite", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await transport.fetch(request: request)
        guard (200...299).contains(response.statusCode) else {
            throw CommunityError.httpStatus(response.statusCode)
        }
        guard data.count <= SpriteBundleFormat.maxBundleBytes else {
            throw CommunityError.payloadTooLarge(bytes: data.count, limit: SpriteBundleFormat.maxBundleBytes)
        }
        if let expected = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !expected.isEmpty {
            let actual = Self.sha256Hex(of: data)
            guard actual == expected else {
                throw CommunityError.sha256Mismatch(expected: expected, actual: actual)
            }
        }
        return try SpriteBundle.decode(data)
    }

    // MARK: - Cache Storage

    private struct CacheMeta: Codable, Sendable {
        var etag: String?
        var fetchedAt: Date
    }

    private var indexCacheURL: URL { cacheDirectory.appendingPathComponent("community-index.json") }
    private var metaCacheURL: URL { cacheDirectory.appendingPathComponent("community-index.meta.json") }

    private static func decodeIndex(_ data: Data) throws -> CommunityIndex {
        do {
            let index = try JSONDecoder().decode(CommunityIndex.self, from: data)
            guard index.schemaVersion == 1 else {
                throw CommunityError.invalidCatalog("Unsupported schemaVersion \(index.schemaVersion).")
            }
            return index
        } catch let error as CommunityError {
            throw error
        } catch {
            throw CommunityError.invalidCatalog(error.localizedDescription)
        }
    }

    private func readCache() -> (index: CommunityIndex, meta: CacheMeta)? {
        guard let data = try? Data(contentsOf: indexCacheURL),
              let metaData = try? Data(contentsOf: metaCacheURL),
              let index = try? Self.decodeIndex(data),
              let meta = try? JSONDecoder().decode(CacheMeta.self, from: metaData) else {
            return nil
        }
        return (index, meta)
    }

    private func writeCache(data: Data, meta: CacheMeta) {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? data.write(to: indexCacheURL, options: .atomic)
        writeCacheMeta(meta)
    }

    private func writeCacheMeta(_ meta: CacheMeta) {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(meta) {
            try? encoded.write(to: metaCacheURL, options: .atomic)
        }
    }
}
