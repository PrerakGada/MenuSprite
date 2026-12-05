import SwiftUI
import UniformTypeIdentifiers
import SystemMonitoring

/// The left half of the Pro / Tree studio: the sprite as the menu bar draws it, enlarged and editable,
/// the pieces it is built from, and the selected piece's settings.
struct StudioDesignPane: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Canvas").font(.headline)
                    Text("Click a piece to select · drag onto another to arrange")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Picker("Backdrop", selection: $model.backdrop) {
                        ForEach(StudioBackdrop.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 185).help("Preview on Dark, Light, or Wallpaper")
                    Picker("Simulate", selection: $model.simulation) {
                        ForEach(ValueSimulation.allCases) { Text($0.shortTitle).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 225).help("Simulate live values to test rules")
                    Slider(value: $model.zoom, in: 3...7).frame(width: 70).help("Zoom")
                }
                .controlSize(.small)
                ScrollView(.horizontal) {
                    StudioCanvas(model: model, store: store).padding(.vertical, 4)
                }
                .frame(height: NSStatusBar.system.thickness * model.zoom + 44)
                StudioPalette(model: model, store: store)
            }
            .padding(16)
            Divider()
            HSplitView {
                StudioOutline(model: model).frame(minWidth: 170, idealWidth: 210, maxWidth: 300)
                GeometryReader { proxy in
                    ScrollView { NodeInspector(model: model, store: store).padding(16).frame(width: proxy.size.width, alignment: .leading) }
                }
                .frame(minWidth: 260, maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Canvas

/// The design drawn at menu-bar size and enlarged, with every piece clickable and draggable.
struct StudioCanvas: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    @State private var hovered: String?
    @State private var dragging: String?
    @State private var drop: (target: String, edge: DropEdge)?
    @State private var paletteDrop: (target: String, edge: DropEdge)?

    private static let inset: CGFloat = 14

    var body: some View {
        let height = NSStatusBar.system.thickness
        let output = model.renderPreview(height: height)
        let zoom = model.zoom
        let size = CGSize(width: output.size.width * zoom + Self.inset * 2, height: height * zoom + Self.inset * 2)
        let placed = output.placed
        ZStack(alignment: .topLeading) {
            StudioBackdropFill(backdrop: model.backdrop, cornerRadius: 10)
            Image(nsImage: Self.scaled(output.image, zoom: zoom, dark: model.backdrop.isDarkAppearance))
                .interpolation(.high)
                .offset(x: Self.inset, y: Self.inset)
                .accessibilityLabel(output.accessibilityText)
            ForEach(placed.filter { $0.id != model.design.root.id }, id: \.id) { piece in
                let rect = frame(piece.frame, zoom: zoom, height: height)
                let selected = model.selection == piece.id
                let marked = selected || hovered == piece.id || model.highlighted == piece.id
                if marked {
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(selected ? Color.accentColor : Color.accentColor.opacity(0.55),
                                style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: piece.kind.isContainer && !selected ? [4, 3] : []))
                        .frame(width: rect.width + 6, height: rect.height + 6)
                        .offset(x: rect.minX - 3, y: rect.minY - 3)
                        .allowsHitTesting(false)
                }
            }
            if let target = drop ?? paletteDrop, let piece = placed.first(where: { $0.id == target.target }) {
                indicator(frame(piece.frame, zoom: zoom, height: height), edge: target.edge)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let point) = phase { hovered = hit(point, placed: placed, zoom: zoom, height: height)?.id } else { hovered = nil }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = hit(value.startLocation, placed: placed, zoom: zoom, height: height)
                if dragging == nil, hypot(value.translation.width, value.translation.height) > 4,
                   let start, start.id != model.design.root.id { dragging = start.id }
                if let dragging { drop = target(at: value.location, excluding: dragging, placed: placed, zoom: zoom, height: height) }
            }
            .onEnded { value in
                if let dragging, let drop { model.edit { $0.move(dragging, to: drop.edge, of: drop.target) }; model.selection = dragging }
                else if dragging == nil { model.selection = hit(value.location, placed: placed, zoom: zoom, height: height)?.id }
                dragging = nil; drop = nil
            })
        .onDrop(of: [.plainText], delegate: PaletteDrop(model: model, store: store, placed: placed, zoom: zoom, height: height,
                                                        indicator: $paletteDrop, locate: target))
        .contextMenu { if model.selectedNode != nil { NodeActions(model: model) } }
    }

    /// A piece's frame in the canvas (y down), from its frame in the image (y up).
    private func frame(_ rect: CGRect, zoom: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: Self.inset + rect.minX * zoom, y: Self.inset + (height - rect.maxY) * zoom,
               width: rect.width * zoom, height: rect.height * zoom)
    }
    /// The innermost piece under a point; small pieces get a little slack so they are easy to hit.
    private func hit(_ point: CGPoint, placed: [DesignRenderer.Placed], zoom: CGFloat, height: CGFloat) -> DesignRenderer.Placed? {
        placed.last { frame($0.frame, zoom: zoom, height: height).insetBy(dx: -3, dy: -3).contains(point) }
    }
    /// The piece a drop at `point` lands on and which of its edges is nearest.
    fileprivate func target(at point: CGPoint, excluding moving: String?, placed: [DesignRenderer.Placed], zoom: CGFloat,
                            height: CGFloat) -> (target: String, edge: DropEdge)? {
        let excluded = moving.flatMap { model.design.node($0) }.map { Set($0.flattened.map(\.id)) } ?? []
        guard let piece = placed.last(where: { !excluded.contains($0.id) && frame($0.frame, zoom: zoom, height: height).insetBy(dx: -6, dy: -6).contains(point) })
            ?? placed.first(where: { $0.id == model.design.root.id }) else { return nil }
        let rect = frame(piece.frame, zoom: zoom, height: height)
        let distances: [(DropEdge, CGFloat)] = [
            (.left, (point.x - rect.minX) / max(1, rect.width)), (.right, (rect.maxX - point.x) / max(1, rect.width)),
            (.above, (point.y - rect.minY) / max(1, rect.height) * 1.6), (.below, (rect.maxY - point.y) / max(1, rect.height) * 1.6)
        ]
        return (piece.id, distances.min { $0.1 < $1.1 }!.0)
    }
    private func indicator(_ rect: CGRect, edge: DropEdge) -> some View {
        let line: CGRect = switch edge {
        case .left: CGRect(x: rect.minX - 5, y: rect.minY - 4, width: 3, height: rect.height + 8)
        case .right: CGRect(x: rect.maxX + 2, y: rect.minY - 4, width: 3, height: rect.height + 8)
        case .above: CGRect(x: rect.minX - 4, y: rect.minY - 5, width: rect.width + 8, height: 3)
        case .below: CGRect(x: rect.minX - 4, y: rect.maxY + 2, width: rect.width + 8, height: 3)
        }
        return Capsule().fill(Color.accentColor).frame(width: line.width, height: line.height)
            .offset(x: line.minX, y: line.minY).allowsHitTesting(false)
    }

    /// The menu-bar image rasterized crisply at Retina resolution (2×/3× backing pixels) from vectors,
    /// tinted the way the menu bar tints a template image.
    static func scaled(_ image: NSImage, zoom: CGFloat, dark: Bool) -> NSImage {
        DesignRenderer.retinaImage(from: image, zoom: zoom, dark: dark)
    }
}

/// New pieces dragged from the palette onto the canvas.
private struct PaletteDrop: DropDelegate {
    let model: StudioModel
    let store: MonitoringStore
    let placed: [DesignRenderer.Placed]
    let zoom: CGFloat
    let height: CGFloat
    @Binding var indicator: (target: String, edge: DropEdge)?
    let locate: (CGPoint, String?, [DesignRenderer.Placed], CGFloat, CGFloat) -> (target: String, edge: DropEdge)?

    func dropUpdated(info: DropInfo) -> DropProposal? {
        indicator = locate(info.location, nil, placed, zoom, height)
        return DropProposal(operation: .copy)
    }
    func dropExited(info: DropInfo) { indicator = nil }
    func performDrop(info: DropInfo) -> Bool {
        let spot = locate(info.location, nil, placed, zoom, height)
        indicator = nil
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let kind = object as? String else { return }
            Task { @MainActor in
                guard let node = StudioPalette.piece(kind, model: model) else { return }
                if let spot { model.selection = spot.target; model.add(node, edge: spot.edge) } else { model.add(node) }
            }
        }
        return true
    }
}

// MARK: - Palette

/// Pieces to add: click puts one beside the selection, dragging drops it exactly where you let go.
struct StudioPalette: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore

    /// A fresh piece for a palette entry ("text", "icon", "bar", "battery", "value:<variable>").
    @MainActor static func piece(_ kind: String, model: StudioModel) -> DesignNode? {
        switch kind {
        case "text":
            var node = DesignNode.text([.literal("Text")], size: 12, name: "Text"); node.style.tabular = false
            return node
        case "label":
            var node = DesignNode.text([.literal("LABEL")], size: 8.5, name: "Label")
            node.style.tabular = false; node.style.weight = .medium; node.style.shrinkToFit = true
            return node
        case "icon":
            var node = DesignNode(kind: .icon, name: "Icon", symbol: model.config.symbol); node.style.size = 14
            return node
        case "bar":
            var node = DesignNode(kind: .bar, name: "Bar", variable: model.design.variables.first { v in
                v.readingID.map { model.store.metric($0).unit == .percent } ?? false }?.id ?? model.design.variables.first?.id)
            node.style.size = 9
            return node
        case "battery":
            return DesignNode(kind: .battery, name: "Battery", variable: model.design.variables.first { $0.readingID == "battery.charge" }?.id)
        case "dot":
            return DesignNode.dot(size: 6, color: "green", name: "Dot")
        default:
            guard kind.hasPrefix("value:") else { return nil }
            var node = DesignNode.text([.value(String(kind.dropFirst(6)))], size: 12, name: "Value")
            node.style.align = .trailing
            return node
        }
    }

    var body: some View {
        FlowLayout(spacing: 6) {
            Text("Add").font(.caption).foregroundStyle(.secondary).padding(.vertical, 5)
            tile("text", "Text", "textformat")
            tile("label", "Small label", "textformat.size.smaller")
            Menu {
                if model.design.variables.isEmpty { Text("Add a value on the right first") }
                ForEach(model.design.variables) { variable in
                    Button(variable.name) { if let node = Self.piece("value:\(variable.id)", model: model) { model.add(node) } }
                }
            } label: { Label("Value", systemImage: "number") }
                .menuStyle(.borderlessButton).fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            tile("icon", "Icon", "star")
            tile("bar", "Level bar", "chart.bar.fill")
            tile("dot", "Dot", "circle.fill")
            tile("battery", "Battery", "battery.75percent")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .controlSize(.small)
    }
    private func tile(_ kind: String, _ title: String, _ symbol: String) -> some View {
        Button { if let node = Self.piece(kind, model: model) { model.add(node) } } label: {
            Label(title, systemImage: symbol).padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onDrag { NSItemProvider(object: kind as NSString) }
        .help("Click to add beside the selection, or drag onto the sprite")
    }
}

// MARK: - Structure actions

/// Split, merge, wrap and reorder for the selected piece; shared by the toolbar and context menus.
struct NodeActions: View {
    @ObservedObject var model: StudioModel
    var body: some View {
        if let node = model.selectedNode {
            let isRoot = node.id == model.design.root.id
            Button("Split sideways (row)") {
                var fresh: String?; model.edit { fresh = $0.split(node.id, axis: .row) }; model.selection = fresh ?? node.id }
            Button("Split top and bottom (column)") {
                var fresh: String?; model.edit { fresh = $0.split(node.id, axis: .column) }; model.selection = fresh ?? node.id }
            if model.design.canMergeWithNext(node.id) {
                Button("Merge with the next text") { model.edit { $0.mergeWithNext(node.id) } }
            }
            if node.kind.isContainer {
                Button(node.kind == .row ? "Turn into a column" : "Turn into a row") { model.edit { $0.flip(node.id) } }
                if !isRoot { Button("Unwrap (keep what is inside)") { model.edit { $0.unwrap(node.id) }; model.selection = nil } }
            }
            if !isRoot {
                let placement = model.design.root.parent(of: node.id)
                let canMoveEarlier = (placement?.1 ?? 0) > 0
                let canMoveLater = placement.map { $0.1 < $0.0.children.count - 1 } ?? false
                Divider()
                Button("Move earlier") { model.edit { $0.shift(node.id, by: -1) } }.disabled(!canMoveEarlier)
                Button("Move later") { model.edit { $0.shift(node.id, by: 1) } }.disabled(!canMoveLater)
                Button("Select the container") { model.selection = placement?.0.id }
                Button("Duplicate") { var copy: String?; model.edit { copy = $0.duplicate(node.id) }; model.selection = copy }
                Divider()
                Button("Delete", role: .destructive) { model.deleteSelection() }
            }
        }
    }
}

// MARK: - Outline

/// Every piece as an indented list: the easy way to reach small or nested pieces.
struct StudioOutline: View {
    @ObservedObject var model: StudioModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Pieces").font(.system(size: 12, weight: .semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                Spacer()
                if model.selection != nil {
                    Button("Quick edit") { model.selection = nil }
                        .buttonStyle(.borderless).font(.caption).help("Return to quick sprite settings")
                }
                if let node = model.selectedNode, node.id != model.design.root.id {
                    Button { model.deleteSelection() } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Delete the selected piece (⌘⌫)")
                        .keyboardShortcut(.delete, modifiers: .command)
                        .accessibilityLabel("Delete selected piece")
                }
            }.padding(.horizontal, 12).padding(.vertical, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    rows(model.design.root, depth: 0)
                }.padding(.horizontal, 6).padding(.bottom, 10)
            }
        }
    }
    private func rows(_ node: DesignNode, depth: Int) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 1) {
            OutlineRow(model: model, node: node, depth: depth)
            ForEach(node.children) { child in rows(child, depth: depth + 1) }
        })
    }
}

private struct OutlineRow: View {
    @ObservedObject var model: StudioModel
    let node: DesignNode
    let depth: Int
    var body: some View {
        let selected = model.selection == node.id
        Button { model.selection = node.id } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11)).frame(width: 14).foregroundStyle(.secondary)
                Text(node.id == model.design.root.id ? "Sprite" : model.design.title(of: node))
                    .font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if node.style.hidden { Image(systemName: "eye.slash").font(.system(size: 10)).foregroundStyle(.tertiary) }
            }
            .padding(.leading, CGFloat(depth) * 12 + 6).padding(.vertical, 4).padding(.trailing, 6)
            .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(node.style.hidden ? 0.55 : 1)
        .onHover { model.highlighted = $0 ? node.id : (model.highlighted == node.id ? nil : model.highlighted) }
        .contextMenu { NodeActions(model: model).onAppear { model.selection = node.id } }
    }
    private var icon: String {
        switch node.kind {
        case .row: "rectangle.split.3x1"; case .column: "rectangle.split.1x2"; case .text: node.referencedVariables.isEmpty ? "textformat" : "number"
        case .icon: "star"; case .bar: "chart.bar.fill"; case .battery: "battery.75percent"; case .dot: "circle.fill"
        }
    }
}

/// A setting's name above its control, so the inspector fits a narrow pane.
struct InspectorField<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.content = content }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }
}

// MARK: - Inspector

/// Settings for the selected piece: its content first, then how it looks, then how it sits.
struct NodeInspector: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore

    var body: some View {
        if let node = model.selectedNode {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    TextField("Name", text: model.node(node.id, \.name, fallback: "", coalesce: true))
                        .textFieldStyle(.plain).font(.system(size: 15, weight: .semibold))
                        .help("Rules pick their targets by this name")
                    Spacer()
                    Menu { NodeActions(model: model) } label: { Label("Arrange", systemImage: "square.split.2x1") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
                content(node)
                appearance(node)
                if node.kind.isContainer { layout(node) }
                affectingRules(node)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .controlSize(.small)
        } else {
            QuickEdit(model: model, store: store)
        }
    }

    @ViewBuilder private func content(_ node: DesignNode) -> some View {
        switch node.kind {
        case .text:
            StudioSection(title: "Text") { SegmentEditor(model: model, store: store, nodeID: node.id) }
        case .icon:
            StudioSection(title: "Symbol") {
                SymbolPicker(symbol: model.node(node.id, \.symbol, fallback: "star")).frame(height: 190)
            }
            StudioSection(title: "Fills with") {
                // A percentage fills the symbol's variable layers: wifi's bars, speaker.wave.3's waves.
                Picker("Value", selection: model.node(node.id, \.variable, fallback: nil)) {
                    Text("Nothing (drawn whole)").tag(String?.none)
                    ForEach(model.design.variables) { Text($0.name).tag(String?.some($0.id)) }
                }.labelsHidden()
                if node.variable != nil {
                    InspectorField("Full at") {
                        TextField("100", value: positiveMaximumBinding(node.id), format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 74)
                    }
                    Text("Symbols with layers (wifi, speaker.wave.3, cellularbars) fill as many as the value earns.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .bar, .battery:
            StudioSection(title: node.kind == .bar ? "Fills with" : "Charge from") {
                Picker("Value", selection: model.node(node.id, \.variable, fallback: nil)) {
                    Text("Nothing").tag(String?.none)
                    ForEach(model.design.variables) { Text($0.name).tag(String?.some($0.id)) }
                }.labelsHidden()
                if node.kind == .bar {
                    InspectorField("Style") {
                        Picker("Style", selection: Binding(
                            get: { model.design.node(node.id)?.style.effectiveBarStyle ?? .vertical },
                            set: { style in model.edit { $0.root.update(node.id) { $0.style.barStyle = style } } }
                        )) {
                            ForEach(BarStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 260)
                    }
                    InspectorField("Full at") {
                        TextField("100", value: positiveMaximumBinding(node.id), format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 74)
                    }
                } else {
                    Toggle("Charge drawn inside the battery", isOn: model.node(node.id, \.style.chargeInside, fallback: true))
                }
            }
        case .row, .column, .dot:
            EmptyView()
        }
    }

    @ViewBuilder private func appearance(_ node: DesignNode) -> some View {
        StudioSection(title: "Look") {
            VStack(alignment: .leading, spacing: 10) {
                InspectorField("Colour") {
                    ColorChoice(value: model.node(node.id, \.style.color, fallback: "inherit"), allowInherit: node.id != model.design.root.id)
                }
                if node.kind == .text || node.kind == .icon || node.kind == .bar || node.kind == .dot {
                    let size = sizeBinding(node)
                    InspectorField(node.kind == .text ? "Size" : (node.kind == .bar ? "Width" : "Size")) {
                        HStack {
                            Slider(value: size, in: node.kind == .dot ? 3...14 : (node.kind == .bar ? 3...40 : 6...22), step: 0.5).frame(width: 150)
                            Text(String(format: "%.1f pt", size.wrappedValue)).monospacedDigit().frame(width: 50, alignment: .trailing)
                        }
                    }
                }
                if node.kind == .text {
                    InspectorField("Weight") {
                        Picker("Weight", selection: model.node(node.id, \.style.weight, fallback: .regular)) {
                            ForEach(DesignWeight.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden().frame(width: 150)
                    }
                    InspectorField("Font design") {
                        Picker("Font design", selection: Binding<FontDesign?>(
                            get: { model.design.node(node.id)?.style.fontDesign },
                            set: { design in model.edit { $0.root.update(node.id) { $0.style.fontDesign = design } } }
                        )) {
                            Text("Inherit").tag(FontDesign?.none)
                            ForEach(FontDesign.allCases, id: \.self) { Text($0.title).tag(FontDesign?.some($0)) }
                        }.labelsHidden().frame(width: 150)
                    }
                    Toggle("Fixed-width digits", isOn: model.node(node.id, \.style.tabular, fallback: true))
                    Toggle("Shrink to fit (small labels)", isOn: model.node(node.id, \.style.shrinkToFit, fallback: false))
                }
                if node.kind.isContainer || node.kind == .text {
                    InspectorField("Background capsule") {
                        Picker("Background", selection: Binding<String>(
                            get: { model.design.node(node.id)?.style.background ?? "none" },
                            set: { value in model.edit { $0.root.update(node.id) { $0.style.background = value == "none" ? nil : value } } }
                        )) {
                            Text("None").tag("none")
                            Text("Pill").tag("pill")
                            Text("Tinted").tag("tinted")
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 185)
                    }
                }
                if !node.kind.isContainer {
                    InspectorField("Align") {
                        Picker("Align", selection: model.node(node.id, \.style.align, fallback: .center)) {
                            Image(systemName: "text.alignleft").tag(DesignAlign.leading)
                            Image(systemName: "text.aligncenter").tag(DesignAlign.center)
                            Image(systemName: "text.alignright").tag(DesignAlign.trailing)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 120)
                    }
                }
                InspectorField("Opacity") {
                    HStack {
                        Slider(value: model.node(node.id, \.style.opacity, fallback: 1, coalesce: true), in: 0.1...1).frame(width: 150)
                        Text("\(Int(round(node.style.opacity * 100)))%").monospacedDigit().frame(width: 42, alignment: .trailing)
                    }
                }
                if node.id != model.design.root.id {
                    Toggle("Hidden (rules can show it)", isOn: model.node(node.id, \.style.hidden, fallback: false))
                }
            }
        }
    }
    private func sizeBinding(_ node: DesignNode) -> Binding<Double> {
        let fallback: Double = switch node.kind {
        case .icon: 14
        case .bar: node.style.effectiveBarStyle == .vertical ? 9 : (node.style.effectiveBarStyle == .ring ? 15 : 28)
        case .dot: 6
        default: 12
        }
        return Binding(get: { model.design.node(node.id)?.style.size ?? fallback },
                       set: { value in model.edit(coalesce: true) { $0.root.update(node.id) { $0.style.size = value } } })
    }
    private func positiveMaximumBinding(_ id: String) -> Binding<Double> {
        Binding(get: { model.design.node(id)?.style.maximum ?? 100 },
                set: { value in model.edit(coalesce: true) { $0.root.update(id) { $0.style.maximum = max(0.01, value.isFinite ? value : 100) } } })
    }

    @ViewBuilder private func layout(_ node: DesignNode) -> some View {
        StudioSection(title: node.kind == .row ? "Row" : "Column") {
            VStack(alignment: .leading, spacing: 10) {
                InspectorField("Direction") {
                    Picker("Direction", selection: Binding(get: { node.kind }, set: { kind in if kind != node.kind { model.edit { $0.flip(node.id) } } })) {
                        Text("Side by side").tag(DesignNodeKind.row)
                        Text("Stacked").tag(DesignNodeKind.column)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                }
                InspectorField("Gap") {
                    HStack {
                        Slider(value: model.node(node.id, \.style.gap, fallback: 4, coalesce: true), in: 0...16, step: 0.5).frame(width: 150)
                        Text(String(format: "%.1f pt", node.style.gap)).monospacedDigit().frame(width: 50, alignment: .trailing)
                    }
                }
                InspectorField("Spread") {
                    Picker("Spread", selection: model.node(node.id, \.style.justify, fallback: .center)) {
                        ForEach(DesignJustify.allCases.filter { node.kind == .column || $0 != .even || $0 == node.style.justify }, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 150)
                }
                InspectorField("Side padding") {
                    HStack {
                        Slider(value: model.node(node.id, \.style.padding, fallback: 0, coalesce: true), in: 0...12, step: 0.5).frame(width: 150)
                        Text(String(format: "%.1f pt", node.style.padding)).monospacedDigit().frame(width: 50, alignment: .trailing)
                    }
                }
            }
        }
    }

    @ViewBuilder private func affectingRules(_ node: DesignNode) -> some View {
        let rules = model.design.rules.filter { rule in (rule.branches.flatMap(\.actions) + rule.otherwise).contains { $0.target == node.id } }
        if !rules.isEmpty {
            StudioSection(title: "Changed by rules") {
                ForEach(rules) { rule in
                    Label(rule.name.isEmpty ? "Untitled rule" : rule.name, systemImage: rule.enabled ? "wand.and.stars" : "pause.circle")
                        .font(.callout).foregroundStyle(rule.enabled ? .primary : .secondary)
                }
            }
        }
    }
}

// MARK: - Text content

/// A text's content as chips: typed text and values, in order. Values show their live reading.
struct SegmentEditor: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let nodeID: String
    @State private var editingTemplate = false

    private var segments: [TextSegment] { model.design.node(nodeID)?.segments ?? [] }
    private func setSegments(_ value: [TextSegment], coalesce: Bool = false) {
        model.edit(coalesce: coalesce) { $0.root.update(nodeID) { $0.segments = value } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 5) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in chip(index, segment) }
                Menu {
                    Button("Typed text") { setSegments(segments + [.literal("")]) }
                    if !model.design.variables.isEmpty {
                        Section("Values") {
                            ForEach(model.design.variables) { variable in
                                Button(variable.name) { setSegments(segments + [.value(variable.id)]) }
                            }
                        }
                    }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Add typed text or a value")
            }
            DisclosureGroup("Edit as one line", isExpanded: $editingTemplate) {
                TextField("{value}%", text: Binding(get: { TextTemplate.string(segments) },
                                                     set: { setSegments(TextTemplate.parse($0), coalesce: true) }))
                    .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                Text(model.design.variables.isEmpty
                     ? "Add a value on the right to insert live readings as {key}."
                     : "Values are written in braces by their key: " + model.design.variables.map { "{\($0.id)}" }.joined(separator: " "))
                    .font(.caption).foregroundStyle(.secondary)
            }.font(.caption)
        }
    }

    @ViewBuilder private func chip(_ index: Int, _ segment: TextSegment) -> some View {
        switch segment {
        case .literal(let text):
            HStack(spacing: 2) {
                TextField("text", text: Binding(get: { text }, set: { value in
                    var next = segments; guard next.indices.contains(index) else { return }
                    next[index] = .literal(value); setSegments(next, coalesce: true)
                }))
                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                .frame(minWidth: 18, idealWidth: CGFloat(max(2, text.count)) * 8.5 + 6).fixedSize()
                remove(index)
            }
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        case .value(let id):
            let variable = model.design.variable(id)
            let live = variable.map { store.designValues(model.design).formatted($0) } ?? "missing"
            Menu {
                ForEach(model.design.variables) { other in
                    Button(other.name) { var next = segments; next[index] = .value(other.id); setSegments(next) }
                }
                Divider()
                Button("Move left") { var next = segments; if index > 0 { next.swapAt(index, index - 1); setSegments(next) } }.disabled(index == 0)
                Button("Move right") { var next = segments; if index < next.count - 1 { next.swapAt(index, index + 1); setSegments(next) } }.disabled(index >= segments.count - 1)
                Button("Remove", role: .destructive) { var next = segments; next.remove(at: index); setSegments(next) }
            } label: {
                HStack(spacing: 5) {
                    Text(variable?.name ?? id).font(.system(size: 12, weight: .semibold))
                    Text(live).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.2), in: Capsule())
            .help("A live value · click to swap, move or remove it")
        }
    }
    private func remove(_ index: Int) -> some View {
        Button { var next = segments; if next.indices.contains(index) { next.remove(at: index); setSegments(next) } } label: {
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
        }.buttonStyle(.plain)
    }
}


// MARK: - Quick edit

/// What the studio shows before anything is selected: the handful of changes most people want,
/// in plain words, with no tree to understand first. Clicking a piece above still opens every setting.
private struct QuickEdit: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore

    private var labels: [DesignNode] {
        model.design.root.flattened.filter {
            $0.kind == .text && $0.referencedVariables.isEmpty
                && !($0.name == "Lift" && TextTemplate.string($0.segments).trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
    private var icons: [DesignNode] { model.design.root.flattened.filter { $0.kind == .icon } }
    private var hasResizable: Bool { model.design.root.flattened.contains { $0.kind == .text || $0.kind == .icon || $0.kind == .bar } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Change this sprite").font(.system(size: 15, weight: .semibold))
            let readings = model.design.variables.filter { $0.readingID != nil }
            if !readings.isEmpty {
                InspectorField(readings.count == 1 ? "Shows" : "Shows these") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(readings) { variable in readingMenu(variable) }
                    }
                }
            }
            if !labels.isEmpty {
                InspectorField(labels.count == 1 ? "Label" : "Labels") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(labels) { label in
                            TextField(label.name.isEmpty ? "Label" : label.name, text: Binding(
                                get: { TextTemplate.string(model.design.node(label.id)?.segments ?? []) },
                                set: { value in model.edit(coalesce: true) { $0.root.update(label.id) { $0.segments = [.literal(value)] } } }))
                                .textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                        }
                    }
                }
            }
            InspectorField("Colour") {
                ColorChoice(value: model.node(model.design.root.id, \.style.color, fallback: "auto"), allowInherit: false)
            }
            if hasResizable {
                InspectorField("Size") {
                    HStack {
                        Button { resize(-1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                        Button { resize(1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
                    }
                }
            }
            InspectorField("Icon") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Show an icon", isOn: Binding(get: { !icons.isEmpty }, set: { show in setIcon(show) }))
                    if let icon = icons.first {
                        SymbolPicker(symbol: model.node(icon.id, \.symbol, fallback: "star")).frame(height: 150)
                    }
                }
            }
            Text("For anything else, click a part of the sprite above. To change what opens when the sprite is clicked, switch to Board at the top.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A menu of every everyday reading, by category, that swaps what this value shows.
    private func readingMenu(_ variable: SpriteVariable) -> some View {
        let groups = Dictionary(grouping: store.catalog.filter { !$0.advanced }, by: \.group)
        return Menu {
            ForEach(MetricGroup.allCases, id: \.self) { group in
                if let metrics = groups[group], !metrics.isEmpty {
                    Menu(group.rawValue) {
                        ForEach(metrics, id: \.id) { metric in
                            Button(metric.name) { swap(variable.id, to: metric) }
                        }
                    }
                }
            }
        } label: {
            Label(variable.readingID.map { store.metric($0).name } ?? variable.name,
                  systemImage: variable.readingID.map { store.metric($0).group.icon } ?? "number")
        }
        .fixedSize()
    }

    private func swap(_ id: String, to metric: Metric) {
        model.edit { design in
            guard let index = design.variables.firstIndex(where: { $0.id == id }) else { return }
            design.variables[index].source = .reading(metric: metric.id)
            design.variables[index].name = metric.name
        }
    }
    /// Every text, icon and bar one point smaller or larger, so the sprite keeps its proportions.
    private func resize(_ delta: Double) {
        model.edit { design in
            func walk(_ node: inout DesignNode) {
                if node.kind == .text || node.kind == .icon {
                    node.style.size = min(22, max(6, (node.style.size ?? (node.kind == .icon ? 14 : 12)) + delta))
                } else if node.kind == .bar {
                    node.style.size = min(20, max(3, (node.style.size ?? 9) + delta))
                }
                for index in node.children.indices { walk(&node.children[index]) }
            }
            walk(&design.root)
        }
    }
    private func setIcon(_ show: Bool) {
        model.edit { design in
            if show {
                var icon = DesignNode(kind: .icon, name: "Icon", symbol: model.config.symbol); icon.style.size = 14
                if design.root.kind == .row { design.root.children.insert(icon, at: 0) }
                else { design.insert(icon, at: .left, of: design.root.id) }
            } else {
                for icon in design.root.flattened where icon.kind == .icon { design.delete(icon.id) }
            }
        }
    }
}

// MARK: - Guided Design Tab (Zero-Jargon, 2-Column)

/// Default Studio tab: 1-click Layout Switcher, inline Data & Formatting (no split-brain),
/// Typography / Pill / Gauge Style / Icon controls, Smart Color Rules, and When Clicked picker.
struct StudioSimpleDesignPane: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore

    @State private var pickingReading = false
    @State private var thresholdWarn: Double = 60
    @State private var thresholdAlert: Double = 85
    @State private var customBgColor: String = "blue"

    private static let thresholdRuleName = "Threshold alert"

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                // Left column: Layout + Data & Formatting + Icon
                VStack(alignment: .leading, spacing: 14) {
                    layoutSwitcherCard
                    dataAndFormattingCard
                    iconCard
                }
                .frame(maxWidth: .infinity)

                // Right column: Typography/Surface/Bar + Smart Color Rules + When Clicked
                VStack(alignment: .leading, spacing: 14) {
                    typographyAndSurfaceCard
                    smartColorRulesCard
                    whenClickedCard
                }
                .frame(maxWidth: .infinity)
            }
            .padding(18)
        }
        .controlSize(.small)
        .sheet(isPresented: $pickingReading) {
            InlineReadingPickerSheet(model: model, store: store)
        }
        .onAppear { syncThresholdState() }
        .onChange(of: model.config.id) { _, _ in syncThresholdState() }
    }

    // MARK: Left Column Cards

    private var layoutSwitcherCard: some View {
        let activeLayout = model.design.inferredQuickLayout
        return designCard("Layout", subtitle: "1-click switch · keeps your data & rules") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(SpriteQuickLayout.allCases) { layout in
                    let active = activeLayout == layout
                    Button {
                        model.selection = nil
                        model.edit { $0.convertLayout(to: layout) }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: layout.symbol)
                                .font(.system(size: 14, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? Color.accentColor : .secondary)
                            Text(layout.title)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(active ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: active ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var dataAndFormattingCard: some View {
        let variables = model.design.variables
        let labels = editableLabelNodes
        return designCard("Data & Formatting", accessory: {
            Menu {
                Button { pickingReading = true } label: { Label("Add System Reading…", systemImage: "gauge.with.dots.needle.50percent") }
                Button {
                    _ = model.addVariable(SpriteVariable(id: "cmd", name: "Command",
                                                         source: .command(CommandSource(command: "date +%H:%M"))))
                } label: { Label("Add Shell Command", systemImage: "terminal") }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }) {
            if variables.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("This sprite shows fixed text right now. Bind a live system reading or shell command to make it dynamic.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { pickingReading = true } label: {
                            Label("Add System Reading…", systemImage: "plus.circle")
                        }
                        Button {
                            _ = model.addVariable(SpriteVariable(id: "cmd", name: "Command",
                                                                 source: .command(CommandSource(command: "date +%H:%M"))))
                        } label: {
                            Label("Add Shell Command", systemImage: "terminal")
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(variables) { variable in
                        variableRow(variable)
                        if variable.id != variables.last?.id { Divider() }
                    }
                }
            }

            if !labels.isEmpty {
                Divider().padding(.vertical, 2)
                VStack(alignment: .leading, spacing: 6) {
                    Text(labels.count == 1 ? "Label" : "Labels")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(labels) { label in
                        HStack(spacing: 8) {
                            TextField("Label", text: Binding(
                                get: { TextTemplate.string(model.design.node(label.id)?.segments ?? []) },
                                set: { text in model.edit(coalesce: true) { $0.root.update(label.id) { $0.segments = [.literal(text)] } } }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 180)
                            Button {
                                model.edit { $0.delete(label.id) }
                            } label: {
                                Image(systemName: "minus.circle").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Hide this label")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func variableRow(_ variable: SpriteVariable) -> some View {
        switch variable.source {
        case .reading(let metricID):
            let current = store.metric(metricID)
            let groups = Dictionary(grouping: store.catalog.filter { !$0.advanced }, by: \.group)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(MetricGroup.allCases, id: \.self) { group in
                            if let metrics = groups[group], !metrics.isEmpty {
                                Menu(group.rawValue) {
                                    ForEach(metrics, id: \.id) { metric in
                                        Button(metric.name) {
                                            model.edit { design in
                                                if let idx = design.variables.firstIndex(where: { $0.id == variable.id }) {
                                                    design.variables[idx].source = .reading(metric: metric.id)
                                                    design.variables[idx].name = metric.name
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: current.group.icon).foregroundStyle(Color.accentColor)
                            Text(current.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(nsColor: .textBackgroundColor).opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.10)))
                    }
                    .menuStyle(.borderlessButton)

                    Text(store.designValues(model.design).formatted(variable))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 42, alignment: .trailing)
                }

                HStack(spacing: 12) {
                    Toggle("Unit", isOn: model.variable(variable.id, \.format.showUnit, fallback: true))
                    if current.unit == .celsius {
                        Toggle("°F", isOn: model.variable(variable.id, \.format.fahrenheit, fallback: false))
                    } else if current.unit == .bytesPerSecond {
                        Toggle("Bits", isOn: model.variable(variable.id, \.format.bits, fallback: false))
                    }
                    Spacer()
                    if current.unit != .text {
                        Text("Decimals").font(.caption).foregroundStyle(.secondary)
                        Picker("Decimals", selection: model.variable(variable.id, \.format.decimals, fallback: 0)) {
                            Text("0").tag(0); Text("1").tag(1); Text("2").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 90)
                    }
                }
            }

        case .command(let cmd):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "terminal").foregroundStyle(Color.accentColor)
                    Text(variable.name).font(.callout.weight(.medium))
                    Spacer()
                    Button("Run") { Task { await store.commands.run(cmd) } }
                    Button("Edit Script →") { model.activeTab = .tree }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color.accentColor)
                }
                Text(cmd.command)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            }

        case .constant(let text):
            HStack(spacing: 8) {
                Image(systemName: "textformat").foregroundStyle(.secondary)
                TextField("Text", text: Binding(
                    get: { text },
                    set: { newText in
                        model.edit(coalesce: true) { design in
                            if let idx = design.variables.firstIndex(where: { $0.id == variable.id }) {
                                design.variables[idx].source = .constant(text: newText)
                            }
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }
        }
    }

    private var iconCard: some View {
        let icons = model.design.root.flattened.filter { $0.kind == .icon }
        let hasIcon = !icons.isEmpty
        return designCard("Icon") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle("Show icon in menu bar", isOn: Binding(
                        get: { hasIcon },
                        set: { show in setLeadingIcon(show) }
                    ))
                    Spacer()
                    if let first = icons.first, model.design.root.kind == .row, model.design.root.children.count >= 2 {
                        let trailing = model.design.root.children.last?.find(first.id) != nil
                        Picker("Position", selection: Binding(
                            get: { trailing },
                            set: { putTrailing in moveIcon(first.id, trailing: putTrailing) }
                        )) {
                            Text("Left").tag(false)
                            Text("Right").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 110)
                    }
                }
                if let icon = icons.first {
                    SymbolField(placeholder: "SF Symbol", symbol: model.node(icon.id, \.symbol, fallback: model.config.symbol), allowEmpty: false)
                }
            }
        }
    }

    // MARK: Right Column Cards

    private var typographyAndSurfaceCard: some View {
        let rootStyle = model.design.root.style
        let barNodes = model.design.root.flattened.filter { $0.kind == .bar }
        let bgMode: String = {
            guard let bg = rootStyle.background?.lowercased(), !bg.isEmpty, bg != "none" else { return "none" }
            if bg == "pill" || bg == "tinted" { return bg }
            return "color"
        }()

        return designCard("Typography, Pill & Style") {
            VStack(alignment: .leading, spacing: 10) {
                InspectorField("Font Design") {
                    Picker("Font Design", selection: Binding<FontDesign>(
                        get: { model.design.root.style.effectiveFontDesign },
                        set: { fontDesign in setSpriteFontDesign(fontDesign) }
                    )) {
                        ForEach(FontDesign.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                HStack(spacing: 12) {
                    InspectorField("Text Size") {
                        HStack(spacing: 6) {
                            Button { resizeAll(-1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                            Button { resizeAll(1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
                        }
                    }
                    Spacer()
                    InspectorField("Value Weight") {
                        Picker("Weight", selection: Binding<DesignWeight>(
                            get: { primaryValueWeight },
                            set: { weight in setValueWeight(weight) }
                        )) {
                            ForEach([DesignWeight.regular, .medium, .semibold, .bold], id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 105)
                    }
                }

                Divider()

                InspectorField("Background Capsule") {
                    Picker("Background", selection: Binding<String>(
                        get: { bgMode },
                        set: { mode in setRootBackground(mode) }
                    )) {
                        Text("None").tag("none")
                        Text("Pill").tag("pill")
                        Text("Tinted").tag("tinted")
                        Text("Color").tag("color")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if bgMode == "color" {
                    ColorChoice(value: Binding(
                        get: { model.design.root.style.background ?? customBgColor },
                        set: { color in
                            customBgColor = color
                            model.edit { $0.root.style.background = color }
                        }
                    ), allowInherit: false)
                }

                if bgMode != "none" {
                    HStack(spacing: 8) {
                        Toggle("Full capsule", isOn: Binding(
                            get: { model.design.root.style.cornerRadius == nil },
                            set: { full in model.edit { $0.root.style.cornerRadius = full ? nil : 5 } }
                        ))
                        if let radius = model.design.root.style.cornerRadius {
                            Slider(value: Binding(
                                get: { radius },
                                set: { r in model.edit(coalesce: true) { $0.root.style.cornerRadius = r } }
                            ), in: 0...11, step: 0.5)
                            Text("\(String(format: "%.1f", radius)) pt").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }

                if !barNodes.isEmpty {
                    Divider()
                    InspectorField("Gauge / Bar Style") {
                        Picker("Bar Style", selection: Binding<BarStyle>(
                            get: { barNodes.first?.style.effectiveBarStyle ?? .vertical },
                            set: { style in setAllBarsStyle(style) }
                        )) {
                            ForEach(BarStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
            }
        }
    }

    private var smartColorRulesCard: some View {
        let primaryVar = model.design.variables.first
        let hasThreshold = model.design.rules.contains { $0.name == Self.thresholdRuleName }

        return designCard("Smart Color Rules", accessory: {
            if !model.design.rules.isEmpty {
                Button("\(model.design.rules.count) rule\(model.design.rules.count == 1 ? "" : "s") · Pro →") {
                    model.activeTab = .tree
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
            }
        }) {
            VStack(alignment: .leading, spacing: 10) {
                InspectorField("Base Color") {
                    ColorChoice(value: model.node(model.design.root.id, \.style.color, fallback: "auto"), allowInherit: false)
                }

                if let primaryVar {
                    Divider()
                    Toggle("Auto-color by threshold (\(primaryVar.name))", isOn: Binding(
                        get: { hasThreshold },
                        set: { enabled in toggleThresholdRule(enabled, variableID: primaryVar.id) }
                    ))

                    if hasThreshold {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Circle().fill(Color.orange).frame(width: 8, height: 8)
                                Text("Warning ≥").font(.caption).foregroundStyle(.secondary).frame(width: 68, alignment: .leading)
                                Slider(value: $thresholdWarn, in: 10...95, step: 5)
                                    .onChange(of: thresholdWarn) { _, _ in
                                        if thresholdAlert <= thresholdWarn { thresholdAlert = min(100, thresholdWarn + 5) }
                                        applyThresholdRule(variableID: primaryVar.id)
                                    }
                                Text("\(Int(thresholdWarn))").font(.caption.monospacedDigit()).frame(width: 28, alignment: .trailing)
                            }
                            HStack(spacing: 8) {
                                Circle().fill(Color.red).frame(width: 8, height: 8)
                                Text("Alert ≥").font(.caption).foregroundStyle(.secondary).frame(width: 68, alignment: .leading)
                                Slider(value: $thresholdAlert, in: 15...100, step: 5)
                                    .onChange(of: thresholdAlert) { _, _ in
                                        if thresholdWarn >= thresholdAlert { thresholdWarn = max(5, thresholdAlert - 5) }
                                        applyThresholdRule(variableID: primaryVar.id)
                                    }
                                Text("\(Int(thresholdAlert))").font(.caption.monospacedDigit()).frame(width: 28, alignment: .trailing)
                            }
                            Text("Tip: Use Simulate (20% / 75% / 95%) above to preview colors live.")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    // Contextual 1-click smart presets
                    FlowLayout(spacing: 6) {
                        Button("60 / 85% Load") {
                            thresholdWarn = 60; thresholdAlert = 85
                            applyThresholdRule(variableID: primaryVar.id)
                        }
                        if primaryVar.readingID?.hasPrefix("memory.") == true {
                            Button("Memory Pressure") { applyMemoryPressureRule() }
                        }
                        if let rid = primaryVar.readingID, store.metric(rid).unit == .celsius {
                            Button("Thermal 65°/85°") {
                                thresholdWarn = 65; thresholdAlert = 85
                                applyThresholdRule(variableID: primaryVar.id)
                            }
                        }
                        if let rid = primaryVar.readingID, store.metric(rid).group == .ai, store.metric(rid).unit == .percent {
                            Button("AI Usage Pace") { applyAIPaceRule(variableID: primaryVar.id) }
                        }
                        if !model.design.rules.isEmpty {
                            Button("Clear Rules", role: .destructive) {
                                model.edit { $0.rules = [] }
                            }
                        }
                    }
                }
            }
        }
    }

    private var whenClickedCard: some View {
        let board = model.design.board
        let blockCount = board.map { max(0, $0.root.flattened.count - 1) } ?? 0
        return designCard("When Clicked") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: board == nil ? "macwindow" : "rectangle.portrait.on.rectangle.portrait")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(board == nil ? "Classic MenuSprite Panel" : "Custom Click Board (\(blockCount) blocks)")
                            .font(.callout.weight(.medium))
                        Text(board == nil
                             ? "Opens MenuSprite's built-in interactive panel for these readings."
                             : "Opens your custom layout with charts, gauges, stats, and actions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack(spacing: 8) {
                    if board != nil {
                        Button("Use Classic Panel") {
                            model.edit { $0.board = nil }
                            model.boardSelection = nil
                        }
                    } else {
                        Button("Create Dashboard Board") {
                            model.edit { $0.board = BoardStarterTemplate.metricDashboard.make(for: model.config, store: store) }
                        }
                    }
                    Spacer()
                    Button {
                        model.activeTab = .board
                    } label: {
                        Label("Customize Board →", systemImage: "rectangle.portrait.on.rectangle.portrait")
                    }
                }
            }
        }
    }

    // MARK: Card Chrome & Helpers

    private func designCard<Content: View, Accessory: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                if let subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer()
                accessory()
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.primary.opacity(0.08)))
    }

    private func designCard<Content: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        designCard(title, subtitle: subtitle, accessory: { EmptyView() }, content: content)
    }

    private var editableLabelNodes: [DesignNode] {
        model.design.root.flattened.filter {
            $0.kind == .text && $0.referencedVariables.isEmpty
                && $0.name != "%"
                && !TextTemplate.string($0.segments).trimmingCharacters(in: .whitespaces).isEmpty
                && TextTemplate.string($0.segments).trimmingCharacters(in: .whitespaces) != "%"
        }
    }

    private var primaryValueWeight: DesignWeight {
        model.design.root.flattened.first { $0.kind == .text && !$0.referencedVariables.isEmpty }?.style.weight ?? .regular
    }

    private func setSpriteFontDesign(_ fontDesign: FontDesign) {
        model.edit { design in
            design.root.style.fontDesign = fontDesign
            func clearOverrides(_ node: inout DesignNode, isRoot: Bool) {
                if !isRoot { node.style.fontDesign = nil }
                for idx in node.children.indices { clearOverrides(&node.children[idx], isRoot: false) }
            }
            clearOverrides(&design.root, isRoot: true)
        }
    }

    private func setValueWeight(_ weight: DesignWeight) {
        model.edit { design in
            func walk(_ node: inout DesignNode) {
                if node.kind == .text, !node.referencedVariables.isEmpty || node.name == "%" {
                    node.style.weight = weight
                }
                for idx in node.children.indices { walk(&node.children[idx]) }
            }
            walk(&design.root)
        }
    }

    private func resizeAll(_ delta: Double) {
        model.edit { design in
            func walk(_ node: inout DesignNode) {
                if node.kind == .text || node.kind == .icon {
                    node.style.size = min(22, max(6, (node.style.size ?? (node.kind == .icon ? 14 : 12)) + delta))
                } else if node.kind == .bar {
                    let maxBar: Double = node.style.effectiveBarStyle == .horizontal || node.style.effectiveBarStyle == .segmented ? 60 : 20
                    let fallback: Double = node.style.effectiveBarStyle == .ring ? 15 : (node.style.effectiveBarStyle == .vertical ? 9 : 28)
                    node.style.size = min(maxBar, max(4, (node.style.size ?? fallback) + delta))
                } else if node.kind == .dot {
                    node.style.size = min(14, max(3, (node.style.size ?? 6) + delta))
                }
                for idx in node.children.indices { walk(&node.children[idx]) }
            }
            walk(&design.root)
        }
    }

    private func setRootBackground(_ mode: String) {
        model.edit { design in
            switch mode {
            case "none":
                design.root.style.background = nil
                design.root.style.cornerRadius = nil
                if design.root.style.padding >= DesignOpticalDefaults.pillPadding { design.root.style.padding = 3 }
            case "pill":
                design.root.style.background = "pill"
                design.root.style.padding = max(design.root.style.padding, DesignOpticalDefaults.pillPadding)
            case "tinted":
                design.root.style.background = "tinted"
                design.root.style.padding = max(design.root.style.padding, DesignOpticalDefaults.pillPadding)
            default:
                design.root.style.background = customBgColor
                design.root.style.padding = max(design.root.style.padding, DesignOpticalDefaults.pillPadding)
            }
        }
    }

    private func setAllBarsStyle(_ style: BarStyle) {
        model.edit { design in
            func walk(_ node: inout DesignNode) {
                if node.kind == .bar {
                    node.style.barStyle = style
                    switch style {
                    case .vertical: node.style.size = 9
                    case .horizontal: node.style.size = 28
                    case .segmented: node.style.size = 26
                    case .ring: node.style.size = 15
                    }
                }
                for idx in node.children.indices { walk(&node.children[idx]) }
            }
            walk(&design.root)
        }
    }

    private func setLeadingIcon(_ show: Bool) {
        model.edit { design in
            if show {
                var icon = DesignNode(kind: .icon, name: "Icon", symbol: model.config.symbol)
                icon.style.size = 14
                if design.root.kind == .row { design.root.children.insert(icon, at: 0) }
                else { design.insert(icon, at: .left, of: design.root.id) }
            } else {
                for icon in design.root.flattened where icon.kind == .icon { design.delete(icon.id) }
            }
        }
    }

    private func moveIcon(_ iconID: String, trailing: Bool) {
        model.edit { design in
            guard design.root.kind == .row,
                  let idx = design.root.children.firstIndex(where: { $0.find(iconID) != nil }) else { return }
            let moved = design.root.children.remove(at: idx)
            if trailing { design.root.children.append(moved) }
            else { design.root.children.insert(moved, at: 0) }
        }
    }

    private func primaryRuleTarget(in design: SpriteDesign) -> String {
        if let bar = design.root.flattened.first(where: { $0.kind == .bar }) { return bar.id }
        if let dot = design.root.flattened.first(where: { $0.kind == .dot }) { return dot.id }
        if let val = design.root.flattened.first(where: { $0.kind == .text && !$0.referencedVariables.isEmpty }) { return val.id }
        return design.root.id
    }

    private func syncThresholdState() {
        guard let rule = model.design.rules.first(where: { $0.name == Self.thresholdRuleName }) else { return }
        if rule.branches.count >= 2,
           let high = Double(rule.branches[0].conditions.first?.operand ?? ""),
           let mid = Double(rule.branches[1].conditions.first?.operand ?? "") {
            thresholdAlert = high
            thresholdWarn = mid
        }
    }

    private func toggleThresholdRule(_ enabled: Bool, variableID: String) {
        if enabled {
            applyThresholdRule(variableID: variableID)
        } else {
            model.edit { $0.rules.removeAll { $0.name == Self.thresholdRuleName } }
        }
    }

    private func applyThresholdRule(variableID: String) {
        model.edit { design in
            let target = primaryRuleTarget(in: design)
            let rule = SpriteRule(
                name: Self.thresholdRuleName,
                branches: [
                    RuleBranch(conditions: [RuleCondition(variable: variableID, comparison: .atLeast, operand: "\(Int(thresholdAlert))")],
                               actions: [RuleAction(kind: .color, target: target, value: "red")]),
                    RuleBranch(conditions: [RuleCondition(variable: variableID, comparison: .atLeast, operand: "\(Int(thresholdWarn))")],
                               actions: [RuleAction(kind: .color, target: target, value: "orange")])
                ],
                otherwise: [RuleAction(kind: .color, target: target, value: "green")]
            )
            if let idx = design.rules.firstIndex(where: { $0.name == Self.thresholdRuleName }) {
                design.rules[idx] = rule
            } else {
                design.rules.append(rule)
            }
        }
    }

    private func applyMemoryPressureRule() {
        model.edit { design in
            let target = design.root.flattened.first(where: { $0.name == "Label" })?.id ?? primaryRuleTarget(in: design)
            let pressureID: String
            if let existing = design.variables.first(where: { $0.readingID == "memory.pressure" }) {
                pressureID = existing.id
            } else {
                pressureID = design.freshVariableID("pressure")
                design.variables.append(SpriteVariable(id: pressureID, name: "Memory pressure", source: .reading(metric: "memory.pressure")))
            }
            design.rules.removeAll { $0.name == "Memory pressure" || $0.name == Self.thresholdRuleName }
            design.rules.append(SpriteRule(
                name: "Memory pressure",
                branches: [
                    RuleBranch(conditions: [RuleCondition(variable: pressureID, comparison: .equals, operand: "Critical")],
                               actions: [RuleAction(kind: .color, target: target, value: "red")]),
                    RuleBranch(conditions: [RuleCondition(variable: pressureID, comparison: .equals, operand: "Warning")],
                               actions: [RuleAction(kind: .color, target: target, value: "yellow")]),
                    RuleBranch(conditions: [RuleCondition(variable: pressureID, comparison: .equals, operand: "Normal")],
                               actions: [RuleAction(kind: .color, target: target, value: "green")])
                ]
            ))
        }
    }

    private func applyAIPaceRule(variableID: String) {
        model.edit { design in
            let target = design.root.flattened.first(where: { $0.name == "%" })?.id ?? primaryRuleTarget(in: design)
            design.rules.removeAll { $0.name == "AI usage pace" || $0.name == Self.thresholdRuleName }
            design.rules.append(SpriteRule(
                name: "AI usage pace",
                branches: [
                    RuleBranch(conditions: [RuleCondition(variable: variableID, aspect: .pace, comparison: .equals, operand: "over")],
                               actions: [RuleAction(kind: .color, target: target, value: "red")]),
                    RuleBranch(conditions: [RuleCondition(variable: variableID, aspect: .pace, comparison: .equals, operand: "ahead")],
                               actions: [RuleAction(kind: .color, target: target, value: "yellow")]),
                    RuleBranch(conditions: [RuleCondition(variable: variableID, aspect: .pace, comparison: .equals, operand: "on track")],
                               actions: [RuleAction(kind: .color, target: target, value: "green")])
                ],
                otherwise: [RuleAction(kind: .color, target: target, value: "gray")]
            ))
        }
    }
}

/// Inline reading picker sheet opened directly from the Design tab's Data & Formatting card.
private struct InlineReadingPickerSheet: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var open: Set<MetricGroup> = [.cpu, .memory]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Add a System Reading").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 4) {
                TextField("Search readings", text: $search).textFieldStyle(.roundedBorder)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            Text("Adds the reading to this sprite and displays it in your current layout.")
                .font(.caption).foregroundStyle(.secondary)
            ReadingGroupList(store: store, search: search, expanded: $open) { metric in
                let used = model.design.variables.contains { $0.readingID == metric.id }
                Button {
                    model.addReading(metric)
                } label: {
                    Image(systemName: used ? "checkmark.circle.fill" : "plus.circle")
                }
                .buttonStyle(.borderless)
                .help(used ? "Already shown · add again" : "Add this reading")
            }
            .padding(.horizontal, -16)
        }
        .padding(18)
        .frame(width: 520, height: 540)
    }
}
