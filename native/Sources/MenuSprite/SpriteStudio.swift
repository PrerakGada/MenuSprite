import SwiftUI
import SystemMonitoring

/// Top-level studio mode: zero-jargon visual Design by default, progressive disclosure into
/// Pro / Tree (Flexbox AST, commands, multi-branch rules), and Click Board.
enum StudioTab: String, CaseIterable, Identifiable {
    case design, tree, board

    var id: String { rawValue }

    var title: String {
        switch self {
        case .design: "Design"
        case .tree: "Pro / Tree"
        case .board: "Click Board"
        }
    }

    var symbol: String {
        switch self {
        case .design: "paintbrush"
        case .tree: "square.stack.3d.up"
        case .board: "rectangle.portrait.on.rectangle.portrait"
        }
    }
}

/// Preview bar backdrop so users can verify legibility across Dark, Light, and Wallpaper menu bars.
enum StudioBackdrop: String, CaseIterable, Identifiable {
    case dark, light, wallpaper

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .wallpaper: "Wallpaper"
        }
    }

    var isDarkAppearance: Bool { self != .light }
}

/// Live value simulator for previewing threshold, pressure, pace, and missing-value rules without waiting.
enum ValueSimulation: String, CaseIterable, Identifiable {
    case live, low, medium, high, missing

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .live: "Live"
        case .low: "20%"
        case .medium: "75%"
        case .high: "95%"
        case .missing: "Missing"
        }
    }

    @MainActor
    func overrides(for design: SpriteDesign, store: MonitoringStore) -> [String: ValueOverride] {
        guard self != .live else { return [:] }
        var map: [String: ValueOverride] = [:]
        for variable in design.variables {
            if self == .missing {
                map[variable.id] = ValueOverride(missing: true)
                continue
            }
            if let readingID = variable.readingID {
                let metric = store.metric(readingID)
                if readingID == "memory.pressure" {
                    let level = self == .low ? "Normal" : (self == .medium ? "Warning" : "Critical")
                    map[variable.id] = ValueOverride(text: level)
                } else if metric.group == .ai && metric.unit == .percent {
                    let num: Double = self == .low ? 20 : (self == .medium ? 75 : 95)
                    let pace = self == .low ? "on track" : (self == .medium ? "ahead" : "over")
                    map[variable.id] = ValueOverride(number: num, pace: pace)
                } else if metric.unit == .watts {
                    map[variable.id] = ValueOverride(number: self == .low ? 12 : (self == .medium ? 38 : 62))
                } else if metric.unit == .celsius {
                    map[variable.id] = ValueOverride(number: self == .low ? 42 : (self == .medium ? 72 : 94))
                } else if metric.unit == .text {
                    let text = self == .low ? "Normal" : (self == .medium ? "Active" : "Alert")
                    map[variable.id] = ValueOverride(text: text)
                } else {
                    let num: Double = self == .low ? 20 : (self == .medium ? 75 : 95)
                    map[variable.id] = ValueOverride(number: num)
                }
            } else if variable.command != nil {
                let num: Double = self == .low ? 20 : (self == .medium ? 75 : 95)
                map[variable.id] = ValueOverride(number: num)
            }
        }
        return map
    }
}

/// Crisp menu-bar preview surface matching Dark, Light, or macOS Wallpaper translucent menu bars.
struct StudioBackdropFill: View {
    let backdrop: StudioBackdrop
    var cornerRadius: CGFloat = 10

    var body: some View {
        Group {
            switch backdrop {
            case .dark:
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color(white: 0.11))
            case .light:
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color(white: 0.92))
            case .wallpaper:
                ZStack {
                    LinearGradient(
                        colors: [
                            Color(red: 0.14, green: 0.18, blue: 0.34),
                            Color(red: 0.28, green: 0.17, blue: 0.42),
                            Color(red: 0.11, green: 0.33, blue: 0.42)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Rectangle().fill(Color.black.opacity(0.28))
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(backdrop == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.10), lineWidth: 1)
        )
    }
}

/// The sprite being edited in the studio. Changes apply to the menu bar as they are made (saved a
/// moment after the last one), with undo, redo and a revert to how the sprite was when opened.
@MainActor
final class StudioModel: ObservableObject {
    @Published private(set) var config: SpriteConfiguration
    @Published var selection: String?
    /// The block selected on the board.
    @Published var boardSelection: String?
    /// Active top-level studio tab (`Design` by default; `Pro / Tree` and `Click Board` via progressive disclosure).
    @Published var activeTab: StudioTab = .design {
        didSet {
            let isBoard = activeTab == .board
            if showingBoard != isBoard { showingBoard = isBoard }
        }
    }
    /// Which surface the design pane shows: the menu-bar face or the board a click opens.
    /// Kept synchronized with `activeTab` for render harnesses and existing call sites.
    @Published var showingBoard = false {
        didSet {
            if showingBoard && activeTab != .board { activeTab = .board }
            else if !showingBoard && activeTab == .board { activeTab = .design }
        }
    }
    @Published var backdrop: StudioBackdrop = .dark {
        didSet {
            let dark = backdrop.isDarkAppearance
            if darkBar != dark { darkBar = dark }
        }
    }
    @Published var darkBar = true {
        didSet {
            if darkBar && backdrop == .light { backdrop = .dark }
            else if !darkBar && backdrop != .light { backdrop = .light }
        }
    }
    @Published var zoom: CGFloat = 4
    @Published var simulation: ValueSimulation = .live
    /// The node a rule target picker is pointing at, outlined on the canvas.
    @Published var highlighted: String?
    let original: SpriteConfiguration
    unowned let store: MonitoringStore
    private var undoStack: [SpriteConfiguration] = []
    private var redoStack: [SpriteConfiguration] = []
    private var lastCoalesced = Date.distantPast
    private var saveTask: Task<Void, Never>?
    /// True once this sprite has existed in `store.sprites`, so external deletion closes the studio
    /// instead of leaving it open as a ghost unsaved copy.
    private(set) var wasSaved: Bool

    init(config: SpriteConfiguration, store: MonitoringStore) {
        var value = config
        if value.design == nil { value.design = SpriteDesign.migrated(from: config, metric: store.knownMetric) }
        Self.placeCommands(&value)
        self.config = value
        self.original = value
        self.store = store
        self.wasSaved = store.sprites.contains { $0.id == value.id }
        store.preview(design: value.design)
    }

    var id: UUID { config.id }
    var isSaved: Bool { store.sprites.contains { $0.id == config.id } }
    var design: SpriteDesign { config.design ?? SpriteDesign() }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasChanges: Bool { config != original }
    var selectedNode: DesignNode? { selection.flatMap(design.node) }
    var simulationOverrides: [String: ValueOverride] { simulation.overrides(for: design, store: store) }

    /// Renders the current design using either live values or the active Value Simulator overrides.
    func renderPreview(height: CGFloat = NSStatusBar.system.thickness) -> DesignRenderer.Output {
        let currentDesign = design
        var glyph: BatteryGlyph?
        if currentDesign.root.flattened.contains(where: { $0.kind == .battery }) {
            glyph = store.batteryGlyph(ceiling: nil)
            glyph?.percentInside = config.enabled
            if simulation != .live {
                switch simulation {
                case .low: glyph?.percent = 20
                case .medium: glyph?.percent = 75
                case .high: glyph?.percent = 95
                case .missing: glyph?.percent = nil
                case .live: break
                }
            }
        }
        let values = store.designValues(currentDesign, overrides: simulationOverrides)
        return DesignRenderer.render(currentDesign, values: values, height: height, battery: glyph)
    }

    /// Applies a change. `coalesce` folds a burst of changes (typing, dragging a slider) into one undo step.
    func change(coalesce: Bool = false, _ body: (inout SpriteConfiguration) -> Void) {
        var next = config
        body(&next)
        Self.placeCommands(&next)
        guard next != config else { return }
        let now = Date()
        if !coalesce || now.timeIntervalSince(lastCoalesced) > 0.8 {
            undoStack.append(config)
            if undoStack.count > 200 { undoStack.removeFirst() }
            redoStack = []
        }
        if coalesce { lastCoalesced = now } else { lastCoalesced = .distantPast }
        apply(next)
    }
    func edit(coalesce: Bool = false, _ body: (inout SpriteDesign) -> Void) {
        change(coalesce: coalesce) { config in
            var design = config.design ?? SpriteDesign()
            body(&design)
            config.design = design
        }
    }
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(config); apply(previous)
    }
    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(config); apply(next)
    }
    func revert() { change { $0 = original } }
    /// The gallery template this sprite came from, if it still exists.
    var template: SpriteTemplate? { SpriteTemplates.template(config.templateID) }
    /// Back to the template's design and settings, as one undoable step. Running, menu-bar visibility
    /// and which side of the bar it sits on are the sprite's own and stay.
    func resetToTemplate() {
        guard let template else { return }
        selection = nil; boardSelection = nil
        change { $0 = template.reset($0, metric: store.knownMetric) }
    }

    /// A sprite with a folder of files runs every command there, the ones added here included, as the
    /// compiler arranges for an agent's: otherwise a new script block's `python3 prs.py` would run in the home
    /// folder beside the sprite's own button that finds it. A sprite without a folder is left as it is.
    static func placeCommands(_ config: inout SpriteConfiguration) {
        guard config.design != nil,
              let folder = CommandVariableRunner.existingDirectory(SpriteFolders.directory(for: config.id).path) else { return }
        config.design?.setCommandDirectory(folder)
    }

    private func apply(_ next: SpriteConfiguration) {
        config = next
        if let selection, next.design?.node(selection) == nil { self.selection = nil }
        if let boardSelection, next.design?.board?.root.find(boardSelection) == nil { self.boardSelection = nil }
        store.preview(design: next.design)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled else { return }
            self.saveNow()
        }
    }
    func saveNow() {
        saveTask?.cancel(); saveTask = nil
        wasSaved = true
        store.save(config)
    }
    /// Reflects sidebar/menu-bar switches (running, menu-bar visibility) without overwriting in-progress edits.
    func syncExternalFlags(from saved: SpriteConfiguration) {
        wasSaved = true
        guard saveTask == nil else { return }
        if config.enabled != saved.enabled || config.showInMenuBar != saved.showInMenuBar {
            config.enabled = saved.enabled
            config.showInMenuBar = saved.showInMenuBar
        }
    }
    /// Takes the copy an agent saved through the socket without saving over it. The studio's own copy becomes
    /// an undo step, so an edit made here a moment earlier is not lost either.
    func adopt(_ saved: SpriteConfiguration) {
        saveTask?.cancel(); saveTask = nil
        guard saved != config else { return }
        undoStack.append(config); redoStack = []
        config = saved
        if let selection, saved.design?.node(selection) == nil { self.selection = nil }
        if let boardSelection, saved.design?.board?.root.find(boardSelection) == nil { self.boardSelection = nil }
        store.preview(design: saved.design)
    }
    /// Closes without saving: the sprite was removed elsewhere.
    func discard() {
        saveTask?.cancel(); saveTask = nil
        store.preview(design: nil)
    }
    func close() {
        if saveTask != nil { saveNow() }
        store.preview(design: nil)
    }

    // MARK: Bindings

    func binding<Value>(_ path: WritableKeyPath<SpriteConfiguration, Value>, coalesce: Bool = false) -> Binding<Value> {
        Binding(get: { self.config[keyPath: path] }, set: { value in self.change(coalesce: coalesce) { $0[keyPath: path] = value } })
    }
    func node<Value>(_ id: String, _ path: WritableKeyPath<DesignNode, Value>, fallback: Value, coalesce: Bool = false) -> Binding<Value> {
        Binding(get: { self.design.node(id)?[keyPath: path] ?? fallback },
                set: { value in self.edit(coalesce: coalesce) { $0.root.update(id) { $0[keyPath: path] = value } } })
    }
    func variable<Value>(_ id: String, _ path: WritableKeyPath<SpriteVariable, Value>, fallback: Value, coalesce: Bool = false) -> Binding<Value> {
        Binding(get: { self.design.variable(id)?[keyPath: path] ?? fallback },
                set: { value in
                    self.edit(coalesce: coalesce) { design in
                        if let index = design.variables.firstIndex(where: { $0.id == id }) { design.variables[index][keyPath: path] = value }
                    }
                })
    }
    func rule<Value>(_ id: String, _ path: WritableKeyPath<SpriteRule, Value>, fallback: Value, coalesce: Bool = false) -> Binding<Value> {
        Binding(get: { self.design.rules.first { $0.id == id }?[keyPath: path] ?? fallback },
                set: { value in
                    self.edit(coalesce: coalesce) { design in
                        if let index = design.rules.firstIndex(where: { $0.id == id }) { design.rules[index][keyPath: path] = value }
                    }
                })
    }

    // MARK: Structure actions

    /// Adds `node` beside the selection (or at the end of the sprite) and selects it.
    func add(_ node: DesignNode, edge: DropEdge = .right) {
        let target = selection ?? design.root.id
        edit { design in
            if !design.insert(node, at: edge, of: target) { design.root.children.append(node) }
        }
        selection = node.id
    }
    func addValueText(_ variableID: String) {
        var text = DesignNode.text([.value(variableID)], size: 12, name: "Value")
        text.style.align = .trailing
        add(text)
    }
    /// Adds a value and inserts or binds it in one undoable step. When designing the board, binds the
    /// selected board block if it takes a value and never mutates the menu-bar face behind the user's back.
    @discardableResult
    func addVariable(_ variable: SpriteVariable, insertIntoSelection: Bool = true) -> String {
        var addedID = ""
        var newSelection: String?
        let onBoard = showingBoard
        let faceTarget = selection
        let boardTarget = boardSelection
        edit { design in
            var variable = variable
            variable.id = design.freshVariableID(variable.id)
            addedID = variable.id
            design.variables.append(variable)
            guard insertIntoSelection else { return }
            if onBoard {
                guard let boardTarget, let block = design.board?.root.find(boardTarget) else { return }
                switch block.kind {
                case .value, .chart, .gauge, .toggle:
                    design.board?.root.update(boardTarget) { $0.variable = addedID }
                case .output where variable.command != nil:
                    design.board?.root.update(boardTarget) { $0.variable = addedID }
                case .stats:
                    design.board?.root.update(boardTarget) { if !$0.variables.contains(addedID) { $0.variables.append(addedID) } }
                default: break
                }
                return
            }
            if let faceTarget, let node = design.node(faceTarget), node.kind == .text {
                design.root.update(node.id) { $0.segments.append(.value(addedID)) }
            } else if let faceTarget, let node = design.node(faceTarget), node.kind == .bar || node.kind == .battery {
                design.root.update(node.id) { $0.variable = addedID }
            } else {
                var text = DesignNode.text([.value(addedID)], size: 12, name: "Value")
                text.style.align = .trailing
                let target = faceTarget ?? design.root.id
                if !design.insert(text, at: .right, of: target) { design.root.children.append(text) }
                newSelection = text.id
            }
        }
        if let newSelection { selection = newSelection }
        return addedID
    }
    func addReading(_ metric: Metric, insertIntoSelection: Bool = true) {
        var format = ValueFormat()
        format.decimals = metric.unit == .watts || metric.unit == .celsius ? 1 : 0
        let key = metric.shortName.count > 1 && metric.shortName.allSatisfy(\.isLetter) ? metric.shortName : metric.name
        _ = addVariable(SpriteVariable(id: key, name: metric.name, source: .reading(metric: metric.id), format: format),
                        insertIntoSelection: insertIntoSelection)
    }
    func deleteSelection() {
        guard let selection, selection != design.root.id else { return }
        edit { $0.delete(selection) }
        self.selection = nil
    }
}

/// Progressive-disclosure Sprite Studio: clean header + 3 tabs (`Design`, `Pro / Tree`, `Click Board`),
/// shared Retina Preview Stage with 1×/zoomed views and Live Value Simulator.
struct SpriteStudio: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let close: () -> Void
    var onExport: ((SpriteConfiguration) -> Void)? = nil
    var onBack: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            StudioHeader(model: model, store: store, close: close, onExport: onExport, onBack: onBack)
            Divider()
            switch model.activeTab {
            case .design:
                StudioPreviewStage(model: model, store: store)
                Divider()
                StudioSimpleDesignPane(model: model, store: store)
            case .tree:
                HSplitView {
                    StudioDesignPane(model: model, store: store)
                        .frame(minWidth: 440, idealWidth: 600, maxWidth: .infinity)
                    StudioLogicPane(model: model, store: store)
                        .frame(minWidth: 360, idealWidth: 420, maxWidth: 620)
                }
            case .board:
                StudioBoardPane(model: model, store: store)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityIdentifier("sprite-studio")
    }
}

/// Shared Retina preview stage at the top of the Design tab: zoomed (3×–5×) and actual 1×
/// side-by-side on Dark / Light / Wallpaper, plus the Live Value Simulator to verify rules visually.
struct StudioPreviewStage: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore

    var body: some View {
        let output = model.renderPreview(height: NSStatusBar.system.thickness)
        let dark = model.backdrop.isDarkAppearance
        let zoomedZoom = min(5, max(3, model.zoom))
        let zoomedImage = DesignRenderer.retinaImage(from: output.image, zoom: zoomedZoom, dark: dark)
        let actualImage = DesignRenderer.retinaImage(from: output.image, zoom: 1, dark: dark)

        VStack(spacing: 10) {
            HStack(spacing: 14) {
                // Zoomed Retina preview
                ZStack {
                    StudioBackdropFill(backdrop: model.backdrop, cornerRadius: 12)
                    ScrollView(.horizontal, showsIndicators: false) {
                        Image(nsImage: zoomedImage)
                            .interpolation(.high)
                            .padding(.horizontal, 18)
                            .accessibilityLabel(output.accessibilityText)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: max(84, NSStatusBar.system.thickness * zoomedZoom + 22))

                // Actual 1× menu-bar strip preview
                VStack(spacing: 5) {
                    ZStack {
                        StudioBackdropFill(backdrop: model.backdrop, cornerRadius: 8)
                        HStack(spacing: 8) {
                            Image(nsImage: actualImage)
                                .interpolation(.high)
                            Text("9:41")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(dark ? Color.white.opacity(0.65) : Color.black.opacity(0.65))
                        }
                        .padding(.horizontal, 12)
                    }
                    .frame(minWidth: 130, maxWidth: 220)
                    .frame(height: 36)
                    Text("Actual 1× Menu Bar")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 12) {
                Picker("Backdrop", selection: $model.backdrop) {
                    ForEach(StudioBackdrop.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
                .help("Preview on a Dark, Light, or Wallpaper menu bar")

                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(value: $model.zoom, in: 3...5, step: 0.5)
                        .frame(width: 72)
                    Text("\(String(format: "%.1g", model.zoom))×")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 26, alignment: .leading)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Text("Simulate:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Value simulation", selection: $model.simulation) {
                        ForEach(ValueSimulation.allCases) { Text($0.shortTitle).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 280)
                    .help("Test threshold, pace, pressure, and missing-value rules without waiting")
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.55))
    }
}

private struct StudioHeader: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let close: () -> Void
    var onExport: ((SpriteConfiguration) -> Void)? = nil
    var onBack: (() -> Void)? = nil
    @State private var choosingSymbol = false
    @ObservedObject private var placement = SpritePlacement.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let onBack {
                    Button {
                        onBack()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                            Text("Menu Bar").font(.callout.weight(.medium))
                        }
                    }
                    .buttonStyle(.borderless)
                    .help("Return to Menu Bar Composer")

                    Text("/")
                        .foregroundStyle(.tertiary)
                }

                Button { choosingSymbol = true } label: {
                    SymbolImage(name: model.config.symbol).font(.system(size: 16)).frame(width: 32, height: 32)
                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain).help("The sprite's identity icon: shown in lists and when it is paused")
                .accessibilityLabel("Choose sprite icon")
                .popover(isPresented: $choosingSymbol) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Sprite icon").font(.headline)
                            Spacer()
                            Button { choosingSymbol = false } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless).keyboardShortcut(.cancelAction)
                                .help("Close").accessibilityLabel("Close icon picker")
                        }
                        SymbolPicker(symbol: model.binding(\.symbol))
                    }
                    .frame(width: 330, height: 320).padding(12)
                }
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Sprite name", text: model.binding(\.name, coalesce: true))
                        .textFieldStyle(.plain).font(.system(size: 17, weight: .semibold, design: .rounded))
                        .accessibilityIdentifier("sprite-name")
                    Text(model.isSaved ? (model.hasChanges ? "Changes apply live to the menu bar" : "Live in the menu bar") : "Not saved yet")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z", modifiers: .command).disabled(!model.canUndo).help("Undo")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo).help("Redo")
                Button("Revert") { model.revert() }.disabled(!model.hasChanges)
                    .help("Back to how this sprite was when you opened it")
                if let template = model.template {
                    Button("Reset") { model.resetToTemplate() }
                        .help("Back to the gallery's “\(template.name)”: its design, values, rules and refresh. Undo brings your version back.")
                        .accessibilityIdentifier("reset-to-template")
                }
                if let onExport {
                    Button {
                        model.saveNow()
                        onExport(model.config)
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .help("Export this sprite as a shareable .menusprite file")
                }
                if !model.isSaved {
                    Button("Add sprite") { model.saveNow() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("save-sprite")
                }
                if onBack == nil {
                    Button { close() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                        .keyboardShortcut(.cancelAction).help("Close the studio").accessibilityLabel("Close studio")
                }
            }
            HStack(spacing: 12) {
                Picker("Studio Mode", selection: $model.activeTab) {
                    ForEach(StudioTab.allCases) { tab in
                        Label(tab.title, systemImage: tab.symbol).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 310)
                .accessibilityIdentifier("studio-surface")

                Divider().frame(height: 16)

                Toggle("Running", isOn: model.binding(\.enabled)).toggleStyle(.switch).controlSize(.small)
                    .help("Off stops its readings and commands").accessibilityIdentifier("sprite-enabled")
                Toggle("In bar", isOn: model.binding(\.showInMenuBar)).toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("sprite-menu-visible")

                Picker("Side", selection: Binding(get: { placement.showsLeft(model.id) }, set: { placement.setLeft(model.id, $0) })) {
                    Text("Left").tag(true)
                    Text("Right").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 88)
                .disabled(!model.config.showInMenuBar)
                .help(model.config.showInMenuBar
                      ? "Left sits over the front app's menus (\(placement.reveal == .hover ? "rest the pointer on it for \(placement.hoverDelay.formatted()) s" : "point at it and hold ⌘") to see them); right sits with the other menu bar items"
                      : "Turn on “In bar” to choose left or right side")
                .accessibilityIdentifier("sprite-side")

                Picker("Refresh", selection: model.binding(\.interval)) {
                    ForEach([1.0, 2, 5, 10, 30, 60], id: \.self) { Text("\(Int($0)) s").tag($0) }
                }
                .labelsHidden().frame(width: 66).help("How often the menu bar redraws this sprite's readings")
                .accessibilityIdentifier("sprite-interval")

                Spacer(minLength: 0)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 18).padding(.vertical, 10)
    }
}

/// SF Symbols by name, with a few common ones to tap.
struct SymbolPicker: View {
    @Binding var symbol: String
    @State private var search = ""
    static let common = ["cpu", "memorychip", "bolt", "bolt.fill", "network", "wifi", "internaldrive", "externaldrive",
                         "display", "battery.100percent", "fan.fill", "thermometer.medium", "gauge.with.dots.needle.50percent",
                         "chart.xyaxis.line", "chart.bar.fill", "waveform.path.ecg", "sparkles", "terminal", "brain",
                         "clock", "timer", "calendar", "envelope", "bell", "star.fill", "heart.fill", "flame", "leaf",
                         "cloud", "sun.max", "moon", "drop", "house", "cart", "creditcard", "dollarsign.circle",
                         "server.rack", "shippingbox", "cube", "hammer", "wrench.and.screwdriver", "gearshape",
                         "arrow.up", "arrow.down", "arrow.up.arrow.down", "checkmark.circle", "xmark.octagon",
                         "exclamationmark.triangle", "circle.fill", "square.fill", "triangle.fill", "person", "music.note", "gamecontroller",
                         SpriteSymbols.bluetooth, "wifi.slash", "airpodspro", "airpodsmax", "airpods", "beats.headphones", "headphones", "hifispeaker"]
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                TextField("Any SF Symbol name, e.g. cup.and.saucer", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { if SpriteSymbols.exists(query) { symbol = query } }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
                }
            }
            if !query.isEmpty {
                let valid = SpriteSymbols.exists(query)
                Button { symbol = query } label: {
                    Label { Text(valid ? "Use “\(query)”" : "No symbol called “\(query)”") } icon: { SymbolImage(name: valid ? query : "questionmark") }
                }.disabled(!valid)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34)), count: 8), spacing: 6) {
                    ForEach(Self.common.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { name in
                        Button { symbol = name } label: { SymbolImage(name: name).frame(width: 30, height: 28) }
                            .buttonStyle(.borderless)
                            .background(symbol == name ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .help(name)
                    }
                }
            }
        }
    }
}

/// An SF Symbol text field paired with a live preview button that opens the visual symbol picker.
struct SymbolField: View {
    let placeholder: String
    @Binding var symbol: String
    var allowEmpty = true
    @State private var picking = false

    var body: some View {
        let trimmed = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = !trimmed.isEmpty && SpriteSymbols.exists(trimmed)
        HStack(spacing: 6) {
            Button { picking = true } label: {
                Group {
                    if trimmed.isEmpty {
                        Image(systemName: "star.square.on.square").foregroundStyle(.secondary)
                    } else if valid {
                        SymbolImage(name: trimmed)
                    } else {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                .frame(width: 24, height: 22)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .help(trimmed.isEmpty ? "Choose an icon" : (valid ? "Change icon" : "Unknown symbol “\(trimmed)” · click to choose"))
            .accessibilityLabel("Choose icon")
            .popover(isPresented: $picking) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Choose icon").font(.headline)
                        Spacer()
                        if allowEmpty && !trimmed.isEmpty {
                            Button("Remove") { symbol = ""; picking = false }
                        }
                        Button { picking = false } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).keyboardShortcut(.cancelAction)
                            .help("Close").accessibilityLabel("Close icon picker")
                    }
                    SymbolPicker(symbol: $symbol)
                }
                .frame(width: 330, height: 320).padding(12)
            }
            TextField(placeholder, text: $symbol).textFieldStyle(.roundedBorder)
            if allowEmpty && !trimmed.isEmpty {
                Button { symbol = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Clear icon").accessibilityLabel("Clear icon")
            }
        }
    }
}

/// An SF Symbol, or one of MenuSprite's own (the Bluetooth mark), drawn the same way.
struct SymbolImage: View {
    let name: String
    var body: some View {
        if SpriteSymbols.custom.contains(name), let image = SpriteSymbols.image(name) {
            Image(nsImage: image).renderingMode(.template).resizable().aspectRatio(contentMode: .fit).frame(height: 15)
        } else {
            Image(systemName: name)
        }
    }
}

/// Swatches for a colour value: the parent's colour, the menu bar's own, adaptive system colours, or any colour.
struct ColorChoice: View {
    @Binding var value: String
    var allowInherit = true
    static let systemPresets = ["green", "yellow", "orange", "red", "blue", "cyan", "mint", "purple", "pink", "gray"]
    static let presets = ["FFFFFF", "30D158", "34C759", "FFD60A", "FF9F0A", "FF453A", "79BFFA", "0A84FF", "B8A1F3", "78DFBD", "A0A0A0", "000000"]

    var body: some View {
        FlowLayout(spacing: 5) {
            if allowInherit {
                swatch("inherit", help: "Same as the container") {
                    Image(systemName: "arrow.turn.left.up").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            swatch("auto", help: "Follows the menu bar: white on dark, black on light") {
                Circle().fill(LinearGradient(colors: [.white, .black], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 14, height: 14)
            }
            ForEach(Self.systemPresets, id: \.self) { name in
                swatch(name, help: "\(name.capitalized) (adaptive system colour)") {
                    Circle().fill(spriteColor(name)).frame(width: 14, height: 14)
                }
            }
            if SpriteColors.system(value) == nil, value != "auto", value != "inherit", SpriteColors.color(value) != nil {
                swatch(value, help: "#\(value)") { Circle().fill(spriteColor(value)).frame(width: 14, height: 14) }
            }
            ColorPicker("", selection: Binding(
                get: { SpriteColors.color(value).map { Color(nsColor: $0) } ?? .white },
                set: { value = Self.hex($0) ?? value }), supportsOpacity: false)
                .labelsHidden().frame(width: 26).help("Any colour")
        }
    }
    private func swatch<Content: View>(_ hex: String, help: String, @ViewBuilder content: () -> Content) -> some View {
        let active = Self.matches(value, hex)
        return Button { value = hex } label: {
            content().frame(width: 20, height: 20)
                .overlay(Circle().stroke(active ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: active ? 2 : 1))
        }.buttonStyle(.plain).help(help)
    }
    static func matches(_ a: String, _ b: String) -> Bool {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased() }
        return clean(a) == clean(b)
    }
    static func hex(_ color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return String(format: "%02X%02X%02X", Int(round(rgb.redComponent * 255)), Int(round(rgb.greenComponent * 255)), Int(round(rgb.blueComponent * 255)))
    }
}

/// Lays children left to right and wraps them onto new lines, like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 5
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(width, widest), height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; line = max(line, size.height)
        }
    }
}

/// A titled block in the studio's panes.
struct StudioSection<Content: View, Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.tertiary) }
                Spacer()
                accessory()
            }
            content()
        }
    }
}
extension StudioSection where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.subtitle = subtitle; self.accessory = { EmptyView() }; self.content = content
    }
}
