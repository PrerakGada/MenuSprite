import AppKit
import Foundation
import Testing
@testable import SystemMonitoring

private func catalogMetric(_ id: String) -> Metric? {
    MonitoringCatalog.base.first { $0.id == id }
}

private func mockValues(_ numbers: [String: Double], texts: [String: String] = [:], pace: [String: String] = [:]) -> DesignValues {
    DesignValues(
        formatted: { variable in
            guard let id = variable.readingID else { return variable.name }
            if let text = texts[id] { return text }
            return numbers[id].map { "\(Int($0))%" } ?? "—"
        },
        number: { $0.readingID.flatMap { numbers[$0] } },
        text: { $0.readingID.flatMap { texts[$0] } },
        aspect: { variable, _ in variable.readingID.flatMap { pace[$0] } }
    )
}

// MARK: - Codable & Backwards Compatibility

@Test func legacyNodeStyleJSONDecodesWithExactCurrentDefaults() throws {
    // Representative v1/v2 NodeStyle JSON containing none of the new optional keys.
    let legacyJSON = #"""
    {
      "color": "auto",
      "size": 12,
      "weight": "medium",
      "tabular": true,
      "opacity": 0.9,
      "align": "trailing",
      "gap": 4,
      "justify": "center",
      "padding": 3,
      "hidden": false,
      "shrinkToFit": false,
      "chargeInside": true,
      "maximum": 100
    }
    """#
    let decoded = try JSONDecoder().decode(NodeStyle.self, from: Data(legacyJSON.utf8))
    #expect(decoded.color == "auto")
    #expect(decoded.size == 12)
    #expect(decoded.weight == .medium)
    #expect(decoded.tabular == true)
    #expect(decoded.opacity == 0.9)
    #expect(decoded.align == .trailing)
    #expect(decoded.padding == 3)
    #expect(decoded.background == nil)
    #expect(decoded.cornerRadius == nil)
    #expect(decoded.barStyle == nil)
    #expect(decoded.fontDesign == nil)
    #expect(decoded.effectiveBarStyle == .vertical)
    #expect(decoded.effectiveFontDesign == .default)
    #expect(!decoded.hasBackground)

    // Minimal empty object also decodes to NodeStyle().
    let emptyDecoded = try JSONDecoder().decode(NodeStyle.self, from: Data("{}".utf8))
    #expect(emptyDecoded == NodeStyle())
}

@Test func newStylePrimitivesAndDotNodeRoundTripThroughCodable() throws {
    var rootStyle = NodeStyle()
    rootStyle.background = "pill"
    rootStyle.cornerRadius = 8
    rootStyle.fontDesign = .rounded
    rootStyle.padding = 6

    var bar = DesignNode.bar("cpu", style: .ring, size: 15, name: "Ring")
    bar.style.color = "blue"
    let dot = DesignNode.dot(size: 5, color: "green", name: "Online")
    var label = DesignNode.text([.literal("CPU "), .value("cpu")], size: 11, name: "Label")
    label.style.fontDesign = .monospaced

    let root = DesignNode(kind: .row, name: "Sprite", children: [dot, bar, label], style: rootStyle)
    let design = SpriteDesign(
        root: root,
        variables: [SpriteVariable(id: "cpu", name: "CPU", source: .reading(metric: "cpu.usage"))]
    )

    let data = try JSONEncoder().encode(design)
    let restored = try JSONDecoder().decode(SpriteDesign.self, from: data)
    #expect(restored == design)
    #expect(restored.root.style.background == "pill")
    #expect(restored.root.style.cornerRadius == 8)
    #expect(restored.root.style.fontDesign == .rounded)
    #expect(restored.root.style.hasBackground)
    #expect(restored.root.children[0].kind == .dot)
    #expect(restored.root.children[1].style.barStyle == .ring)
    #expect(restored.root.children[2].style.fontDesign == .monospaced)

    for style in BarStyle.allCases {
        var s = NodeStyle(); s.barStyle = style
        let r = try JSONDecoder().decode(NodeStyle.self, from: JSONEncoder().encode(s))
        #expect(r.barStyle == style && r.effectiveBarStyle == style)
    }
    for fontDesign in FontDesign.allCases {
        var s = NodeStyle(); s.fontDesign = fontDesign
        let r = try JSONDecoder().decode(NodeStyle.self, from: JSONEncoder().encode(s))
        #expect(r.fontDesign == fontDesign && r.effectiveFontDesign == fontDesign)
    }
}

// MARK: - Dot Node & Bluetooth Template Cleanup

@Test @MainActor func bluetoothTemplateUsesDotNodeInsteadOfLiftHack() throws {
    let template = try #require(SpriteTemplates.template("bluetooth.status"))
    let design = try #require(template.make(metric: catalogMetric).design)
    let nodes = design.root.flattened
    #expect(!nodes.contains { $0.name == "Lift" })
    let dot = try #require(nodes.first { $0.kind == .dot })
    #expect(dot.name == "Dot")
    #expect(dot.style.size == 5)
    #expect(dot.style.hidden)

    // When idle (no device connected), dot stays hidden so only the Bluetooth rune draws.
    let idle = DesignRenderer.render(design, values: mockValues([:], texts: ["bluetooth.state": "On"]), height: 24)
    #expect(!idle.placed.contains { $0.kind == .dot })

    // When headphones connect, the crisp green dot appears alongside the rune.
    let connected = DesignRenderer.render(
        design,
        values: mockValues(["bluetooth.connected": 1], texts: ["bluetooth.state": "On", "bluetooth.audio": "AirPods Pro"]),
        height: 24
    )
    let placedDot = try #require(connected.placed.first { $0.kind == .dot })
    #expect(placedDot.frame.width == 5 && placedDot.frame.height == 5)
    #expect(placedDot.color == "30D158")
    #expect(!connected.isTemplate)
    #expect(connected.size.width > idle.size.width)
}

@Test @MainActor func dotNodeRendersWithExpectedGeometryAndTemplateBehavior() throws {
    let autoDot = DesignNode.dot(size: 6, color: "auto", name: "AutoDot")
    let autoDesign = SpriteDesign(root: .row([autoDot]))
    let autoOut = DesignRenderer.render(autoDesign, values: mockValues([:]), height: 24)
    #expect(autoOut.isTemplate)
    let autoFrame = try #require(autoOut.placed.first { $0.kind == .dot }?.frame)
    #expect(autoFrame.width == 6 && autoFrame.height == 6)

    let greenDot = DesignNode.dot(size: 7, color: "green", name: "GreenDot")
    let greenOut = DesignRenderer.render(SpriteDesign(root: .row([greenDot])), values: mockValues([:]), height: 24)
    #expect(!greenOut.isTemplate)
    let greenFrame = try #require(greenOut.placed.first { $0.kind == .dot }?.frame)
    #expect(greenFrame.width == 7 && greenFrame.height == 7)
}

// MARK: - Bar Styles, Backgrounds, Font Designs & Retina Rendering

@Test @MainActor func allBarStylesMeasureAndRenderCleanly() throws {
    let cpuVar = SpriteVariable(id: "cpu", name: "CPU", source: .reading(metric: "cpu.usage"))
    var signatures: Set<String> = []

    for style in BarStyle.allCases {
        let bar = DesignNode.bar("cpu", style: style, name: "Bar")
        let design = SpriteDesign(root: .row([bar]), variables: [cpuVar])
        let mid = DesignRenderer.render(design, values: mockValues(["cpu.usage": 62]), height: 24)
        let empty = DesignRenderer.render(design, values: mockValues([:]), height: 24)
        let full = DesignRenderer.render(design, values: mockValues(["cpu.usage": 100]), height: 24)

        let placed = try #require(mid.placed.first { $0.kind == .bar })
        #expect(placed.frame.minY >= 0 && placed.frame.maxY <= 24)
        #expect(mid.signature != empty.signature)
        #expect(mid.signature != full.signature)
        signatures.insert(mid.signature)

        switch style {
        case .vertical:
            #expect(placed.frame.width == 9 && placed.frame.height == 22)
        case .horizontal:
            #expect(placed.frame.width == 28 && placed.frame.height == 6)
        case .segmented:
            #expect(placed.frame.width == 26 && placed.frame.height == 10)
        case .ring:
            #expect(placed.frame.width == 15 && placed.frame.height == 15)
        }
    }
    #expect(signatures.count == BarStyle.allCases.count)
}

@Test @MainActor func pillTintedAndColoredBackgroundsRenderWithExpectedTemplateFlag() {
    let cpuVar = SpriteVariable(id: "cpu", name: "CPU", source: .reading(metric: "cpu.usage"))
    let text = DesignNode.text([.literal("CPU "), .value("cpu")], size: 11)

    var plainRoot = DesignNode.row([text], gap: 4)
    plainRoot.style.padding = 0
    let plainOut = DesignRenderer.render(SpriteDesign(root: plainRoot, variables: [cpuVar]),
                                         values: mockValues(["cpu.usage": 45]), height: 24)

    var pillRoot = plainRoot
    pillRoot.style.background = "pill"
    let pillOut = DesignRenderer.render(SpriteDesign(root: pillRoot, variables: [cpuVar]),
                                        values: mockValues(["cpu.usage": 45]), height: 24)
    #expect(pillOut.isTemplate)
    #expect(pillOut.size.width > plainOut.size.width)
    #expect(pillOut.signature != plainOut.signature)

    var tintedRoot = plainRoot
    tintedRoot.style.background = "tinted"
    tintedRoot.style.cornerRadius = 5
    let tintedOut = DesignRenderer.render(SpriteDesign(root: tintedRoot, variables: [cpuVar]),
                                          values: mockValues(["cpu.usage": 45]), height: 24)
    #expect(!tintedOut.isTemplate)
    #expect(tintedOut.signature != pillOut.signature)

    var hexRoot = plainRoot
    hexRoot.style.background = "blue"
    let hexOut = DesignRenderer.render(SpriteDesign(root: hexRoot, variables: [cpuVar]),
                                       values: mockValues(["cpu.usage": 45]), height: 24)
    #expect(!hexOut.isTemplate)
}

@Test @MainActor func fontDesignInheritsFromContainerAndUpdatesSignature() {
    let cpuVar = SpriteVariable(id: "cpu", name: "CPU", source: .reading(metric: "cpu.usage"))
    var signatures: Set<String> = []
    for designKind in FontDesign.allCases {
        var root = DesignNode.row([DesignNode.text([.value("cpu")], size: 12)])
        root.style.fontDesign = designKind
        let out = DesignRenderer.render(SpriteDesign(root: root, variables: [cpuVar]),
                                        values: mockValues(["cpu.usage": 88]), height: 24)
        #expect(out.size.height == 24)
        signatures.insert(out.signature)
    }
    #expect(signatures.count == FontDesign.allCases.count)
}

@Test @MainActor func retinaRenderProducesCrispHighDPIBitmapBacking() throws {
    let cpuVar = SpriteVariable(id: "cpu", name: "CPU", source: .reading(metric: "cpu.usage"))
    var root = DesignNode.row([
        DesignNode.dot(size: 5, color: "green"),
        DesignNode.bar("cpu", style: .ring, size: 15),
        DesignNode.text([.value("cpu")], size: 11)
    ], gap: 4)
    root.style.background = "pill"
    root.style.padding = 6
    let design = SpriteDesign(root: root, variables: [cpuVar])

    let out2x = DesignRenderer.renderRetina(design, values: mockValues(["cpu.usage": 72]), height: 24, zoom: 1, scale: 2, dark: true)
    let rep2x = try #require(out2x.image.representations.compactMap { $0 as? NSBitmapImageRep }.first)
    #expect(rep2x.pixelsWide == Int(ceil(out2x.size.width * 2)))
    #expect(rep2x.pixelsHigh == Int(ceil(out2x.size.height * 2)))
    #expect(!out2x.image.isTemplate)

    let outZoomed = DesignRenderer.renderRetina(design, values: mockValues(["cpu.usage": 72]), height: 24, zoom: 3, scale: 2, dark: false)
    let repZoomed = try #require(outZoomed.image.representations.compactMap { $0 as? NSBitmapImageRep }.first)
    #expect(outZoomed.size == out2x.size) // 1x point coordinates preserved for hit-testing
    #expect(outZoomed.image.size.width == ceil(out2x.size.width * 3))
    #expect(repZoomed.pixelsWide == Int(ceil(out2x.size.width * 3) * 2))
    #expect(repZoomed.pixelsHigh == Int(ceil(out2x.size.height * 3) * 2))
}

// MARK: - Layout Switcher Conversions

@Test @MainActor func layoutSwitcherPreservesReadingsLabelsIconsRulesAndBoardsAcrossAllLayouts() throws {
    var config = SpriteConfiguration(name: "RAM", symbol: "memorychip", metricIDs: ["memory.usage"])
    config.layout = .stacked
    config.colorRule = .memoryPressure
    config.showLabels = true
    var design = SpriteDesign.migrated(from: config, metric: catalogMetric)
    design.board = BoardDesign(root: .stack([BoardBlock(kind: .text, segments: [.literal("Memory board")])]))

    #expect(design.inferredQuickLayout == .stacked)
    #expect(design.displayedReadingIDs == ["memory.usage"])
    #expect(design.ruleOnlyReadingIDs == ["memory.pressure"])

    var current = design
    for target in [SpriteQuickLayout.inline, .twoRows, .bar, .ring, .pill, .stacked] {
        current.convertLayout(to: target)

        #expect(current.inferredQuickLayout == target, "expected inferred layout \(target)")
        #expect(current.displayedReadingIDs == ["memory.usage"], "lost reading on \(target)")
        #expect(current.ruleOnlyReadingIDs == ["memory.pressure"], "lost rule-only reading on \(target)")
        #expect(current.board == design.board, "lost board on \(target)")

        // Icon and label survive every transition.
        let icon = try #require(current.root.flattened.first { $0.kind == .icon }, "lost icon on \(target)")
        #expect(icon.symbol == "memorychip")
        let label = try #require(current.root.flattened.first { $0.name == "Label" }, "lost label on \(target)")
        #expect(label.segments == [.literal("RAM")])

        // Rule targets were remapped to real nodes in the new tree and still evaluate properly.
        var pruned = current; pruned.prune()
        #expect(pruned == current, "rule target went stale on \(target)")
        let eval = SpriteRules.evaluate(current, values: mockValues([:], texts: ["memory.pressure": "Critical"]))
        #expect(eval[label.id]?.color == "FF453A", "memory pressure rule did not color label on \(target)")

        // Every converted layout renders cleanly within menu-bar bounds.
        let rendered = DesignRenderer.render(current, values: mockValues(["memory.usage": 68], texts: ["memory.pressure": "Normal"]), height: 24)
        #expect(rendered.size.height == 24)
        for piece in rendered.placed {
            #expect(piece.frame.minY >= 0 && piece.frame.maxY <= 24, "\(target): \(piece.id) overflowed \(piece.frame)")
        }
    }
}

@Test func layoutSwitcherPreservesMultipleReadingsAndDistinctColors() {
    var network = SpriteConfiguration(name: "Network", symbol: "network", metricIDs: ["network.upload", "network.download"])
    network.layout = .twoRows
    network.colorRule = .networkDirection
    network.showIcon = false
    var design = SpriteDesign.migrated(from: network, metric: catalogMetric)

    for target in [SpriteQuickLayout.stacked, .pill, .bar, .ring, .inline, .twoRows] {
        design.convertLayout(to: target)
        #expect(design.displayedReadingIDs == ["network.upload", "network.download"], "failed on \(target)")
        #expect(design.root.flattened.contains { $0.style.color == "FF9F0A" }, "lost upload orange on \(target)")
        #expect(design.root.flattened.contains { $0.style.color == "30D158" }, "lost download green on \(target)")
    }
}

@Test func layoutSwitcherPreservesSplitPercentRuleOnAIPaceSprites() throws {
    var config = SpriteConfiguration(name: "Claude", symbol: "terminal", metricIDs: ["ai.claude.session"])
    config.layout = .stacked
    config.colorRule = .usagePacePercent
    let ai = Metric("ai.claude.session", "Claude session", "Claude", .ai, .percent, "", source: "")
    var design = SpriteDesign.migrated(from: config, metric: { $0 == ai.id ? ai : catalogMetric($0) })

    for target in [SpriteQuickLayout.pill, .inline, .ring, .stacked] {
        design.convertLayout(to: target)
        let percent = try #require(design.root.flattened.first { $0.name == "%" }, "lost split % on \(target)")
        let ahead = SpriteRules.evaluate(design, values: mockValues(["ai.claude.session": 40], pace: ["ai.claude.session": "ahead"]))
        #expect(ahead[percent.id]?.color == SpriteDesign.paceColors.ahead, "pace rule broke on \(target)")
        let missing = SpriteRules.evaluate(design, values: mockValues([:]))
        #expect(missing[percent.id]?.hidden == true, "missing rule broke on \(target)")
    }
}

@Test @MainActor func layoutSwitcherHandlesPureLiteralSpriteWithoutVariables() {
    var design = SpriteDesign(root: .row([DesignNode.text([.literal("Hello")], size: 12, name: "Greeting")]))
    for target in SpriteQuickLayout.allCases {
        design.convertLayout(to: target)
        let texts = design.root.flattened.filter { $0.kind == .text }
        #expect(texts.contains { $0.segments == [.literal("Hello")] }, "lost literal text on \(target)")
        let rendered = DesignRenderer.render(design, values: mockValues([:]), height: 24)
        #expect(rendered.accessibilityText.contains("Hello"))
    }
}
