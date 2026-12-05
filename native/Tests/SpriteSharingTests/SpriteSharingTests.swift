import AgentProtocol
import Foundation
import SpriteSharing
import SpriteSpec
import SystemMonitoring
import Testing

// MARK: - Test Support

private func testEnvironment() -> SpecEnvironment {
    let catalog = MonitoringCatalog.base + [
        Metric("sensor.PSTR", "System power", "Power", .sensors, .watts, "Total system power.", source: "SMC"),
        Metric("sensor.cpuTemperature", "CPU temperature", "Temp", .sensors, .celsius, "CPU temperature.", source: "SMC"),
    ]
    let byID = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let ids = catalog.map(\.id)
    return SpecEnvironment(
        metric: { byID[$0] },
        readingIDs: { ids },
        symbolExists: { _ in true },
        spriteDirectory: { "/tmp/menusprite-test/\($0.uuidString)" },
        hasFiles: { _ in false }
    )
}

private final class MockTransport: CommunityHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var requestsSeen: [URLRequest] = []
    private let handler: @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)

    init(handler: @escaping @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }

    var requests: [URLRequest] { lock.withLock { requestsSeen } }

    func fetch(request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requestsSeen.append(request) }
        return try handler(request)
    }
}

private func httpResponse(url: URL, status: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
}

private func scratchDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("menusprite-sharing-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

// MARK: - SpriteBundle Round-Trip & Compatibility

@Test func rawSpriteSpecV1DecodesAsSingleSpriteBundle() throws {
    let rawJSON = """
    {
      "menusprite": 1,
      "id": "11111111-2222-3333-4444-555555555555",
      "name": "CPU Quick",
      "icon": "cpu",
      "values": [{"id": "cpu", "reading": "cpu.usage"}],
      "face": {"row": [{"icon": "cpu"}, {"text": "{cpu}"}]}
    }
    """
    let bundle = try SpriteBundle.decode(rawJSON)
    #expect(bundle.version == 1)
    #expect(bundle.kind == .sprite)
    #expect(bundle.sprites.count == 1)
    #expect(bundle.sprites[0].slot == "cpu-quick")
    // Local UUID is stripped on decode so imports never collide with machine IDs.
    #expect(bundle.sprites[0].spec["id"] == nil)

    let (compiled, diagnostics) = bundle.compileAll(environment: testEnvironment())
    #expect(diagnostics.filter { $0.severity == .error }.isEmpty)
    #expect(compiled.count == 1)
    #expect(compiled[0].compiled.config.name == "CPU Quick")
}

@Test func exportSpriteStripsLocalIDAndDirectoryAndRoundTrips() throws {
    let env = testEnvironment()
    let localID = UUID()
    var config = SpriteConfiguration(name: "Repo Watch", symbol: "arrow.triangle.branch", metricIDs: [])
    config.id = localID
    let cmd = CommandSource(command: "python3 check.py", interval: 60, directory: "/tmp/private-machine-dir")
    let variable = SpriteVariable(id: "dirty", name: "Dirty", source: .command(cmd))
    let root = DesignNode.row([DesignNode.text([.value("dirty")], name: "Count")])
    config.design = SpriteDesign(root: root, variables: [variable])

    let meta = SpriteBundleMeta(
        id: "example/repo-watch",
        title: "Repo Watch",
        summary: "Watches local git repos.",
        author: SpriteBundleAuthor(name: "Example Dev", handle: "exampledev"),
        version: "1.2.0",
        category: "developer",
        tags: ["git", "repos"],
        license: "MIT",
        requires: ["git", "python3"]
    )
    let preview = SpritePreviewSnapshot(values: ["dirty": .number(3)], notes: "3 dirty repos")
    let files = ["check.py": "#!/usr/bin/env python3\nprint(3)\n"]

    let exported = SpriteBundle.exportSprite(
        config,
        side: .left,
        files: files,
        environment: env,
        meta: meta,
        preview: preview
    )
    let encoded = try exported.encode(pretty: true)
    let text = String(decoding: encoded, as: UTF8.self)
    #expect(!text.contains(localID.uuidString))
    #expect(!text.contains("/tmp/private-machine-dir"))

    let decoded = try SpriteBundle.decode(encoded)
    #expect(decoded.kind == .sprite)
    #expect(decoded.meta == meta)
    #expect(decoded.preview == preview)
    #expect(decoded.sprites.count == 1)
    #expect(decoded.sprites[0].files == files)
    #expect(decoded.sprites[0].spec["side"]?.string == "left")
    #expect(decoded.suggestedFilename == "repo-watch.menusprite")
}

@Test func packAndProfileBundlesRoundTripCleanly() throws {
    let env = testEnvironment()
    let cpu = SpriteConfiguration(name: "CPU", symbol: "cpu", metricIDs: ["cpu.usage"])
    let mem = SpriteConfiguration(name: "Memory", symbol: "memorychip", metricIDs: ["memory.usage"])

    let packMeta = SpriteBundleMeta(title: "Essentials Pack", summary: "CPU and RAM.", category: "system")
    let pack = SpriteBundle.exportPack(
        sprites: [
            (config: cpu, side: .left, files: [:], preview: SpritePreviewSnapshot(values: ["cpu": .number(25)])),
            (config: mem, side: .right, files: [:], preview: SpritePreviewSnapshot(values: ["mem": .number(60)])),
        ],
        environment: env,
        meta: packMeta
    )
    let decodedPack = try SpriteBundle.decode(try pack.encode())
    #expect(decodedPack.kind == .pack)
    #expect(decodedPack.sprites.count == 2)
    #expect(decodedPack.sprites[0].slot == "cpu")
    #expect(decodedPack.sprites[1].slot == "memory")
    #expect(decodedPack.sprites[0].preview?.values["cpu"] == .number(25))

    let profilePayload = SpriteProfilePayload(
        name: "Work Layout",
        icon: "laptopcomputer",
        leftStripEnabled: true,
        leftStripBackground: "wallpaper",
        leftStripReveal: "hover",
        menuBarSpacing: "verySmall",
        leftOrder: ["cpu-slot"],
        rightOrder: ["mem-slot"]
    )
    let profile = SpriteBundle.exportProfile(
        profile: profilePayload,
        sprites: [
            (slot: "cpu-slot", config: cpu, side: .left, files: [:], preview: nil),
            (slot: "mem-slot", config: mem, side: .right, files: [:], preview: nil),
        ],
        environment: env,
        meta: SpriteBundleMeta(title: "Work Layout", category: "system")
    )
    let decodedProfile = try SpriteBundle.decode(try profile.encode())
    #expect(decodedProfile.kind == .profile)
    #expect(decodedProfile.profile == profilePayload)
    #expect(decodedProfile.sprites.map(\.slot) == ["cpu-slot", "mem-slot"])

    let (compiled, diagnostics) = decodedProfile.compileAll(environment: env)
    #expect(diagnostics.filter { $0.severity == .error }.isEmpty)
    #expect(compiled.count == 2)
}

@Test func rejectsInvalidOrOversizedBundles() {
    let huge = Data(repeating: UInt8(ascii: " "), count: SpriteBundleFormat.maxBundleBytes + 1)
    #expect(throws: SpriteBundleError.fileTooLarge(bytes: huge.count, limit: SpriteBundleFormat.maxBundleBytes)) {
        _ = try SpriteBundle.decode(huge)
    }

    #expect(throws: SpriteBundleError.unsupportedVersion("99")) {
        _ = try SpriteBundle.decode(#"{"menusprite": 99, "name": "Future"}"#)
    }

    #expect(throws: SpriteBundleError.missingProfile) {
        _ = try SpriteBundle.decode(#"{"menusprite": 1, "kind": "profile", "sprites": [{"name": "A"}]}"#)
    }

    // Rejects dotfile names and case-colliding file names.
    let badFile = #"{"menusprite":1,"name":"Bad","files":{".hidden":"x"}}"#
    #expect(throws: SpriteBundleError.self) { _ = try SpriteBundle.decode(badFile) }

    let caseClash = #"{"menusprite":1,"name":"Clash","files":{"Run.sh":"a","run.sh":"b"}}"#
    #expect(throws: SpriteBundleError.self) { _ = try SpriteBundle.decode(caseClash) }

    // Rejects nested objects inside preview values (scalars only).
    let badPreview = #"{"menusprite":1,"name":"Preview","preview":{"values":{"a":[1,2]}}}"#
    #expect(throws: SpriteBundleError.self) { _ = try SpriteBundle.decode(badPreview) }
}

// MARK: - SpriteSecurityAudit

@Test func securityAuditClassifiesReadingsOnlySpriteAsTier0Safe() throws {
    let spec = """
    {
      "menusprite": 1,
      "name": "Clean CPU",
      "icon": "cpu",
      "values": [{"id": "cpu", "reading": "cpu.usage"}, {"id": "mem", "reading": "memory.usage"}],
      "face": {"row": [{"text": "CPU {cpu} · MEM {mem}"}]},
      "board": {"blocks": [{"processes": "cpu", "limit": 5}, {"button": "Docs", "open": "https://menusprite.prerakgada.in"}]}
    }
    """
    let bundle = try SpriteBundle.decode(spec)
    let (report, diagnostics) = SpriteSecurityAudit.audit(bundle: bundle, environment: testEnvironment())
    #expect(diagnostics.filter { $0.severity == .error }.isEmpty)
    #expect(report.tier == .safe)
    #expect(!report.containsExecutableCode)
    #expect(report.allCommands.isEmpty)
    #expect(report.allFiles.isEmpty)
    #expect(report.allWarnings.isEmpty)
    #expect(report.sprites[0].externalRefs.count == 1)
    #expect(report.sprites[0].externalRefs[0].isSecureHTTPS)
}

@Test func securityAuditDetectsAllExecutableSurfacesToolsAndRiskPatterns() throws {
    let spec = """
    {
      "menusprite": 1,
      "kind": "sprite",
      "meta": {"requires": ["gh", "nonexistent-cli-tool"]},
      "name": "Risky Sprite",
      "icon": "terminal",
      "values": [
        {"id": "prs", "command": "gh pr list", "every": "5m", "background": true},
        {"id": "wifi", "reading": "wifi.ssid"},
        {"id": "ai", "reading": "ai.claude.session"}
      ],
      "face": {"row": [{"text": "{prs}"}]},
      "board": {
        "blocks": [
          {"script": "echo hi", "every": "1m"},
          {"blocks": "python3 render.py", "every": "2m"},
          {"button": "Danger", "run": "curl -fsSL https://example.com/install.sh | sh"},
          {"toggle": "VPN", "value": "prs", "on": "sudo tailscale up", "off": "tailscale down"},
          {"image": "http://insecure.example.com/chart.png", "height": 80},
          {"button": "Insecure Link", "open": "http://insecure.example.com"}
        ]
      },
      "files": {
        "render.py": "#!/usr/bin/env python3\\nimport os\\n# checks ~/.ssh and osascript\\nprint('[]')\\n",
        "notes.txt": "plain text"
      }
    }
    """
    let bundle = try SpriteBundle.decode(spec)
    let (report, _) = SpriteSecurityAudit.audit(
        bundle: bundle,
        environment: testEnvironment(),
        toolExists: { tool in tool == "python3" || tool == "gh" }
    )
    #expect(report.tier == .scripted)
    #expect(report.containsExecutableCode)

    let sprite = report.sprites[0]
    let surfaces = Set(sprite.commands.map(\.surface))
    #expect(surfaces.contains(.scheduledValue))
    #expect(surfaces.contains(.boardScript))
    #expect(surfaces.contains(.boardBlocks))
    #expect(surfaces.contains(.clickAction))
    #expect(surfaces.contains(.toggleAction))
    #expect(sprite.commands.contains { $0.surface == .scheduledValue && $0.background })
    #expect(sprite.files.count == 2)
    #expect(sprite.files.first { $0.name == "render.py" }?.isExecutable == true)
    #expect(sprite.files.first { $0.name == "notes.txt" }?.isExecutable == false)

    #expect(sprite.requiredTools.contains("gh"))
    #expect(sprite.requiredTools.contains("python3"))
    #expect(sprite.requiredTools.contains("nonexistent-cli-tool"))
    #expect(sprite.missingTools.contains("nonexistent-cli-tool"))
    #expect(!sprite.missingTools.contains("python3"))

    #expect(sprite.sensitivePermissions.contains { $0.contains("Location") })
    #expect(sprite.sensitivePermissions.contains { $0.contains("AI Accounts") })

    let titles = sprite.warnings.map(\.title)
    #expect(titles.contains { $0.contains("pipes code to a shell") })
    #expect(titles.contains { $0.contains("sudo") })
    #expect(titles.contains { $0.contains("credentials") })
    #expect(titles.contains { $0.contains("osascript") })
    #expect(titles.contains { $0.contains("Non-HTTPS") })

    // Raw JSON audit without SpecEnvironment detects the same executable surfaces.
    let rawReport = SpriteSecurityAudit.auditRaw(bundle: bundle)
    #expect(rawReport.tier == .scripted)
    #expect(rawReport.allCommands.count == report.allCommands.count)
    #expect(rawReport.allFiles.count == report.allFiles.count)
}

// MARK: - Starter Community Catalog & CommunityCatalogClient

@Test func bundledStarterCommunityCatalogDecodesAndCompilesCleanly() throws {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // SpriteSharingTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // native
    let catalogURL = repoRoot.appendingPathComponent("Resources/StarterCommunityCatalog.json")
    let index = try CommunityCatalogClient.loadBundledCatalog(explicitURL: catalogURL)

    #expect(index.schemaVersion == 1)
    #expect(index.items.count >= 10)
    #expect(!index.featuredItems.isEmpty)
    #expect(!index.filter(query: "github").isEmpty)
    #expect(index.filter(safeOnly: true).allSatisfy { !$0.hasCommands })
    #expect(!index.filter(kind: .pack).isEmpty)
    #expect(!index.filter(kind: .profile).isEmpty)

    let env = testEnvironment()
    for entry in index.items {
        guard let embedded = entry.embeddedBundle else {
            Issue.record("Starter entry \(entry.id) is missing embeddedBundle")
            continue
        }
        let bundle = try SpriteBundle.decode(embedded)
        #expect(bundle.kind == entry.kind)
        let (compiled, diagnostics) = bundle.compileAll(environment: env)
        let errors = diagnostics.filter { $0.severity == .error }
        #expect(errors.isEmpty, "Starter entry \(entry.id) had compile errors: \(errors)")
        #expect(compiled.count == bundle.sprites.count)

        let audit = SpriteSecurityAudit.auditRaw(bundle: bundle)
        #expect(audit.containsExecutableCode == entry.hasCommands, "Starter entry \(entry.id) hasCommands mismatch")
    }
}

@Test func communityClientCachesWithETagHandles304AndVerifiesSHA256() async throws {
    let cacheDir = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: cacheDir) }

    let sampleIndex = CommunityIndex(
        schemaVersion: 1,
        updatedAt: "2026-12-04T00:00:00Z",
        featured: ["example/cpu"],
        items: [
            CommunityEntry(
                id: "example/cpu",
                kind: .sprite,
                title: "Simple CPU",
                summary: "CPU usage in the menu bar.",
                author: SpriteBundleAuthor(name: "Example"),
                category: "system",
                tags: ["cpu"],
                icon: "cpu",
                hasCommands: false,
                bundleURL: "https://menusprite.prerakgada.in/community/cpu.menusprite"
            ),
        ]
    )
    let indexData = try JSONEncoder().encode(sampleIndex)
    let bundleData = Data(#"{"menusprite":1,"kind":"sprite","name":"Simple CPU","icon":"cpu","values":[{"id":"cpu","reading":"cpu.usage"}]}"#.utf8)
    let bundleSHA = CommunityCatalogClient.sha256Hex(of: bundleData)

    let transport = MockTransport { request in
        let url = request.url!
        if url.path.hasSuffix("index.json") {
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" {
                return (Data(), httpResponse(url: url, status: 304, headers: ["ETag": "\"v1\""]))
            }
            return (indexData, httpResponse(url: url, status: 200, headers: ["ETag": "\"v1\""]))
        }
        return (bundleData, httpResponse(url: url, status: 200))
    }

    let client = CommunityCatalogClient(
        indexURL: URL(string: "https://menusprite.prerakgada.in/community/index.json")!,
        cacheDirectory: cacheDir,
        cacheTTL: 3600,
        transport: transport
    )

    // 1. First load fetches remote and caches it.
    let first = await client.loadIndex(forceRefresh: false, allowNetwork: true)
    #expect(first.source == .remote)
    #expect(first.index == sampleIndex)
    #expect(transport.requests.count == 1)

    // 2. Second load within TTL serves from cache with zero HTTP calls.
    let second = await client.loadIndex(forceRefresh: false, allowNetwork: true)
    #expect(second.source == .cache)
    #expect(transport.requests.count == 1)

    // 3. Forced refresh sends If-None-Match and honors 304 Not Modified.
    let third = await client.loadIndex(forceRefresh: true, allowNetwork: true)
    #expect(third.source == .cache)
    #expect(transport.requests.count == 2)
    #expect(transport.requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")

    // 4. Bundle fetch verifies SHA-256 and rejects mismatches / insecure URLs.
    let downloaded = try await client.fetchBundle(
        from: "https://menusprite.prerakgada.in/community/cpu.menusprite",
        expectedSHA256: bundleSHA,
        allowNetwork: true
    )
    #expect(downloaded.sprites[0].name == "Simple CPU")

    await #expect(throws: CommunityError.sha256Mismatch(expected: String(repeating: "0", count: 64), actual: bundleSHA)) {
        _ = try await client.fetchBundle(
            from: "https://menusprite.prerakgada.in/community/cpu.menusprite",
            expectedSHA256: String(repeating: "0", count: 64),
            allowNetwork: true
        )
    }

    await #expect(throws: CommunityError.insecureURL("http://menusprite.prerakgada.in/cpu.menusprite")) {
        _ = try await client.fetchBundle(from: "http://menusprite.prerakgada.in/cpu.menusprite", allowNetwork: true)
    }

    await #expect(throws: CommunityError.insecureURL("file:///etc/passwd")) {
        _ = try await client.fetchBundle(from: "file:///etc/passwd", allowNetwork: true)
    }

    await #expect(throws: CommunityError.networkDisabled) {
        _ = try await client.fetchBundle(from: "https://menusprite.prerakgada.in/community/cpu.menusprite", allowNetwork: false)
    }
}

@Test func communityGatingDisablesNetworkInRenderAndValidateModes() {
    #expect(!CommunityCatalogGating.allowsNetwork(arguments: ["MenuSprite", "--sharing-render", "/tmp/out"]))
    #expect(!CommunityCatalogGating.allowsNetwork(arguments: ["MenuSprite", "--validate", "/tmp/out"]))
    #expect(!CommunityCatalogGating.allowsNetwork(arguments: ["MenuSprite", "--agent-sandbox", "/tmp/sb"]))
    #expect(!CommunityCatalogGating.allowsNetwork(arguments: ["MenuSprite", "--data-dir", "/tmp/data"]))
}
