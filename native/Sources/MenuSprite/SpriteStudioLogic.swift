import SwiftUI
import SystemMonitoring

/// The right half of the studio: the values the sprite shows or compares, and the rules that
/// restyle it while they hold.
struct StudioLogicPane: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    @State private var pickingReading = false
    @State private var expandedVariableID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                StudioSection(title: "Values", subtitle: "what the sprite knows") {
                    Menu {
                        Button("A reading from this Mac…") { pickingReading = true }
                        Button("The output of a command") {
                            expandedVariableID = model.addVariable(
                                SpriteVariable(id: "command", name: "Command", source: .command(CommandSource(command: "date +%H:%M")),
                                               format: ValueFormat()))
                        }
                        Button("Fixed text") {
                            expandedVariableID = model.addVariable(SpriteVariable(id: "text", name: "Text", source: .constant(text: "Hello")))
                        }
                    } label: { Label("Add value", systemImage: "plus") }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityIdentifier("add-value")
                } content: {
                    if model.design.variables.isEmpty {
                        Text("A value is a reading (CPU, battery, Claude usage…), a command's output, or fixed text. Texts show values; rules compare them.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.design.variables) { variable in
                        VariableCard(model: model, store: store, variableID: variable.id,
                                     initiallyOpen: expandedVariableID == variable.id)
                    }
                }
                StudioSection(title: "Rules", subtitle: "if this, then change that") {
                    Menu {
                        Button("Colour a piece when a value is high") { addThresholdRule() }
                        Button("Hide a piece while a value is unavailable") { addHideRule() }
                        Button("Empty rule") { addRule(SpriteRule(name: "New rule", branches: [RuleBranch(conditions: [firstCondition()], actions: [])])) }
                    } label: { Label("Add rule", systemImage: "plus") }
                        .menuStyle(.borderlessButton).fixedSize().disabled(model.design.variables.isEmpty)
                        .help(model.design.variables.isEmpty ? "Add a value first to create a rule" : "Add a rule")
                        .accessibilityIdentifier("add-rule")
                } content: {
                    if model.design.rules.isEmpty {
                        Text("Rules run top to bottom whenever the values change; a later rule wins. Each one is If → Otherwise if → Otherwise, like Shortcuts.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    let active = SpriteRules.chosenBranches(model.design, values: store.designValues(model.design))
                    ForEach(Array(model.design.rules.enumerated()), id: \.element.id) { index, rule in
                        RuleCard(model: model, store: store, ruleID: rule.id, active: active[rule.id] ?? nil,
                                 canMoveUp: index > 0, canMoveDown: index < model.design.rules.count - 1)
                    }
                }
            }
            .padding(16)
        }
        .controlSize(.small)
        .sheet(isPresented: $pickingReading) { ReadingPicker(model: model, store: store) }
    }

    private func firstCondition() -> RuleCondition {
        RuleCondition(variable: model.design.variables.first?.id ?? "", comparison: .above, operand: "80")
    }
    /// The piece a new rule should change: the selection, else the first text showing a value.
    private func defaultTarget() -> String {
        if let selection = model.selection, selection != model.design.root.id { return selection }
        return model.design.root.flattened.first { !$0.referencedVariables.isEmpty }?.id ?? model.design.root.id
    }
    private func addRule(_ rule: SpriteRule) { model.edit { $0.rules.append(rule) } }
    private func addThresholdRule() {
        let target = defaultTarget()
        let variable = model.design.node(target)?.referencedVariables.first ?? model.design.variables.first?.id ?? ""
        addRule(SpriteRule(name: "Warn when high", branches: [
            RuleBranch(conditions: [RuleCondition(variable: variable, comparison: .above, operand: "85")],
                       actions: [RuleAction(kind: .color, target: target, value: "FF453A")]),
            RuleBranch(conditions: [RuleCondition(variable: variable, comparison: .above, operand: "60")],
                       actions: [RuleAction(kind: .color, target: target, value: "FFD60A")])
        ]))
    }
    private func addHideRule() {
        let target = defaultTarget()
        let variable = model.design.node(target)?.referencedVariables.first ?? model.design.variables.first?.id ?? ""
        addRule(SpriteRule(name: "Hide while unavailable", branches: [
            RuleBranch(conditions: [RuleCondition(variable: variable, comparison: .isMissing)],
                       actions: [RuleAction(kind: .hide, target: target)])
        ]))
    }
}

// MARK: - Values

enum CommandIntervalFormat {
    static func choices(including current: Double) -> [Double] {
        Array(Set(CommandSource.intervals + [CommandSource.longestInterval, current])).sorted()
    }
    static func label(_ seconds: Double) -> String {
        if seconds >= 86400, Int(seconds) % 86400 == 0 {
            let days = Int(seconds / 86400)
            return days == 1 ? "1 day" : "\(days) days"
        }
        if seconds >= 3600, Int(seconds) % 3600 == 0 { return "\(Int(seconds / 3600)) h" }
        if seconds >= 60, Int(seconds) % 60 == 0 { return "\(Int(seconds / 60)) min" }
        return "\(Int(seconds)) s"
    }
}

private struct VariableCard: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let variableID: String
    var initiallyOpen = false
    @State private var open = false

    var body: some View {
        if let variable = model.design.variable(variableID) {
            let live = store.designValues(model.design).formatted(variable)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: icon(variable)).frame(width: 18).foregroundStyle(Color.accentColor)
                    TextField("Name", text: model.variable(variableID, \.name, fallback: "", coalesce: true))
                        .textFieldStyle(.plain).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    Text(live).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .help("Its value right now")
                    Button { open.toggle() } label: { Image(systemName: open ? "chevron.up" : "chevron.down") }
                        .buttonStyle(.borderless).help(open ? "Hide settings" : "Show settings")
                    Menu {
                        if let node = model.selectedNode, node.kind == .text {
                            Button("Insert into the selected text") { model.edit { $0.root.update(node.id) { $0.segments.append(.value(variableID)) } } }
                        }
                        Button("Show it as a new text") { model.addValueText(variableID) }
                        Divider()
                        Button("Delete value", role: .destructive) { model.edit { design in design.variables.removeAll { $0.id == variableID }; design.prune() } }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                HStack(spacing: 6) {
                    Text("{\(variable.id)}").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
                        .help("Write {\(variable.id)} in text templates to show this value")
                    Text(summary(variable)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if open || (variable.command != nil && variable.command?.command.isEmpty == true) { details(variable) }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
            .onAppear { if initiallyOpen { open = true } }
            .onChange(of: initiallyOpen) { _, newlyAdded in if newlyAdded { open = true } }
        }
    }

    private func icon(_ variable: SpriteVariable) -> String {
        switch variable.source { case .reading: "gauge.with.dots.needle.50percent"; case .command: "terminal"; case .constant: "textformat" }
    }
    private func summary(_ variable: SpriteVariable) -> String {
        switch variable.source {
        case .reading(let id): "Reading · \(store.metric(id).name)"
        case .command(let command): "Command · every \(CommandIntervalFormat.label(command.interval))" + (command.background ? " · background" : "")
        case .constant: "Fixed text"
        }
    }

    private static func hasUnit(_ unit: MetricUnit) -> Bool {
        unit != .text && unit != .seconds && unit != .count
    }
    private static func decimalRange(for unit: MetricUnit) -> ClosedRange<Int>? {
        switch unit {
        case .percent, .celsius, .watts, .perSecond, .dollars: 0...2
        case .bytes, .bytesPerSecond: 1...2
        case .text, .seconds, .count, .rpm, .dBm, .megabitsPerSecond, .volts, .amps: nil
        }
    }

    @ViewBuilder private func details(_ variable: SpriteVariable) -> some View {
        switch variable.source {
        case .reading(let id):
            let metric = store.metric(id)
            if Self.hasUnit(metric.unit) {
                Toggle("Show the unit (%, W, °C…)", isOn: model.variable(variableID, \.format.showUnit, fallback: true))
            }
            if let range = Self.decimalRange(for: metric.unit) {
                let current = max(range.lowerBound, min(range.upperBound, variable.format.decimals))
                Stepper("Decimals: \(current)", value: Binding(
                    get: { current },
                    set: { value in model.edit { design in
                        if let i = design.variables.firstIndex(where: { $0.id == variableID }) { design.variables[i].format.decimals = value }
                    } }), in: range)
            }
            if metric.unit == .seconds && metric.id != "system.uptime" {
                Toggle("Show as end time (e.g. Thu 16:30)", isOn: model.variable(variableID, \.format.clock, fallback: false))
            }
            if metric.unit == .celsius { Toggle("Fahrenheit", isOn: model.variable(variableID, \.format.fahrenheit, fallback: false)) }
            if metric.group == .network && metric.unit == .bytesPerSecond {
                Toggle("Bits per second", isOn: model.variable(variableID, \.format.bits, fallback: false))
            }
            Text(metric.detail).font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        case .command(let command):
            CommandEditor(model: model, store: store, variableID: variableID, command: command, format: variable.format)
        case .constant(let text):
            TextField("Text", text: Binding(get: { text }, set: { value in
                model.edit(coalesce: true) { design in
                    if let index = design.variables.firstIndex(where: { $0.id == variableID }) { design.variables[index].source = .constant(text: value) }
                }
            })).textFieldStyle(.roundedBorder)
        }
    }
}

/// A command variable: the shell line, how to read its output, how often, and its last run.
private struct CommandEditor: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let variableID: String
    let command: CommandSource
    let format: ValueFormat

    private func update(coalesce: Bool = false, _ body: @escaping (inout CommandSource) -> Void) {
        model.edit(coalesce: coalesce) { design in
            guard let index = design.variables.firstIndex(where: { $0.id == variableID }), var source = design.variables[index].command else { return }
            body(&source)
            design.variables[index].source = .command(source)
        }
    }

    var body: some View {
        let result = store.commands.results[command.normalized]
        let running = store.commands.running.contains(command.normalized)
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: Binding(get: { command.command }, set: { value in update(coalesce: true) { $0.command = value } }))
                .font(.system(size: 12, design: .monospaced)).frame(height: 58)
                .scrollContentBackground(.hidden).padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
            Text("Runs with /bin/zsh (without your shell profile; Homebrew is on the path) while this sprite is running.")
                .font(.caption2).foregroundStyle(.tertiary)
            HStack {
                Picker("Read as", selection: Binding(get: { command.output }, set: { value in update { $0.output = value } })) {
                    ForEach(CommandOutput.allCases, id: \.self) { Text($0.title).tag($0) }
                }.frame(width: 170)
                if command.output == .json {
                    TextField("path, e.g. data.count", text: Binding(get: { command.path }, set: { value in update(coalesce: true) { $0.path = value } }))
                        .textFieldStyle(.roundedBorder)
                }
            }
            HStack {
                Picker("Every", selection: Binding(get: { command.interval }, set: { value in update { $0.interval = value } })) {
                    ForEach(CommandIntervalFormat.choices(including: command.interval), id: \.self) { Text(CommandIntervalFormat.label($0)).tag($0) }
                }.frame(width: 130)
                Stepper("Stop after \(Int(command.timeout)) s", value: Binding(get: { command.timeout }, set: { value in update { $0.timeout = value } }), in: 1...60)
            }
            Toggle("Run in background (even when board is closed)", isOn: Binding(get: { command.background }, set: { value in update { $0.background = value } }))
                .help("Keep running while the sprite is enabled so board-only charts collect history")
            HStack {
                TextField("After the value, e.g. GB", text: model.variable(variableID, \.format.suffix, fallback: "", coalesce: true))
                    .textFieldStyle(.roundedBorder).frame(width: 150)
                if command.output != .text && !format.clock {
                    Stepper("Decimals: \(format.decimals)", value: model.variable(variableID, \.format.decimals, fallback: 0), in: 0...3)
                }
            }
            if command.output != .text {
                Toggle("Format seconds as end time (e.g. 16:30)", isOn: model.variable(variableID, \.format.clock, fallback: false))
            }
            HStack(alignment: .top) {
                Button { Task { await store.commands.run(command) } } label: {
                    Label(running ? "Running…" : "Run now", systemImage: "play.fill")
                }.disabled(running || command.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let result {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.problem ?? "Read “\(result.text ?? result.number.map { String($0) } ?? "")”")
                            .font(.caption).foregroundStyle(result.problem == nil ? Color.green : Color.orange)
                        Text("\(String(format: "%.2f", result.elapsed)) s · \(result.finishedAt.formatted(date: .omitted, time: .standard))\(result.status.map { " · exit \($0)" } ?? "")")
                            .font(.caption2).foregroundStyle(.secondary)
                        let shown = (result.output.isEmpty ? result.errorOutput : result.output).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !shown.isEmpty {
                            Text(String(shown.prefix(300))).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                .lineLimit(4).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }
}

/// Choose a reading from the catalog to add as a value.
private struct ReadingPicker: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var open: Set<MetricGroup> = [.cpu, .memory]

    private var hint: String {
        if model.showingBoard {
            if let block = model.selectedBlock, [.value, .chart, .gauge, .toggle, .stats].contains(block.kind) {
                return "It is added to Values and connected to the selected \(block.kind.title.lowercased()) block."
            }
            return "It is added to this sprite's values so board blocks and rules can use it."
        }
        switch model.selectedNode?.kind {
        case .text: return "It is added to the end of the selected text."
        case .bar: return "It is connected to the selected level bar."
        case .battery: return "It is connected to the selected battery."
        default: return "It is added as a new text beside the selection."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Add a reading").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 4) {
                TextField("Search readings", text: $search).textFieldStyle(.roundedBorder)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
                }
            }
            Text(hint).font(.caption).foregroundStyle(.secondary)
            ReadingGroupList(store: store, search: search, expanded: $open) { metric in
                let used = model.design.variables.contains { $0.readingID == metric.id }
                Button { model.addReading(metric) } label: { Image(systemName: used ? "checkmark.circle.fill" : "plus.circle") }
                    .buttonStyle(.borderless).help(used ? "Already a value · add it again" : "Add this reading")
            }
            .padding(.horizontal, -16)
        }
        .padding(18).frame(width: 520, height: 560)
    }
}

// MARK: - Rules

private struct RuleCard: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let ruleID: String
    /// The branch holding now: an index, nil for "otherwise", absent when the rule is off.
    let active: Int?
    var canMoveUp = true
    var canMoveDown = true

    private var rule: SpriteRule? { model.design.rules.first { $0.id == ruleID } }
    private func update(coalesce: Bool = false, _ body: @escaping (inout SpriteRule) -> Void) {
        model.edit(coalesce: coalesce) { design in
            if let index = design.rules.firstIndex(where: { $0.id == ruleID }) { body(&design.rules[index]) }
        }
    }

    var body: some View {
        if let rule {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Toggle("", isOn: model.rule(ruleID, \.enabled, fallback: true)).toggleStyle(.switch).labelsHidden().controlSize(.mini)
                    TextField("Rule name", text: model.rule(ruleID, \.name, fallback: "", coalesce: true))
                        .textFieldStyle(.plain).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Menu {
                        Button("Move up") { model.edit { d in if let i = d.rules.firstIndex(where: { $0.id == ruleID }), i > 0 { d.rules.swapAt(i, i - 1) } } }.disabled(!canMoveUp)
                        Button("Move down") { model.edit { d in if let i = d.rules.firstIndex(where: { $0.id == ruleID }), i < d.rules.count - 1 { d.rules.swapAt(i, i + 1) } } }.disabled(!canMoveDown)
                        Button("Duplicate") { model.edit { d in if let i = d.rules.firstIndex(where: { $0.id == ruleID }) {
                            var copy = d.rules[i]; copy.id = DesignNode.newID(); copy.name += " copy"; d.rules.insert(copy, at: i + 1) } } }
                        Divider()
                        Button("Delete rule", role: .destructive) { model.edit { $0.rules.removeAll { $0.id == ruleID } } }
                    } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                ForEach(Array(rule.branches.enumerated()), id: \.element.id) { index, branch in
                    BranchView(model: model, store: store, ruleID: ruleID, branchID: branch.id,
                               title: index == 0 ? "If" : "Otherwise if", isActive: rule.enabled && active == index)
                }
                OtherwiseView(model: model, ruleID: ruleID, isActive: rule.enabled && active == nil && !rule.otherwise.isEmpty)
                HStack {
                    Button { update { $0.branches.append(RuleBranch(conditions: [RuleCondition(variable: $0.branches.last?.conditions.first?.variable ?? model.design.variables.first?.id ?? "")], actions: [])) } }
                        label: { Label("Otherwise if", systemImage: "plus") }
                    if rule.otherwise.isEmpty {
                        Button { update { $0.otherwise = [RuleAction(kind: .color, target: $0.branches.first?.actions.first?.target ?? model.design.root.id, value: "auto")] } }
                            label: { Label("Otherwise", systemImage: "plus") }
                    }
                }.buttonStyle(.borderless).font(.caption)
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
            .opacity(rule.enabled ? 1 : 0.6)
        }
    }
}

/// "If" / "Otherwise if": the conditions, then what to change while they hold.
private struct BranchView: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let ruleID: String
    let branchID: String
    let title: String
    let isActive: Bool

    private var branch: RuleBranch? { model.design.rules.first { $0.id == ruleID }?.branches.first { $0.id == branchID } }
    private func update(coalesce: Bool = false, _ body: @escaping (inout RuleBranch) -> Void) {
        model.edit(coalesce: coalesce) { design in
            guard let r = design.rules.firstIndex(where: { $0.id == ruleID }),
                  let b = design.rules[r].branches.firstIndex(where: { $0.id == branchID }) else { return }
            body(&design.rules[r].branches[b])
        }
    }

    var body: some View {
        if let branch {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(Color.accentColor)
                    if branch.conditions.count > 1 {
                        Picker("", selection: Binding(get: { branch.match }, set: { value in update { $0.match = value } })) {
                            Text("all of these").tag(RuleMatch.all); Text("any of these").tag(RuleMatch.any)
                        }.labelsHidden().fixedSize()
                    }
                    Spacer()
                    if isActive { Label("true now", systemImage: "circle.fill").font(.caption2).foregroundStyle(.green).labelStyle(.titleAndIcon) }
                    if title != "If" {
                        Button { model.edit { d in if let r = d.rules.firstIndex(where: { $0.id == ruleID }) { d.rules[r].branches.removeAll { $0.id == branchID } } } }
                            label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove this branch")
                    }
                }
                ForEach(branch.conditions) { condition in
                    ConditionRow(model: model, store: store, condition: condition,
                                 set: { value in update(coalesce: true) { b in if let i = b.conditions.firstIndex(where: { $0.id == condition.id }) { b.conditions[i] = value } } },
                                 remove: branch.conditions.count > 1 ? { update { $0.conditions.removeAll { $0.id == condition.id } } } : nil)
                }
                Button { update { $0.conditions.append(RuleCondition(variable: $0.conditions.last?.variable ?? model.design.variables.first?.id ?? "")) } }
                    label: { Label("and…", systemImage: "plus") }.buttonStyle(.borderless).font(.caption)
                ActionList(model: model, actions: branch.actions) { value in update(coalesce: true) { $0.actions = value } }
            }
            .padding(9)
            .background(isActive ? Color.green.opacity(0.07) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct OtherwiseView: View {
    @ObservedObject var model: StudioModel
    let ruleID: String
    let isActive: Bool
    var body: some View {
        if let rule = model.design.rules.first(where: { $0.id == ruleID }), !rule.otherwise.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Otherwise").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.accentColor)
                    Spacer()
                    if isActive { Label("true now", systemImage: "circle.fill").font(.caption2).foregroundStyle(.green) }
                    Button { model.edit { d in if let r = d.rules.firstIndex(where: { $0.id == ruleID }) { d.rules[r].otherwise = [] } } }
                        label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove Otherwise")
                }
                ActionList(model: model, actions: rule.otherwise) { value in
                    model.edit(coalesce: true) { d in if let r = d.rules.firstIndex(where: { $0.id == ruleID }) { d.rules[r].otherwise = value } }
                }
            }
            .padding(9)
            .background(isActive ? Color.green.opacity(0.07) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// [value] [value/pace] [is above] [80]
private struct ConditionRow: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var store: MonitoringStore
    let condition: RuleCondition
    let set: (RuleCondition) -> Void
    let remove: (() -> Void)?

    private static let paceValues = ["on track", "ahead", "over"]
    private static let pressureValues = ["Normal", "Warning", "Critical"]

    private func supportsPace(_ variable: SpriteVariable?) -> Bool {
        guard let id = variable?.readingID else { return false }
        let metric = store.metric(id)
        return metric.group == .ai && metric.unit == .percent && id != "ai.claude.claudeCodeShare"
    }
    private func isTextOnly(_ variable: SpriteVariable?) -> Bool {
        guard let id = variable?.readingID else { return false }
        return store.metric(id).unit == .text
    }

    var body: some View {
        let variable = model.design.variable(condition.variable)
        let hasPace = supportsPace(variable)
        let textOnly = condition.aspect == .pace || isTextOnly(variable)
        let comparisons = RuleComparison.allCases.filter { !textOnly || !$0.isNumeric || $0 == condition.comparison }
        FlowLayout(spacing: 5) {
            Picker("", selection: Binding(get: { condition.variable }, set: { nextID in
                var c = condition; c.variable = nextID
                let nextVar = model.design.variable(nextID)
                if !supportsPace(nextVar) && c.aspect == .pace { c.aspect = .value }
                if nextVar?.readingID == "memory.pressure" {
                    if c.comparison.isNumeric { c.comparison = .equals }
                    if !Self.pressureValues.contains(c.operand) { c.operand = "Warning" }
                } else if isTextOnly(nextVar) && c.comparison.isNumeric {
                    c.comparison = .equals
                }
                set(c)
            })) {
                if !model.design.variables.contains(where: { $0.id == condition.variable }) && !condition.variable.isEmpty {
                    Text(condition.variable).tag(condition.variable)
                }
                ForEach(model.design.variables) { Text($0.name).tag($0.id) }
            }.labelsHidden().fixedSize()
            if hasPace || condition.aspect != .value {
                Picker("", selection: Binding(get: { condition.aspect }, set: { nextAspect in
                    var c = condition; c.aspect = nextAspect
                    if nextAspect == .pace {
                        if c.comparison.isNumeric { c.comparison = .equals }
                        if !Self.paceValues.contains(c.operand) { c.operand = "over" }
                    }
                    set(c)
                })) {
                    Text("value").tag(VariableAspect.value); Text("pace").tag(VariableAspect.pace)
                }.labelsHidden().fixedSize()
            }
            Picker("", selection: Binding(get: { condition.comparison }, set: { var c = condition; c.comparison = $0; set(c) })) {
                ForEach(comparisons, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().fixedSize()
            if condition.comparison.needsOperand {
                if condition.aspect == .pace && (condition.comparison == .equals || condition.comparison == .notEquals) {
                    Picker("", selection: Binding(get: { condition.operand }, set: { var c = condition; c.operand = $0; set(c) })) {
                        if !Self.paceValues.contains(condition.operand) { Text(condition.operand.isEmpty ? "Choose…" : condition.operand).tag(condition.operand) }
                        Text("on track").tag("on track"); Text("ahead").tag("ahead"); Text("over").tag("over")
                    }.labelsHidden().fixedSize()
                } else if variable?.readingID == "memory.pressure" && (condition.comparison == .equals || condition.comparison == .notEquals) {
                    Picker("", selection: Binding(get: { condition.operand }, set: { var c = condition; c.operand = $0; set(c) })) {
                        if !Self.pressureValues.contains(condition.operand) { Text(condition.operand.isEmpty ? "Choose…" : condition.operand).tag(condition.operand) }
                        Text("Normal").tag("Normal"); Text("Warning").tag("Warning"); Text("Critical").tag("Critical")
                    }.labelsHidden().fixedSize()
                } else {
                    TextField(condition.comparison.isNumeric ? "80" : "text", text: Binding(get: { condition.operand }, set: { var c = condition; c.operand = $0; set(c) }))
                        .textFieldStyle(.roundedBorder).frame(width: 70)
                }
            }
            if let remove {
                Button(action: remove) { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove condition")
            }
        }
    }
}

/// → [Colour] [piece] [swatches]
private struct ActionList: View {
    @ObservedObject var model: StudioModel
    let actions: [RuleAction]
    let set: ([RuleAction]) -> Void

    private func allowsRoot(for kind: RuleActionKind) -> Bool { kind == .color || kind == .opacity }
    private func defaultTarget(for kind: RuleActionKind, current: String) -> String {
        if current == model.design.root.id && !allowsRoot(for: kind) {
            let children = model.design.root.flattened.filter { $0.id != model.design.root.id }
            switch kind {
            case .symbol: return children.first { $0.kind == .icon }?.id ?? children.first?.id ?? current
            case .text: return children.first { $0.kind == .text }?.id ?? children.first?.id ?? current
            default: return children.first?.id ?? current
            }
        }
        return current
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                let faceTargets = model.design.root.flattened.filter {
                    $0.id != model.design.root.id || allowsRoot(for: action.kind) || $0.id == action.target
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
                        Picker("", selection: Binding(get: { action.kind }, set: { kind in
                            var next = actions
                            next[index].kind = kind
                            let target = defaultTarget(for: kind, current: next[index].target)
                            next[index].target = target
                            next[index].value = switch kind {
                            case .color: "FF453A"; case .symbol: "exclamationmark.triangle.fill"; case .opacity: "0.4"
                            case .text:
                                (model.design.node(target).map { TextTemplate.string($0.segments) }
                                    ?? model.design.board?.root.find(target).map { TextTemplate.string($0.segments) }) ?? ""
                            case .hide, .show: ""
                            }
                            set(next)
                        })) { ForEach(RuleActionKind.allCases, id: \.self) { Text($0.title).tag($0) } }
                            .labelsHidden().fixedSize()
                        Picker("", selection: Binding(get: { action.target }, set: { var next = actions; next[index].target = $0; set(next) })) {
                            Section("Menu bar") {
                                ForEach(faceTargets) { node in
                                    Text(node.id == model.design.root.id ? "Whole sprite" : model.design.title(of: node)).tag(node.id)
                                }
                            }
                            if let board = model.design.board {
                                Section("Board") {
                                    ForEach(board.root.flattened.filter { $0.id != board.root.id }) { block in
                                        Text(model.design.title(of: block)).tag(block.id)
                                    }
                                }
                            }
                        }
                        .labelsHidden().frame(maxWidth: 190)
                        .onHover { model.highlighted = $0 ? action.target : (model.highlighted == action.target ? nil : model.highlighted) }
                        Spacer(minLength: 0)
                        Button { var next = actions; next.remove(at: index); set(next) } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove action")
                    }
                    switch action.kind {
                    case .color:
                        ColorChoice(value: Binding(get: { action.value }, set: { var next = actions; next[index].value = $0; set(next) }), allowInherit: false)
                            .padding(.leading, 20)
                    case .symbol:
                        SymbolField(placeholder: "SF Symbol name",
                                    symbol: Binding(get: { action.value }, set: { var next = actions; next[index].value = $0; set(next) }),
                                    allowEmpty: false)
                            .padding(.leading, 20)
                    case .text:
                        TextField("New text, values as {key}", text: Binding(get: { action.value }, set: { var next = actions; next[index].value = $0; set(next) }))
                            .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced)).padding(.leading, 20)
                    case .opacity:
                        let level = Double(action.value) ?? 0.4
                        HStack {
                            Slider(value: Binding(get: { level }, set: { var next = actions; next[index].value = String(format: "%.2f", $0); set(next) }),
                                   in: 0.1...1).frame(maxWidth: 180)
                            Text("\(Int(round(level * 100)))%").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        }.padding(.leading, 20)
                    case .hide, .show: EmptyView()
                    }
                }
            }
            Button {
                let target = actions.last?.target ?? model.selection ?? model.design.root.flattened.first { !$0.referencedVariables.isEmpty }?.id ?? model.design.root.id
                set(actions + [RuleAction(kind: .color, target: target, value: "FF453A")])
            } label: { Label("then…", systemImage: "plus") }.buttonStyle(.borderless).font(.caption)
        }
    }
}
