import AgentProtocol
import AppKit
import SwiftUI
import SystemMonitoring
import UniformTypeIdentifiers

extension BoardAction {
    /// A timeout as saved: the default (30 s) is saved as none, so a spec read back leaves it out.
    static func stored(timeout seconds: Double) -> Double? { seconds == defaultTimeout ? nil : seconds }
}

extension StudioModel {
    var board: BoardDesign? { design.board }
    var selectedBlock: BoardBlock? { boardSelection.flatMap { design.board?.root.find($0) } }

    func editBoard(coalesce: Bool = false, _ body: (inout BoardDesign) -> Void) {
        edit(coalesce: coalesce) { design in
            guard var board = design.board else { return }
            body(&board)
            design.board = board
            design.prune()
        }
    }
    func block<Value>(_ id: String, _ path: WritableKeyPath<BoardBlock, Value>, fallback: Value, coalesce: Bool = false) -> Binding<Value> {
        Binding(get: { self.design.board?.root.find(id)?[keyPath: path] ?? fallback },
                set: { value in self.editBoard(coalesce: coalesce) { $0.root.update(id) { $0[keyPath: path] = value } } })
    }
    /// Adds a new block of `kind` below the selected block (or at the end) and selects it.
    func addBlock(_ kind: String, edge: DropEdge = .below, target: String? = nil) {
        guard let block = freshBlock(kind) else { return }
        let target = target ?? boardSelection ?? design.board?.root.id ?? ""
        editBoard { board in if !board.insert(block, at: edge, of: target) { board.root.children.append(block) } }
        boardSelection = block.id
    }

    /// A new block with sensible contents drawn from the sprite's own values.
    func freshBlock(_ kind: String) -> BoardBlock? {
        guard let kind = BoardBlockKind(rawValue: kind) else { return nil }
        let readings = design.variables.filter { $0.readingID != nil }
        let first = design.variables.first?.id
        var block = BoardBlock(kind: kind, name: kind.title)
        switch kind {
        case .stack, .row: block.name = ""; block.style.spacing = 8
        case .card: block.segments = [.literal("Card")]; block.style.spacing = 8
        case .spacer: block.style.spacing = 12
        case .text: block.segments = [.literal("Text")]
        case .value: block.variable = first
        case .chart: block.variable = readings.first?.id; block.style.height = 44
        case .gauge: block.variable = readings.first { $0.readingID.map { store.metric($0).unit == .percent } ?? false }?.id ?? first
        case .stats: block.variables = design.variables.map(\.id)
        case .button:
            block.segments = [.literal("Open Activity Monitor")]; block.symbol = "gauge.with.dots.needle.50percent"
            block.action = BoardAction(kind: .openApp, value: "Activity Monitor")
        case .output:
            block.variable = design.variables.first { $0.command != nil }?.id; block.style.height = 90
        case .script:
            block.command = CommandSource(command: """
            echo "Hello from a script | sfimage=hand.wave"
            echo "---"
            echo "Uptime: $(uptime | sed 's/.*up \\([^,]*\\),.*/\\1/') | font=Menlo"
            echo "Open Activity Monitor | bash='open -a \\"Activity Monitor\\"' sfimage=arrow.up.forward.app"
            """, interval: 30)
        case .blocks:
            // Real data, so the first thing seen is a working example to change rather than a blank.
            block.command = CommandSource(command: """
            used=$(df -P / | awk 'NR==2 {sub("%", "", $5); print $5}')
            cat <<JSON
            {"blocks": [
              {"card": [
                {"text": "Printed by a script", "font": "headline"},
                {"gauge": ${used:-0}, "caption": "Startup disk", "detail": "${used:-0}% used"}
              ], "title": "Script blocks"}
            ]}
            JSON
            """, interval: 60)
        case .image: block.style.height = 120
        case .toggle:
            block.segments = [.literal("Example switch")]; block.symbol = "power"; block.variable = first
            block.action = BoardAction(kind: .runCommand, value: "echo 'Turned on'")
            block.offAction = BoardAction(kind: .runCommand, value: "echo 'Turned off'")
        case .processes: block.style.limit = 8; block.style.processKind = .memory
        case .energy: block.style.height = 640
        case .accounts: block.style.height = 520
        case .divider, .readings: break
        }
        return block
    }
}

/// Starter board templates shown when a sprite has no custom click board yet (and available from the board menu).
enum BoardStarterTemplate: String, CaseIterable, Identifiable {
    case classicPanel, metricDashboard, quickActions, scriptedPanel, blank

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classicPanel: "Classic Panel"
        case .metricDashboard: "Metric Dashboard"
        case .quickActions: "Quick Actions Card"
        case .scriptedPanel: "Scripted Panel"
        case .blank: "Blank Board"
        }
    }

    var symbol: String {
        switch self {
        case .classicPanel: "macwindow"
        case .metricDashboard: "chart.xyaxis.line"
        case .quickActions: "bolt.square"
        case .scriptedPanel: "terminal"
        case .blank: "doc"
        }
    }

    var summary: String {
        switch self {
        case .classicPanel: "Start from MenuSprite's built-in panel for this sprite's readings."
        case .metricDashboard: "Hero value card, live gauge, history chart, and full stats list."
        case .quickActions: "Compact stats overview with 1-click buttons to inspect, copy, or refresh."
        case .scriptedPanel: "Interactive SwiftBar-style rows and command runner button."
        case .blank: "A clean empty canvas with a single title block."
        }
    }

    @MainActor
    func make(for config: SpriteConfiguration, store: MonitoringStore) -> BoardDesign {
        let design = config.design ?? SpriteDesign()
        let firstVar = design.variables.first?.id
        let readingVars = design.variables.filter { $0.readingID != nil }
        let percentVar = readingVars.first { $0.readingID.map { store.metric($0).unit == .percent } ?? false }?.id ?? firstVar

        switch self {
        case .classicPanel:
            return BoardDesign.starter(for: config)

        case .metricDashboard:
            var blocks: [BoardBlock] = []
            if let firstVar {
                var big = BoardBlock(kind: .value, name: "Current", variable: firstVar)
                big.style.textStyle = .huge
                if let percentVar {
                    let gauge = BoardBlock(kind: .gauge, name: "Level", variable: percentVar)
                    var card = BoardBlock(kind: .card, name: "Overview",
                                          children: [BoardBlock(kind: .row, children: [big, gauge])],
                                          segments: [.literal(config.name)])
                    card.style.spacing = 8
                    blocks.append(card)
                } else {
                    var card = BoardBlock(kind: .card, name: "Overview", children: [big], segments: [.literal(config.name)])
                    card.style.spacing = 8
                    blocks.append(card)
                }
                var chart = BoardBlock(kind: .chart, name: "History", variable: firstVar)
                chart.style.height = 56
                blocks.append(chart)
            } else {
                blocks.append(BoardBlock.text(config.name, style: .title))
            }
            if !design.variables.isEmpty {
                blocks.append(BoardBlock(kind: .stats, name: "Values", variables: design.variables.map(\.id)))
            }
            return BoardDesign(root: .stack(blocks, spacing: 10), width: 360)

        case .quickActions:
            var blocks: [BoardBlock] = []
            if !design.variables.isEmpty {
                blocks.append(BoardBlock(kind: .stats, name: "Summary", variables: design.variables.map(\.id)))
            } else {
                blocks.append(BoardBlock.text(config.name, style: .headline))
            }
            var inspect = BoardBlock(kind: .button, name: "Inspect", segments: [.literal("Activity Monitor")], symbol: "gauge.with.dots.needle.50percent")
            inspect.action = BoardAction(kind: .openApp, value: "Activity Monitor")
            var refresh = BoardBlock(kind: .button, name: "Refresh", segments: [.literal("Refresh Now")], symbol: "arrow.clockwise")
            refresh.action = BoardAction(kind: .refresh)
            var actionsRow = BoardBlock(kind: .row, name: "Actions", children: [inspect, refresh])
            actionsRow.style.spacing = 8
            blocks.append(actionsRow)
            if let firstVar {
                var copyBtn = BoardBlock(kind: .button, name: "Copy", segments: [.literal("Copy Reading")], symbol: "doc.on.doc")
                copyBtn.action = BoardAction(kind: .copyText, value: "\(config.name): {\(firstVar)}")
                blocks.append(copyBtn)
            }
            return BoardDesign(root: .stack(blocks, spacing: 10), width: 340)

        case .scriptedPanel:
            var script = BoardBlock(kind: .script, name: "Script")
            script.command = CommandSource(command: """
            echo "\(config.name) | sfimage=\(config.symbol)"
            echo "---"
            echo "Host: $(scutil --get ComputerName 2>/dev/null || hostname) | font=Menlo"
            echo "Uptime: $(uptime | sed 's/.*up \\([^,]*\\),.*/\\1/') | font=Menlo"
            """, interval: 30)
            var runBtn = BoardBlock(kind: .button, name: "Refresh", segments: [.literal("Run Again")], symbol: "play.fill")
            runBtn.action = BoardAction(kind: .refresh)
            return BoardDesign(root: .stack([script, runBtn], spacing: 10), width: 360)

        case .blank:
            return BoardDesign(root: .stack([BoardBlock.text(config.name, style: .headline)], spacing: 10), width: 340)
        }
    }
}

/// The board surface: what opens when the sprite is clicked.
struct StudioBoardPane: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    @State private var addingBlock = false

    var body: some View {
        if let board = model.board {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("Click Board").font(.headline)
                    Text("Click a block to edit · drag to reorder").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button { addingBlock = true } label: {
                        Label("Add Block", systemImage: "plus")
                    }
                    .popover(isPresented: $addingBlock, arrowEdge: .bottom) {
                        AddBlockPopover(model: model, isPresented: $addingBlock)
                    }
                    Divider().frame(height: 16)
                    Toggle("Header", isOn: Binding(get: { board.showHeader }, set: { value in model.editBoard { $0.showHeader = value } }))
                        .toggleStyle(.checkbox)
                    Text("Width").font(.caption).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { board.width }, set: { value in model.editBoard(coalesce: true) { $0.width = value.rounded() } }),
                           in: BoardDesign.widths).frame(width: 86)
                    Text("\(Int(board.width)) pt").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                    Menu {
                        Menu("Replace with Template") {
                            ForEach(BoardStarterTemplate.allCases) { template in
                                Button {
                                    model.edit { $0.board = template.make(for: model.config, store: store) }
                                    model.boardSelection = nil
                                } label: {
                                    Label(template.title, systemImage: template.symbol)
                                }
                            }
                        }
                        Divider()
                        Button("Use Classic Panel Instead", role: .destructive) {
                            model.edit { $0.board = nil }
                            model.boardSelection = nil
                        }
                    } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Board templates and options")
                }
                .controlSize(.small).padding(.horizontal, 16).padding(.vertical, 10)
                Divider()
                HSplitView {
                    ScrollView([.vertical, .horizontal]) {
                        BoardView(config: model.config, environment: BoardEnvironment(monitoring: store, power: nil), editing: editing)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1)))
                            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                            .padding(20)
                            .onTapGesture { model.boardSelection = nil }
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                    .defaultScrollAnchor(.top)
                    .frame(minWidth: 320, maxWidth: .infinity)
                    .background(Color(nsColor: .underPageBackgroundColor))
                    VStack(spacing: 0) {
                        BoardOutline(model: model, addingBlock: $addingBlock).frame(minHeight: 120, maxHeight: 200)
                        Divider()
                        GeometryReader { proxy in
                            ScrollView { BoardInspector(model: model, store: store).padding(14).frame(width: proxy.size.width, alignment: .leading) }
                        }
                        .frame(minHeight: 220)
                    }
                    .frame(minWidth: 270, idealWidth: 300, maxWidth: 380)
                }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Click Board").font(.title3.weight(.semibold))
                        Text("Right now, clicking this sprite opens its classic panel: \(classicName). Pick a starter template below to build a custom board with values, charts, buttons, scripts, or MenuSprite panels.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(BoardStarterTemplate.allCases) { template in
                            Button {
                                model.edit { $0.board = template.make(for: model.config, store: store) }
                                model.boardSelection = nil
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: template.symbol)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 32, height: 32)
                                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(template.title).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                                        Text(template.summary).font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.09)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var classicName: String {
        if model.config.opensAccountsBoard { return "the AI accounts board" }
        switch model.config.processPanelKind {
        case .memory: return "the Memory panel"
        case .cpu: return "the CPU panel"
        case .power: return "Battery & Power"
        case nil: break
        }
        if model.config.opensFanBoard { return "Fan controls" }
        switch model.config.connectivityBoard {
        case .wifi: return "the Wi-Fi board"
        case .bluetooth: return "the Bluetooth board"
        case nil: return "its readings with graphs"
        }
    }

    private var editing: BoardEditing {
        let model = model
        return BoardEditing(
            selection: model.boardSelection,
            select: { id in model.boardSelection = id },
            move: { id, edge, target in
                let targets = model.design.ruleTargets
                model.editBoard { $0.move(id, to: edge, of: target, keeping: targets) }; model.boardSelection = id
            },
            insert: { kind, edge, target in model.addBlock(kind, edge: edge, target: target) })
    }
}

/// Compact searchable `+ Add Block` popover replacing the cramped always-open 20-button wall.
private struct AddBlockPopover: View {
    @ObservedObject var model: StudioModel
    @Binding var isPresented: Bool
    @State private var search = ""

    private let groups: [(String, [BoardBlockKind])] = [
        ("Content", [.text, .value, .chart, .gauge, .stats, .button, .toggle, .image]),
        ("Layout", [.card, .row, .stack, .divider, .spacer]),
        ("From a Command", [.script, .blocks, .output]),
        ("MenuSprite Panels", [.processes, .energy, .accounts, .readings])
    ]

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Add Block").font(.headline)
                Spacer()
                Button { isPresented = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.caption)
                TextField("Search blocks…", text: $search)
                    .textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.12)))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(groups, id: \.0) { title, kinds in
                        let filtered = kinds.filter { kind in
                            query.isEmpty
                                || kind.title.localizedCaseInsensitiveContains(query)
                                || kind.rawValue.localizedCaseInsensitiveContains(query)
                                || subtitle(for: kind).localizedCaseInsensitiveContains(query)
                        }
                        if !filtered.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .textCase(.uppercase)
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 4)
                                ForEach(filtered, id: \.self) { kind in
                                    Button {
                                        model.addBlock(kind.rawValue)
                                        isPresented = false
                                    } label: {
                                        HStack(spacing: 9) {
                                            Image(systemName: kind.symbol)
                                                .font(.system(size: 12))
                                                .foregroundStyle(Color.accentColor)
                                                .frame(width: 22, height: 22)
                                                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(kind.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
                                                Text(subtitle(for: kind)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer()
                                            Image(systemName: "plus.circle").font(.caption).foregroundStyle(.tertiary)
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 5)
                                        .contentShape(RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)
                                    .onDrag { NSItemProvider(object: kind.rawValue as NSString) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 310, height: 420)
    }

    private func subtitle(for kind: BoardBlockKind) -> String {
        switch kind {
        case .stack: "Vertical group of blocks"
        case .row: "Side-by-side group of blocks"
        case .card: "Titled surface container"
        case .divider: "Hairline separator"
        case .spacer: "Flexible vertical space"
        case .text: "Static or {value} template text"
        case .value: "Large hero numeric readout"
        case .chart: "Live sparkline history graph"
        case .gauge: "Horizontal progress meter"
        case .stats: "Compact table of sprite values"
        case .button: "Run command, open URL/app, or copy"
        case .toggle: "On/off switch backed by commands"
        case .image: "Local file or HTTPS image"
        case .output: "Full raw output of a command"
        case .script: "SwiftBar-style interactive rows"
        case .blocks: "Dynamic JSON blocks from a script"
        case .processes: "Live CPU, RAM, or Power app list"
        case .energy: "Embedded Battery & Power dashboard"
        case .accounts: "Embedded AI Accounts board"
        case .readings: "All readings with mini graphs"
        }
    }
}

private struct BoardOutline: View {
    @ObservedObject var model: StudioModel
    @Binding var addingBlock: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Blocks").font(.system(size: 11, weight: .semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                Spacer()
                Button { addingBlock = true } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).help("Add a block")
                    .accessibilityLabel("Add block")
                if let block = model.selectedBlock, block.id != model.board?.root.id {
                    Button { delete(block.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Delete the selected block (⌘⌫)")
                        .keyboardShortcut(.delete, modifiers: .command)
                        .accessibilityLabel("Delete selected block")
                }
            }.padding(.horizontal, 12).padding(.vertical, 7)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if let root = model.board?.root { rows(root, depth: 0) }
                }.padding(.horizontal, 6).padding(.bottom, 6)
            }
        }
    }
    private func delete(_ id: String) {
        let targets = model.design.ruleTargets
        model.editBoard { $0.delete(id, keeping: targets) }
        if model.boardSelection == id { model.boardSelection = nil }
    }
    private func rows(_ block: BoardBlock, depth: Int) -> AnyView {
        let isRoot = block.id == model.board?.root.id
        let placement = model.board?.root.parent(of: block.id)
        let canMoveUp = (placement?.1 ?? 0) > 0
        let canMoveDown = placement.map { $0.1 < $0.0.children.count - 1 } ?? false
        return AnyView(VStack(alignment: .leading, spacing: 1) {
            let selected = model.boardSelection == block.id
            Button { model.boardSelection = block.id } label: {
                HStack(spacing: 6) {
                    Image(systemName: block.kind.symbol).font(.system(size: 11)).frame(width: 14).foregroundStyle(.secondary)
                    Text(isRoot ? "Board" : model.design.title(of: block)).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 0)
                    if block.style.hidden { Image(systemName: "eye.slash").font(.system(size: 10)).foregroundStyle(.tertiary) }
                }
                .padding(.leading, CGFloat(depth) * 12 + 6).padding(.vertical, 3).padding(.trailing, 6)
                .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if !isRoot {
                    Button("Move up") { model.editBoard { $0.shift(block.id, by: -1) } }.disabled(!canMoveUp)
                    Button("Move down") { model.editBoard { $0.shift(block.id, by: 1) } }.disabled(!canMoveDown)
                    Button("Duplicate") { var copy: String?; model.editBoard { copy = $0.duplicate(block.id) }; model.boardSelection = copy }
                    Divider()
                    Button("Delete", role: .destructive) { delete(block.id) }
                }
            }
            ForEach(block.children) { child in rows(child, depth: depth + 1) }
        })
    }
}

/// Settings for the selected block.
private struct BoardInspector: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore

    var body: some View {
        if let block = model.selectedBlock {
            let id = block.id
            let isRoot = id == model.board?.root.id
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    TextField("Name", text: model.block(id, \.name, fallback: "", coalesce: true))
                        .textFieldStyle(.plain).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if !isRoot {
                        let placement = model.board?.root.parent(of: id)
                        let canMoveUp = (placement?.1 ?? 0) > 0
                        let canMoveDown = placement.map { $0.1 < $0.0.children.count - 1 } ?? false
                        Menu {
                            Button("Move up") { model.editBoard { $0.shift(id, by: -1) } }.disabled(!canMoveUp)
                            Button("Move down") { model.editBoard { $0.shift(id, by: 1) } }.disabled(!canMoveDown)
                            Button("Duplicate") { var copy: String?; model.editBoard { copy = $0.duplicate(id) }; model.boardSelection = copy }
                            Divider()
                            Button("Delete", role: .destructive) {
                                let targets = model.design.ruleTargets
                                model.editBoard { $0.delete(id, keeping: targets) }; model.boardSelection = nil
                            }
                        } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                }
                content(block)
                if block.kind.takesClickAction { clickAction(block) }
                StudioSection(title: "Look") {
                    VStack(alignment: .leading, spacing: 8) {
                        InspectorField("Colour") { ColorChoice(value: model.block(id, \.style.color, fallback: "inherit"), allowInherit: !isRoot) }
                        if [.text, .stack, .card, .value].contains(block.kind) {
                            InspectorField("Align") {
                                Picker("Align", selection: model.block(id, \.style.align, fallback: .leading)) {
                                    Image(systemName: "text.alignleft").tag(DesignAlign.leading)
                                    Image(systemName: "text.aligncenter").tag(DesignAlign.center)
                                    Image(systemName: "text.alignright").tag(DesignAlign.trailing)
                                }.pickerStyle(.segmented).labelsHidden().frame(width: 120)
                            }
                        }
                        if block.kind.isContainer || block.kind == .spacer || block.kind == .blocks {
                            InspectorField(block.kind == .spacer ? "Height" : "Spacing") {
                                HStack {
                                    Slider(value: model.block(id, \.style.spacing, fallback: 8, coalesce: true), in: 0...32, step: 1).frame(width: 145)
                                    Text("\(Int(block.style.spacing)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                                }
                            }
                        }
                        InspectorField("Padding") {
                            HStack {
                                Slider(value: model.block(id, \.style.padding, fallback: 0, coalesce: true), in: 0...20, step: 1).frame(width: 145)
                                Text("\(Int(block.style.padding)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                            }
                        }
                        InspectorField("Opacity") {
                            HStack {
                                Slider(value: model.block(id, \.style.opacity, fallback: 1, coalesce: true), in: 0.1...1).frame(width: 145)
                                Text("\(Int(round(block.style.opacity * 100)))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                            }
                        }
                        InspectorField("Background") { BackgroundChoice(value: model.block(id, \.style.background, fallback: "none")) }
                        if model.board?.root.parent(of: id)?.0.kind == .row {
                            Toggle("Fit its content (its natural width; the others share the rest)", isOn: model.block(id, \.style.fit, fallback: false))
                        }
                        if !isRoot { Toggle("Hidden (rules can show it)", isOn: model.block(id, \.style.hidden, fallback: false)) }
                    }
                }
            }
            .controlSize(.small)
        } else {
            Text("Click a block on the board to change it, or add one above.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func variablePicker(_ id: String, filter: @escaping (SpriteVariable) -> Bool = { _ in true }) -> some View {
        Picker("Value", selection: model.block(id, \.variable, fallback: nil)) {
            Text("Nothing").tag(String?.none)
            ForEach(model.design.variables.filter(filter)) { Text($0.name).tag(String?.some($0.id)) }
        }.labelsHidden().frame(maxWidth: 220)
    }
    /// A gauge's or big value's secondary text, values as {key}.
    private func detail(_ id: String) -> some View {
        InspectorField("Detail") {
            VStack(alignment: .leading, spacing: 4) {
                TextField("e.g. {used} of {limit}", text: Binding(get: { TextTemplate.string(model.design.board?.root.find(id)?.detail ?? []) },
                                                                   set: { value in model.editBoard(coalesce: true) { $0.root.update(id) { $0.detail = TextTemplate.parse(value) } } }))
                    .textFieldStyle(.roundedBorder)
                if !model.design.variables.isEmpty {
                    Menu("Insert a value") {
                        ForEach(model.design.variables) { variable in
                            Button(variable.name) { model.editBoard { $0.root.update(id) { $0.detail.append(.value(variable.id)) } } }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().font(.caption)
                }
            }
        }
    }
    private func template(_ id: String, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(placeholder, text: Binding(get: { TextTemplate.string(model.design.board?.root.find(id)?.segments ?? []) },
                                                 set: { value in model.editBoard(coalesce: true) { $0.root.update(id) { $0.segments = TextTemplate.parse(value) } } }))
                .textFieldStyle(.roundedBorder)
            if !model.design.variables.isEmpty {
                Menu("Insert a value") {
                    ForEach(model.design.variables) { variable in
                        Button(variable.name) { model.editBoard { $0.root.update(id) { $0.segments.append(.value(variable.id)) } } }
                    }
                }.menuStyle(.borderlessButton).fixedSize().font(.caption)
            }
        }
    }

    @ViewBuilder private func content(_ block: BoardBlock) -> some View {
        let id = block.id
        switch block.kind {
        case .text:
            StudioSection(title: "Text") {
                template(id, placeholder: "Text, values as {key}")
                Picker("Style", selection: model.block(id, \.style.textStyle, fallback: .body)) {
                    ForEach(BoardTextStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }.frame(maxWidth: 220)
                SymbolField(placeholder: "SF Symbol before the text (optional)", symbol: model.block(id, \.symbol, fallback: "", coalesce: true))
                lines(block)
            }
        case .card:
            StudioSection(title: "Card title") { template(id, placeholder: "Title") }
        case .value:
            StudioSection(title: "Big value") {
                variablePicker(id)
                template(id, placeholder: "Caption (defaults to the value's name)")
                Toggle("Huge", isOn: Binding(get: { block.style.textStyle == .huge },
                                              set: { value in model.editBoard { $0.root.update(id) { $0.style.textStyle = value ? .huge : .body } } }))
                detail(id)
                Text("A second line under the number, e.g. {used} of {limit}.").font(.caption2).foregroundStyle(.tertiary)
                lines(block)
            }
        case .chart:
            StudioSection(title: "Chart") {
                variablePicker(id)
                Text("Readings chart their history; a command value charts the numbers it printed while the board was open (or always, when it runs in the background); fixed text charts a list like 3, 5, 2.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                template(id, placeholder: "Caption")
                InspectorField("Height") {
                    HStack {
                        Slider(value: model.block(id, \.style.height, fallback: 44, coalesce: true), in: 20...160).frame(width: 145)
                        Text("\(Int(block.style.height)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                    }
                }
            }
        case .gauge:
            StudioSection(title: "Gauge") {
                variablePicker(id)
                template(id, placeholder: "Caption")
                InspectorField("Full at") {
                    TextField("100", value: Binding(
                        get: { model.design.board?.root.find(id)?.style.maximum ?? 100 },
                        set: { value in model.editBoard(coalesce: true) { $0.root.update(id) { $0.style.maximum = max(0.01, value.isFinite ? value : 100) } } }
                    ), format: .number).textFieldStyle(.roundedBorder).frame(width: 80)
                }
                detail(id)
                Text("Shown on the right in place of the value, e.g. {used} of {limit}.").font(.caption2).foregroundStyle(.tertiary)
            }
        case .stats:
            StudioSection(title: "Values listed") {
                if model.design.variables.isEmpty {
                    Text("Add values on the right to list them here.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.design.variables) { variable in
                    Toggle(variable.name, isOn: Binding(get: { block.variables.contains(variable.id) }, set: { on in
                        model.editBoard { $0.root.update(id) { b in
                            if on { if !b.variables.contains(variable.id) { b.variables.append(variable.id) } }
                            else { b.variables.removeAll { $0 == variable.id } }
                        } }
                    }))
                }
            }
        case .button:
            StudioSection(title: "Button") {
                template(id, placeholder: "Title")
                SymbolField(placeholder: "SF Symbol (optional)", symbol: model.block(id, \.symbol, fallback: "", coalesce: true))
                Picker("Does", selection: Binding(get: { block.action?.kind ?? .runCommand }, set: { kind in
                    model.editBoard { $0.root.update(id) { $0.action = BoardAction(kind: kind, value: $0.action?.value ?? "", timeout: $0.action?.timeout) } }
                })) { ForEach(BoardActionKind.allCases, id: \.self) { Text($0.title).tag($0) } }.frame(maxWidth: 240)
                actionFields(block, \.action, defaultKind: .runCommand)
                if (block.action?.kind ?? .runCommand) == .runCommand {
                    Text("Runs with /bin/zsh in the sprite's folder when pressed; its output shows under the button, then the sprite's commands run again so the board shows what changed.")
                        .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
                lines(block)
            }
        case .output:
            StudioSection(title: "Command output") {
                variablePicker(id) { $0.command != nil }
                Text("Shows everything a command value printed. Add one under Values → The output of a command.").font(.caption2).foregroundStyle(.tertiary)
                InspectorField("Height") {
                    HStack {
                        Slider(value: model.block(id, \.style.height, fallback: 90, coalesce: true), in: 30...300).frame(width: 145)
                        Text("\(Int(block.style.height)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                    }
                }
            }
        case .script, .blocks:
            ScriptInspector(model: model, store: store, block: block)
        case .image:
            ImageInspector(model: model, block: block)
        case .toggle:
            StudioSection(title: "Switch") {
                template(id, placeholder: "Title (defaults to the value's name)")
                SymbolField(placeholder: "SF Symbol (optional)", symbol: model.block(id, \.symbol, fallback: "", coalesce: true))
                variablePicker(id)
                Text("On while the value is a non-zero number or reads true, on, yes, enabled, active, up, connected or running.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                InspectorField("Turning it on runs") { actionEditor(id, \.action) }
                InspectorField("Turning it off runs") { actionEditor(id, \.offAction) }
                if block.action != nil || block.offAction != nil {
                    timeout(Binding(get: { block.action?.timeout ?? block.offAction?.timeout ?? BoardAction.defaultTimeout }, set: { seconds in
                        model.editBoard(coalesce: true) { $0.root.update(id) { b in let stored = BoardAction.stored(timeout: seconds); b.action?.timeout = stored; b.offAction?.timeout = stored } }
                    }))
                }
                Text("Both run with /bin/zsh in the sprite's folder; the sprite's commands run again afterwards so the switch shows what happened. Its colour fills the switch when it is on.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                lines(block)
            }
        case .processes:
            StudioSection(title: "Process list") {
                Picker("Ranks by", selection: model.block(id, \.style.processKind, fallback: .memory)) {
                    ForEach(ProcessListKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).frame(width: 220)
                Stepper("Rows: \(block.style.limit)", value: model.block(id, \.style.limit, fallback: 10), in: 1...40)
                Text("Each row quits its app on one click and force quits on a second, as in the panels.").font(.caption2).foregroundStyle(.tertiary)
            }
        case .energy, .accounts:
            StudioSection(title: block.kind.title) {
                InspectorField("Height") {
                    HStack {
                        Slider(value: model.block(id, \.style.height, fallback: 500, coalesce: true), in: 200...900).frame(width: 145)
                        Text("\(Int(block.style.height)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                    }
                }
                Text("The same live panel MenuSprite shows elsewhere; it runs only while the board is open.").font(.caption2).foregroundStyle(.tertiary)
            }
        case .readings:
            StudioSection(title: "Readings") {
                Text("Every reading value with its figure and a graph.").font(.caption).foregroundStyle(.secondary)
            }
        case .stack, .row, .divider, .spacer:
            EmptyView()
        }
    }
    /// A switch's command for one direction.
    private func actionEditor(_ id: String, _ path: WritableKeyPath<BoardBlock, BoardAction?>) -> some View {
        TextEditor(text: Binding(get: { model.design.board?.root.find(id)?[keyPath: path]?.value ?? "" }, set: { text in
            model.editBoard(coalesce: true) { $0.root.update(id) { b in
                let savedTimeout = b[keyPath: path]?.timeout ?? b.action?.timeout ?? b.offAction?.timeout
                b[keyPath: path] = text.isEmpty ? nil : BoardAction(kind: .runCommand, value: text, timeout: savedTimeout)
            } }
        }))
        .font(.system(size: 12, design: .monospaced)).frame(height: 44)
        .scrollContentBackground(.hidden).padding(4)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }
    /// What an action works on (a command, link, app or text to copy) and, for a command, how long it may run.
    @ViewBuilder private func actionFields(_ block: BoardBlock, _ path: WritableKeyPath<BoardBlock, BoardAction?>,
                                           defaultKind: BoardActionKind? = nil) -> some View {
        let id = block.id
        let action = block[keyPath: path] ?? defaultKind.map { BoardAction(kind: $0) }
        if let action, action.kind != .refresh {
            let kind = action.kind
            let value = Binding(get: { model.design.board?.root.find(id)?[keyPath: path]?.value ?? "" }, set: { text in
                model.editBoard(coalesce: true) { $0.root.update(id) { b in
                    if b[keyPath: path] == nil { b[keyPath: path] = BoardAction(kind: kind, value: text) }
                    else { b[keyPath: path]?.value = text }
                } }
            })
            if kind == .runCommand {
                TextEditor(text: value).font(.system(size: 12, design: .monospaced)).frame(height: 54)
                    .scrollContentBackground(.hidden).padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                timeout(Binding(get: { action.timeout ?? BoardAction.defaultTimeout }, set: { seconds in
                    model.editBoard(coalesce: true) { $0.root.update(id) { b in
                        if b[keyPath: path] == nil { b[keyPath: path] = BoardAction(kind: kind) }
                        b[keyPath: path]?.timeout = BoardAction.stored(timeout: seconds)
                    } }
                }))
            } else {
                TextField(placeholder(kind), text: value).textFieldStyle(.roundedBorder)
                if kind == .copyText && !model.design.variables.isEmpty {
                    Menu("Insert a value") {
                        ForEach(model.design.variables) { variable in
                            Button(variable.name) {
                                model.editBoard { $0.root.update(id) { b in
                                    if b[keyPath: path] == nil { b[keyPath: path] = BoardAction(kind: .copyText) }
                                    b[keyPath: path]?.value += "{\(variable.id)}"
                                } }
                            }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().font(.caption)
                }
            }
        }
    }
    /// How long a command action may run, 1 s to ten minutes.
    private func timeout(_ seconds: Binding<Double>) -> some View {
        InspectorField("Stop after") {
            HStack(spacing: 4) {
                TextField("30", value: Binding(get: { seconds.wrappedValue }, set: { value in
                    let clamped = min(BoardAction.longestTimeout, max(1, value))
                    seconds.wrappedValue = clamped
                }), format: .number).frame(width: 56)
                Text("s (up to 600)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    /// Text that may be cut to a number of lines, and where.
    private func lines(_ block: BoardBlock) -> some View {
        let id = block.id
        return HStack {
            Stepper(block.style.lines == 0 ? "Lines: all" : "Lines: at most \(block.style.lines)",
                    value: model.block(id, \.style.lines, fallback: 0), in: 0...20)
            if block.style.lines > 0 {
                Picker("Cut at", selection: model.block(id, \.style.truncate, fallback: .tail)) {
                    Text("End").tag(BoardTruncation.tail); Text("Middle").tag(BoardTruncation.middle); Text("Start").tag(BoardTruncation.head)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 150).help("Where text that does not fit is cut; the whole text shows on hover")
            }
        }
    }
    /// Any block but a button or switch can run an action when clicked anywhere on it.
    private func clickAction(_ block: BoardBlock) -> some View {
        let id = block.id
        return StudioSection(title: "When clicked") {
            Picker("Does", selection: Binding<BoardActionKind?>(get: { block.action?.kind }, set: { kind in
                model.editBoard { $0.root.update(id) { b in
                    b.action = kind.map { BoardAction(kind: $0, value: b.action?.value ?? "", timeout: b.action?.timeout) }
                } }
            })) {
                Text("Nothing").tag(BoardActionKind?.none)
                ForEach(BoardActionKind.allCases, id: \.self) { Text($0.title).tag(BoardActionKind?.some($0)) }
            }.frame(maxWidth: 240)
            actionFields(block, \.action)
            if block.action != nil {
                Text("The whole block is clickable on the board: it lights up under the pointer, a link shows a small arrow, and a command shows a spinner, then its outcome, then runs the sprite's commands again.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func placeholder(_ kind: BoardActionKind?) -> String {
        switch kind {
        case .openURL: "https://…"
        case .openApp: "App name, bundle ID or path"
        case .copyText: "Text to copy, values as {key}"
        default: ""
        }
    }
}

/// A script-rows or script-blocks block: its command, how often it runs, and what its output must look like.
private struct ScriptInspector: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let block: BoardBlock
    @State private var cache = ScriptBlocksCache()

    private func update(coalesce: Bool = false, _ body: @escaping (inout CommandSource) -> Void) {
        model.editBoard(coalesce: coalesce) { $0.root.update(block.id) { b in var source = b.command ?? CommandSource(); body(&source); b.command = source } }
    }
    private var printsBlocks: Bool { block.kind == .blocks }
    var body: some View {
        let command = block.command ?? CommandSource()
        let result = store.commands.result(for: command)
        let running = store.commands.running.contains(command.normalized)
        StudioSection(title: printsBlocks ? "Script blocks" : "Script rows") {
            TextEditor(text: Binding(get: { command.command }, set: { value in update(coalesce: true) { $0.command = value } }))
                .font(.system(size: 11, design: .monospaced)).frame(height: printsBlocks ? 150 : 110)
                .scrollContentBackground(.hidden).padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            Text(printsBlocks
                 ? "Print a JSON list of blocks, or {\"blocks\": [...]}, in the board's own vocabulary: text, value, gauge, chart, stats, button, toggle, image, card, row… Literal data works ({\"gauge\": 45}, {\"chart\": [3, 5, 2]}) and so do this sprite's {values}. Runs in the sprite's folder while the board is open; `menusprite guide` has the full list."
                 : "Each printed line is a row. After a `|`: color=red sfimage=bolt href=https://… bash='command' size=13 font=Menlo weight=bold length=40 tooltip='…'. A line of --- is a divider; a leading -- indents. Same format as SwiftBar.")
                .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("Every", selection: Binding(get: { command.interval }, set: { value in update { $0.interval = value } })) {
                    ForEach(CommandIntervalFormat.choices(including: command.interval), id: \.self) { seconds in
                        Text(CommandIntervalFormat.label(seconds)).tag(seconds)
                    }
                }.frame(width: 120)
                Button { Task { await store.commands.run(command) } } label: { Label(running ? "Running…" : "Run now", systemImage: "play.fill") }
                    .disabled(running || command.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Stepper("Stop after \(Int(command.timeout)) s", value: Binding(get: { command.timeout }, set: { value in update { $0.timeout = value } }), in: 1...60)
            if let result { summary(result) }
        }
    }

    @ViewBuilder private func summary(_ result: CommandResult) -> some View {
        let elapsed = "\(String(format: "%.2f", result.elapsed)) s"
        if printsBlocks, !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = cache.parse(result.output, design: model.design, directory: BoardScriptBlocks.directory(of: block.command ?? CommandSource()))
            let problems = parsed.diagnostics.filter { $0.severity == .error }
            Text(problems.isEmpty ? "\(parsed.blocks.count) blocks · \(elapsed)" + (parsed.diagnostics.isEmpty ? "" : " · \(parsed.diagnostics.count) warnings")
                 : "\(problems.count) problems · \(elapsed)")
                .font(.caption).foregroundStyle(problems.isEmpty && result.problem == nil ? Color.green : Color.orange)
            ForEach(Array(parsed.diagnostics.prefix(4).enumerated()), id: \.offset) { _, diagnostic in
                Text(diagnostic.description).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(3).textSelection(.enabled)
            }
        } else if printsBlocks {
            Text(BoardActions.failure(result.problem ?? "Printed nothing", errorOutput: result.errorOutput))
                .font(.caption).foregroundStyle(.orange).lineLimit(8).textSelection(.enabled)
        } else if let problem = result.problem {
            Text(BoardActions.failure(problem, errorOutput: result.errorOutput))
                .font(.caption).foregroundStyle(.orange).lineLimit(8).textSelection(.enabled)
        } else {
            Text("\(ScriptLine.parse(result.output).count) rows · \(elapsed)").font(.caption).foregroundStyle(.green)
        }
    }
}

/// An image block: where the picture comes from and how tall it may be.
private struct ImageInspector: View {
    @ObservedObject var model: StudioModel
    let block: BoardBlock

    var body: some View {
        StudioSection(title: "Image") {
            HStack {
                TextField("File, ~/path, name in the sprite's folder, or https://…", text: model.block(block.id, \.source, fallback: "", coalesce: true))
                    .textFieldStyle(.roundedBorder)
                Button("Choose…", action: choose)
            }
            Text("A file is read again whenever it changes, so a script can redraw it. Links must be https.")
                .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            InspectorField("Height") {
                HStack {
                    Slider(value: model.block(block.id, \.style.height, fallback: 120, coalesce: true), in: 20...400, step: 1).frame(width: 145)
                    Text("\(Int(block.style.height)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let id = block.id
        model.editBoard { $0.root.update(id) { $0.source = url.path } }
    }
}

/// Swatches for a block's fill: none, a few that read well behind text, or any colour.
private struct BackgroundChoice: View {
    @Binding var value: String
    static let presets = ["1C1C1E", "2C2C2E", "3A3A3C", "E5E5EA", "0A84FF", "30D158", "FF9F0A", "FF453A", "BF5AF2", "1E3A5F", "3B2A14", "143A2B"]

    var body: some View {
        FlowLayout(spacing: 5) {
            swatch("none", help: "No fill") {
                Image(systemName: "circle.slash").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            ForEach(Self.presets, id: \.self) { hex in
                swatch(hex, help: "#\(hex)") { Circle().fill(spriteColor(hex)).frame(width: 14, height: 14) }
            }
            if SpriteColors.system(value) != nil {
                swatch(value, help: "\(value) (Apple's system colour, adapts to light and dark)") {
                    Circle().fill(spriteColor(value)).frame(width: 14, height: 14)
                }
            }
            ColorPicker("", selection: Binding(
                get: { SpriteColors.color(value).map { Color(nsColor: $0) } ?? .gray },
                set: { value = ColorChoice.hex($0) ?? value }), supportsOpacity: false)
                .labelsHidden().frame(width: 26).help("Any colour")
        }
    }
    private func swatch<Content: View>(_ hex: String, help: String, @ViewBuilder content: () -> Content) -> some View {
        let active = ColorChoice.matches(value, hex)
        return Button { value = hex } label: {
            content().frame(width: 20, height: 20)
                .overlay(Circle().stroke(active ? Color.accentColor : Color.secondary.opacity(0.3),
                                         lineWidth: active ? 2 : 1))
        }.buttonStyle(.plain).help(help)
    }
}
