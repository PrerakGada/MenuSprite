import AppKit
import SwiftUI
import SystemMonitoring

/// 30-second guided creator for building a crisp, custom menu-bar sprite from scratch —
/// visual blueprints with live Retina previews, inline reading/command configuration,
/// layout/typography presets, and smart color rules.
struct SpriteCreatorSheet: View {
    @ObservedObject var store: MonitoringStore
    let onCreated: (_ sprite: SpriteConfiguration, _ openInStudio: Bool) -> Void
    let onImportFile: () -> Void

    @Environment(\.dismiss) private var dismiss

    init(
        store: MonitoringStore,
        onCreated: @escaping (_ sprite: SpriteConfiguration, _ openInStudio: Bool) -> Void,
        onImportFile: @escaping () -> Void
    ) {
        self.store = store
        self.onCreated = onCreated
        self.onImportFile = onImportFile
    }

    enum Blueprint: String, CaseIterable, Identifiable {
        case metric, dualStack, gauge, iconBadge, script, aiOrImport

        var id: String { rawValue }

        var title: String {
            switch self {
            case .metric: "Metric Readout"
            case .dualStack: "Dual Stack"
            case .gauge: "Meter / Gauge"
            case .iconBadge: "Icon + Status Badge"
            case .script: "Custom Script"
            case .aiOrImport: "AI Agent / Import"
            }
        }

        var subtitle: String {
            switch self {
            case .metric: "A clean live reading with optional icon and label"
            case .dualStack: "Two compact readings stacked neatly in two rows"
            case .gauge: "Visual bar, segmented meter, or circular ring gauge"
            case .iconBadge: "Crisp icon with a live color-coded status dot"
            case .script: "Run any shell command or JSON API on a schedule"
            case .aiOrImport: "Import a .menusprite file or prompt Claude/Codex"
            }
        }

        var defaultSymbol: String {
            switch self {
            case .metric: "cpu"
            case .dualStack: "arrow.up.arrow.down"
            case .gauge: "gauge.with.dots.needle.50percent"
            case .iconBadge: "dot.radiowaves.left.and.right"
            case .script: "terminal"
            case .aiOrImport: "sparkles"
            }
        }
    }

    enum ColorPreset: String, CaseIterable, Identifiable {
        case adaptive, threshold, smart, fixed

        var id: String { rawValue }

        var title: String {
            switch self {
            case .adaptive: "Adaptive"
            case .threshold: "Threshold 60/85%"
            case .smart: "Smart Preset"
            case .fixed: "Fixed Color"
            }
        }

        var summary: String {
            switch self {
            case .adaptive: "Matches light and dark menu bar automatically"
            case .threshold: "Green normal, amber at 60+, red at 85+"
            case .smart: "Follows pressure, thermal heat, or AI usage pace"
            case .fixed: "Always tinted with one adaptive system color"
            }
        }
    }

    struct ScriptRecipe: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let label: String
        let command: String
        let output: CommandOutput
        let suffix: String
        let interval: Double
        let sample: String

        static let all: [ScriptRecipe] = [
            ScriptRecipe(id: "disk", title: "Disk %", symbol: "internaldrive", label: "DISK",
                         command: "df -P / | awk 'NR==2 {sub(\"%\",\"\",$5); print $5}'",
                         output: .number, suffix: "%", interval: 60, sample: "68"),
            ScriptRecipe(id: "utc", title: "UTC Time", symbol: "globe", label: "UTC",
                         command: "date -u +%H:%M",
                         output: .text, suffix: "", interval: 30, sample: "14:25"),
            ScriptRecipe(id: "load", title: "Load Avg", symbol: "waveform.path.ecg", label: "LOAD",
                         command: "sysctl -n vm.loadavg | awk '{print $2}'",
                         output: .number, suffix: "", interval: 10, sample: "2.4"),
            ScriptRecipe(id: "brew", title: "Brew Outdated", symbol: "mug", label: "BREW",
                         command: "brew outdated -q 2>/dev/null | wc -l | tr -d ' '",
                         output: .number, suffix: "", interval: 3600, sample: "3"),
            ScriptRecipe(id: "custom", title: "Custom", symbol: "terminal", label: "CMD",
                         command: "echo 'Ready'",
                         output: .text, suffix: "", interval: 60, sample: "Ready")
        ]
    }

    // Navigation
    @State private var step = 1
    @State private var selectedBlueprint: Blueprint = .metric

    // Configuration state
    @State private var spriteName = "CPU"
    @State private var symbol = "cpu"
    @State private var showIcon = true
    @State private var primaryMetricID = "cpu.usage"
    @State private var primaryLabel = "CPU"
    @State private var secondaryMetricID = "memory.usage"
    @State private var secondaryLabel = "RAM"
    @State private var showUnit = true
    @State private var decimals = 0

    // Layout & style
    @State private var quickLayout: SpriteQuickLayout = .stacked
    @State private var barStyle: BarStyle = .ring
    @State private var fontDesign: FontDesign = .rounded
    @State private var usePill = false
    @State private var colorPreset: ColorPreset = .adaptive
    @State private var fixedColor = "blue"

    // Script blueprint state
    @State private var selectedRecipeID = "disk"
    @State private var scriptCommand = ScriptRecipe.all[0].command
    @State private var scriptOutput: CommandOutput = ScriptRecipe.all[0].output
    @State private var scriptPath = ""
    @State private var scriptSuffix = ScriptRecipe.all[0].suffix
    @State private var scriptInterval: Double = ScriptRecipe.all[0].interval
    @State private var testingScript = false
    @State private var testResult: CommandResult?

    // Preview controls
    @State private var backdrop: StudioBackdrop = .dark
    @State private var simulation: ValueSimulation = .live
    @State private var copiedPrompt = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if step == 1 {
                blueprintStep
            } else if selectedBlueprint == .aiOrImport {
                aiOrImportStep
            } else {
                configureStep
            }
            Divider()
            footer
        }
        .frame(width: 720, height: 580)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: step == 1 ? "sparkles.rectangle.stack" : selectedBlueprint.defaultSymbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(step == 1 ? "New Sprite" : "Configure \(selectedBlueprint.title)")
                    .font(.system(size: 15, weight: .semibold))
                Text(step == 1
                     ? "Pick a starting blueprint — you can customize every detail next or anytime in Studio."
                     : "Fine-tune what it shows, its layout, and color rules with live Retina preview.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("Step \(step) of 2")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Step 1: Blueprints

    private var blueprintStep: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Blueprint.allCases) { blueprint in
                    blueprintCard(blueprint)
                }
            }
            .padding(18)
        }
    }

    private func blueprintCard(_ blueprint: Blueprint) -> some View {
        let selected = selectedBlueprint == blueprint
        return Button {
            selectBlueprint(blueprint)
            step = 2
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                // Live Retina preview strip
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(white: 0.11))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.08)))
                    if blueprint == .aiOrImport {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.badge.plus").font(.system(size: 14, weight: .medium))
                            Text(".menusprite / AI Agent").font(.system(size: 12, weight: .medium, design: .rounded))
                        }
                        .foregroundStyle(.white.opacity(0.9))
                    } else {
                        let sample = samplePreview(for: blueprint)
                        Image(nsImage: sample.image)
                            .interpolation(.high)
                    }
                }
                .frame(height: 54)

                HStack(spacing: 6) {
                    Image(systemName: blueprint.defaultSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(blueprint.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                Text(blueprint.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(selected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.09), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 2: Configure & Live Preview

    private var configureStep: some View {
        VStack(spacing: 0) {
            livePreviewBar
            Divider()
            ScrollView {
                HStack(alignment: .top, spacing: 16) {
                    // Left column: Identity + Data
                    VStack(alignment: .leading, spacing: 14) {
                        creatorCard("Identity") {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    TextField("Sprite name", text: $spriteName)
                                        .textFieldStyle(.roundedBorder)
                                    Toggle("Icon", isOn: $showIcon)
                                        .toggleStyle(.checkbox)
                                        .fixedSize()
                                }
                                if showIcon {
                                    SymbolField(placeholder: "SF Symbol", symbol: $symbol, allowEmpty: false)
                                }
                            }
                        }

                        if selectedBlueprint == .script {
                            scriptDataCard
                        } else {
                            metricDataCard
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Right column: Layout + Style + Color Rules
                    VStack(alignment: .leading, spacing: 14) {
                        layoutAndStyleCard
                        colorRuleCard
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
        }
        .controlSize(.small)
    }

    private var livePreviewBar: some View {
        let draft = buildSprite()
        let design = draft.design ?? SpriteDesign()
        let overrides = simulation.overrides(for: design, store: store)
        let values = previewDesignValues(for: design, overrides: overrides)
        let dark = backdrop != .light
        let zoomed = DesignRenderer.renderRetina(design, values: values, height: NSStatusBar.system.thickness, zoom: 2.5, dark: dark)
        let actual = DesignRenderer.renderRetina(design, values: values, height: NSStatusBar.system.thickness, zoom: 1, dark: dark)

        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                // Zoomed preview
                ZStack {
                    StudioBackdropFill(backdrop: backdrop, cornerRadius: 10)
                    Image(nsImage: zoomed.image).interpolation(.high)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 76)

                // Actual 1x preview
                VStack(spacing: 4) {
                    ZStack {
                        StudioBackdropFill(backdrop: backdrop, cornerRadius: 8)
                        Image(nsImage: actual.image).interpolation(.high)
                            .padding(.horizontal, 10)
                    }
                    .frame(minWidth: 110, maxWidth: 160)
                    .frame(height: 36)
                    Text("Actual 1×")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Picker("Backdrop", selection: $backdrop) {
                    ForEach(StudioBackdrop.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)

                Spacer()

                Text("Preview:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Simulation", selection: $simulation) {
                    ForEach(ValueSimulation.allCases) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
    }

    private var metricDataCard: some View {
        creatorCard(selectedBlueprint == .dualStack ? "Readings (2 Rows)" : "Data & Formatting") {
            VStack(alignment: .leading, spacing: 10) {
                metricRow(title: selectedBlueprint == .dualStack ? "Top row" : "Reading",
                          metricID: $primaryMetricID, label: $primaryLabel, syncName: selectedBlueprint != .dualStack)

                if selectedBlueprint == .dualStack {
                    Divider()
                    metricRow(title: "Bottom row", metricID: $secondaryMetricID, label: $secondaryLabel, syncName: false)
                }

                Divider()
                HStack(spacing: 12) {
                    Toggle("Show unit", isOn: $showUnit)
                    Spacer()
                    Text("Decimals").font(.caption).foregroundStyle(.secondary)
                    Picker("Decimals", selection: $decimals) {
                        Text("0").tag(0); Text("1").tag(1); Text("2").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 96)
                }
            }
        }
    }

    private func metricRow(title: String, metricID: Binding<String>, label: Binding<String>, syncName: Bool) -> some View {
        let current = store.metric(metricID.wrappedValue)
        let groups = Dictionary(grouping: store.catalog.filter { !$0.advanced }, by: \.group)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Menu {
                    ForEach(MetricGroup.allCases, id: \.self) { group in
                        if let metrics = groups[group], !metrics.isEmpty {
                            Menu(group.rawValue) {
                                ForEach(metrics, id: \.id) { metric in
                                    Button(metric.name) {
                                        metricID.wrappedValue = metric.id
                                        label.wrappedValue = metric.shortName
                                        if syncName {
                                            spriteName = metric.shortName.count >= 2 ? metric.shortName : metric.name
                                            symbol = metric.group.icon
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
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
                }
                .menuStyle(.borderlessButton)

                TextField("Label", text: label)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 78)
            }
        }
    }

    private var scriptDataCard: some View {
        creatorCard("Shell Command") {
            VStack(alignment: .leading, spacing: 8) {
                FlowLayout(spacing: 5) {
                    ForEach(ScriptRecipe.all) { recipe in
                        let active = selectedRecipeID == recipe.id
                        Button(recipe.title) {
                            selectedRecipeID = recipe.id
                            spriteName = recipe.title
                            symbol = recipe.symbol
                            primaryLabel = recipe.label
                            scriptCommand = recipe.command
                            scriptOutput = recipe.output
                            scriptSuffix = recipe.suffix
                            scriptInterval = recipe.interval
                            testResult = nil
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(active ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(active ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.06), in: Capsule())
                    }
                }

                TextEditor(text: $scriptCommand)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 58)
                    .scrollContentBackground(.hidden)
                    .padding(5)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))

                HStack(spacing: 8) {
                    Picker("Parse", selection: $scriptOutput) {
                        ForEach(CommandOutput.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 96)

                    TextField("Label", text: $primaryLabel)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 68)

                    TextField("Suffix", text: $scriptSuffix)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 52)

                    Spacer()

                    Button {
                        runScriptTest()
                    } label: {
                        Label(testingScript ? "Testing…" : "Test", systemImage: "play.fill")
                    }
                    .disabled(testingScript || scriptCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if scriptOutput == .json {
                    TextField("JSON path, e.g. data.count", text: $scriptPath)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 8) {
                    Text("Run every").font(.caption).foregroundStyle(.secondary)
                    Picker("Interval", selection: $scriptInterval) {
                        ForEach(CommandSource.intervals, id: \.self) { seconds in
                            Text(CommandIntervalFormat.label(seconds)).tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 96)
                    Spacer()
                    if let testResult {
                        if let problem = testResult.problem {
                            Text(problem).font(.caption).foregroundStyle(.orange).lineLimit(1)
                        } else {
                            let shown = testResult.text ?? testResult.number.map { String(format: "%g", $0) } ?? testResult.output
                            Text("→ \(shown)\(scriptSuffix)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.green)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private var layoutAndStyleCard: some View {
        creatorCard("Layout & Style") {
            VStack(alignment: .leading, spacing: 10) {
                if selectedBlueprint == .gauge {
                    InspectorField("Gauge Style") {
                        Picker("Gauge Style", selection: $barStyle) {
                            ForEach(BarStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                } else if selectedBlueprint != .dualStack && selectedBlueprint != .iconBadge {
                    InspectorField("Layout") {
                        Picker("Layout", selection: $quickLayout) {
                            ForEach([SpriteQuickLayout.stacked, .inline, .pill, .bar, .ring]) { layout in
                                Text(layout.title).tag(layout)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }

                InspectorField("Typography") {
                    Picker("Typography", selection: $fontDesign) {
                        ForEach(FontDesign.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if quickLayout != .pill {
                    Toggle("Subtle pill capsule background", isOn: $usePill)
                }
            }
        }
    }

    private var colorRuleCard: some View {
        creatorCard("Color Rules") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Color Rule", selection: $colorPreset) {
                    ForEach(ColorPreset.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(colorPreset.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if colorPreset == .fixed {
                    ColorChoice(value: $fixedColor, allowInherit: false)
                }
            }
        }
    }

    // MARK: - Step 2B: AI Agent / Import

    private var aiOrImportStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            creatorCard("Import a .menusprite File") {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Open a shared sprite, pack, or full menu-bar profile")
                            .font(.callout.weight(.medium))
                        Text("Every imported file is statically audited before any command ever runs.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Choose .menusprite File…") {
                        dismiss()
                        onImportFile()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }

            creatorCard("Build with an AI Agent (Claude Code, Codex, Cursor, Antigravity)") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Describe any sprite or interactive click board in plain English — MenuSprite's bundled `menusprite` CLI & MCP server lets your coding agent design, preview, and install it directly.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    let prompt = "Use the menusprite CLI/MCP (`menusprite guide`) to create a clean MenuSprite sprite for my menu bar showing <what I want>, with a useful click board and crisp rounded typography."
                    Text(prompt)
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1)))
                        .textSelection(.enabled)

                    HStack {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(prompt, forType: .string)
                            copiedPrompt = true
                        } label: {
                            Label(copiedPrompt ? "Copied Prompt" : "Copy Starter Prompt",
                                  systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
                        }
                        Spacer()
                        Text("Tip: You can also drop any .menusprite file directly onto the window.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
        }
        .padding(18)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            if step == 2 {
                Button {
                    step = 1
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)

            if step == 2 && selectedBlueprint != .aiOrImport {
                Button("Customize in Studio") {
                    let sprite = buildSprite()
                    dismiss()
                    onCreated(sprite, true)
                }
                Button("Add to Menu Bar") {
                    let sprite = buildSprite()
                    dismiss()
                    onCreated(sprite, false)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Card Chrome

    private func creatorCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
    }

    // MARK: - Blueprint Selection & Builder

    private func selectBlueprint(_ blueprint: Blueprint) {
        selectedBlueprint = blueprint
        testResult = nil
        switch blueprint {
        case .metric:
            spriteName = "CPU"
            symbol = "cpu"
            showIcon = true
            primaryMetricID = "cpu.usage"
            primaryLabel = "CPU"
            quickLayout = .stacked
            fontDesign = .rounded
            usePill = false
            colorPreset = .adaptive
        case .dualStack:
            spriteName = "Network"
            symbol = "arrow.up.arrow.down"
            showIcon = false
            primaryMetricID = "network.upload"
            primaryLabel = "UP"
            secondaryMetricID = "network.download"
            secondaryLabel = "DN"
            quickLayout = .twoRows
            fontDesign = .rounded
            usePill = false
            colorPreset = .adaptive
        case .gauge:
            spriteName = "CPU Meter"
            symbol = "cpu"
            showIcon = false
            primaryMetricID = "cpu.usage"
            primaryLabel = "CPU"
            barStyle = .ring
            quickLayout = .ring
            fontDesign = .rounded
            usePill = false
            colorPreset = .threshold
        case .iconBadge:
            spriteName = "Status"
            symbol = "memorychip"
            showIcon = true
            primaryMetricID = "memory.usage"
            primaryLabel = "RAM"
            quickLayout = .inline
            fontDesign = .rounded
            usePill = true
            colorPreset = .threshold
        case .script:
            let recipe = ScriptRecipe.all[0]
            selectedRecipeID = recipe.id
            spriteName = recipe.title
            symbol = recipe.symbol
            showIcon = true
            primaryLabel = recipe.label
            scriptCommand = recipe.command
            scriptOutput = recipe.output
            scriptSuffix = recipe.suffix
            scriptInterval = recipe.interval
            quickLayout = .pill
            fontDesign = .rounded
            usePill = true
            colorPreset = .adaptive
        case .aiOrImport:
            copiedPrompt = false
        }
    }

    private func runScriptTest() {
        testingScript = true
        let source = CommandSource(command: scriptCommand, interval: scriptInterval, output: scriptOutput, path: scriptPath).normalized
        Task {
            let result = await CommandVariableRunner.execute(source)
            testResult = result
            testingScript = false
        }
    }

    private func samplePreview(for blueprint: Blueprint) -> DesignRenderer.Output {
        let cpu = SpriteVariable(id: "cpu", name: "CPU", source: .reading(metric: "cpu.usage"))
        let up = SpriteVariable(id: "up", name: "UP", source: .reading(metric: "network.upload"))
        let down = SpriteVariable(id: "down", name: "DN", source: .reading(metric: "network.download"))
        let values = DesignValues(
            formatted: { variable in
                switch variable.id {
                case "cpu": "42%"
                case "up": "1.2 MB/s"
                case "down": "18 MB/s"
                case "disk": "68%"
                default: "42%"
                }
            },
            number: { variable in
                switch variable.id {
                case "cpu": 42
                case "disk": 68
                default: 42
                }
            }
        )

        let design: SpriteDesign
        switch blueprint {
        case .metric:
            var d = SpriteDesign(
                root: .row([DesignNode(kind: .icon, name: "Icon", symbol: "cpu"),
                            DesignNode.text([.value("cpu")], size: 12, name: "Value")], gap: 5),
                variables: [cpu]
            )
            d.root.style.fontDesign = .rounded
            d.convertLayout(to: .stacked)
            design = d
        case .dualStack:
            var d = SpriteDesign(
                root: .row([DesignNode.text([.value("up")], size: 11), DesignNode.text([.value("down")], size: 11)]),
                variables: [up, down]
            )
            d.root.style.fontDesign = .rounded
            d.convertLayout(to: .twoRows)
            design = d
        case .gauge:
            var ring = DesignNode.bar("cpu", style: .ring, size: 15, name: "Ring")
            ring.style.color = "34C759"
            var val = DesignNode.text([.value("cpu")], size: 11.5, name: "Value")
            val.style.weight = .semibold
            var root = DesignNode.row([ring, val], gap: 5)
            root.style.fontDesign = .rounded
            root.style.padding = 4
            design = SpriteDesign(root: root, variables: [cpu])
        case .iconBadge:
            var icon = DesignNode(kind: .icon, name: "Icon", symbol: "memorychip")
            icon.style.size = 13
            let dot = DesignNode.dot(size: 5, color: "30D158", name: "Dot")
            var val = DesignNode.text([.value("cpu")], size: 11.5, name: "Value")
            val.style.weight = .medium
            var root = DesignNode.row([icon, dot, val], gap: 5)
            root.style.background = "pill"
            root.style.padding = 6
            root.style.fontDesign = .rounded
            design = SpriteDesign(root: root, variables: [cpu])
        case .script:
            let cmd = SpriteVariable(id: "disk", name: "DISK", source: .constant(text: "68%"))
            var icon = DesignNode(kind: .icon, name: "Icon", symbol: "terminal")
            icon.style.size = 12
            var lbl = DesignNode.text([.literal("DISK")], size: 10, name: "Label")
            lbl.style.opacity = DesignOpticalDefaults.labelOpacity
            lbl.style.tabular = false
            var val = DesignNode.text([.value("disk")], size: 11.5, name: "Value")
            val.style.weight = .medium
            var root = DesignNode.row([icon, lbl, val], gap: 4)
            root.style.background = "pill"
            root.style.padding = 6
            root.style.fontDesign = .rounded
            design = SpriteDesign(root: root, variables: [cmd])
        case .aiOrImport:
            design = SpriteDesign()
        }
        return DesignRenderer.renderRetina(design, values: values, height: NSStatusBar.system.thickness, zoom: 1.8, dark: true)
    }

    private func previewDesignValues(for design: SpriteDesign, overrides: [String: ValueOverride]) -> DesignValues {
        var effectiveOverrides = overrides
        if selectedBlueprint == .script, simulation == .live, let firstVar = design.variables.first {
            if let result = testResult, result.available {
                effectiveOverrides[firstVar.id] = ValueOverride(text: result.text, number: result.number)
            } else {
                let sample = ScriptRecipe.all.first(where: { $0.id == selectedRecipeID })?.sample ?? "Ready"
                effectiveOverrides[firstVar.id] = ValueOverride(text: scriptOutput == .number ? nil : sample,
                                                                number: Double(sample))
            }
        }
        return store.designValues(design, overrides: effectiveOverrides)
    }

    private func buildSprite() -> SpriteConfiguration {
        var format = ValueFormat()
        format.showUnit = showUnit
        format.decimals = decimals

        var variables: [SpriteVariable] = []
        let primaryID: String
        var secondaryID: String?

        if selectedBlueprint == .script {
            primaryID = "cmd"
            var cmdFormat = format
            cmdFormat.suffix = scriptSuffix
            let source = CommandSource(command: scriptCommand.trimmingCharacters(in: .whitespacesAndNewlines),
                                       interval: scriptInterval, output: scriptOutput, path: scriptPath).normalized
            variables.append(SpriteVariable(id: primaryID, name: primaryLabel.isEmpty ? spriteName : primaryLabel,
                                            source: .command(source), format: cmdFormat))
        } else {
            let m1 = store.metric(primaryMetricID)
            primaryID = "v1"
            variables.append(SpriteVariable(id: primaryID, name: primaryLabel.isEmpty ? m1.shortName : primaryLabel,
                                            source: .reading(metric: m1.id), format: format))
            if selectedBlueprint == .dualStack {
                let m2 = store.metric(secondaryMetricID)
                secondaryID = "v2"
                variables.append(SpriteVariable(id: "v2", name: secondaryLabel.isEmpty ? m2.shortName : secondaryLabel,
                                                source: .reading(metric: m2.id), format: format))
            }
        }

        // Build base face tree tailored to blueprint
        var children: [DesignNode] = []
        if showIcon {
            var iconNode = DesignNode(kind: .icon, name: "Icon", symbol: symbol.isEmpty ? selectedBlueprint.defaultSymbol : symbol)
            iconNode.style.size = 13.5
            children.append(iconNode)
        }

        var ruleTargetID: String = ""
        switch selectedBlueprint {
        case .gauge:
            var gaugeNode = DesignNode.bar(primaryID, style: barStyle, name: "Gauge")
            if barStyle == .ring { gaugeNode.style.size = 15 }
            else if barStyle == .horizontal { gaugeNode.style.size = 28 }
            else if barStyle == .segmented { gaugeNode.style.size = 26 }
            else { gaugeNode.style.size = 8 }
            ruleTargetID = gaugeNode.id

            var valueNode = DesignNode.text([.value(primaryID)], size: 11.5, name: "Value")
            valueNode.style.weight = .medium
            if !primaryLabel.trimmingCharacters(in: .whitespaces).isEmpty {
                var lbl = DesignNode.text([.literal(primaryLabel)], size: 8, name: "Label")
                lbl.style.opacity = DesignOpticalDefaults.labelOpacity
                lbl.style.tabular = false
                lbl.style.weight = .medium
                lbl.style.shrinkToFit = true
                let col = DesignNode.column([lbl, valueNode], gap: 1, name: "Readout")
                children.append(contentsOf: [gaugeNode, col])
            } else {
                children.append(contentsOf: [gaugeNode, valueNode])
            }

        case .iconBadge:
            let dot = DesignNode.dot(size: 5.5, color: colorPreset == .fixed ? fixedColor : "green", name: "Status")
            ruleTargetID = dot.id
            children.append(dot)
            if !primaryLabel.trimmingCharacters(in: .whitespaces).isEmpty {
                var lbl = DesignNode.text([.literal(primaryLabel)], size: 10.5, name: "Label")
                lbl.style.opacity = DesignOpticalDefaults.labelOpacity
                lbl.style.tabular = false
                lbl.style.weight = .medium
                children.append(lbl)
            }
            var val = DesignNode.text([.value(primaryID)], size: 11.5, name: "Value")
            val.style.weight = .medium
            children.append(val)

        case .dualStack:
            func rowNode(_ label: String, _ id: String) -> DesignNode {
                var l = DesignNode.text([.literal(label)], size: 8, name: "Label")
                l.style.weight = .semibold; l.style.opacity = DesignOpticalDefaults.labelOpacity
                l.style.align = .leading; l.style.tabular = false
                var v = DesignNode.text([.value(id)], size: 11, name: "Value")
                v.style.align = .trailing
                var row = DesignNode.row([l, v], gap: 4, name: "Reading")
                row.style.justify = .spaceBetween
                return row
            }
            let r1 = rowNode(primaryLabel.isEmpty ? "1" : primaryLabel, primaryID)
            let r2 = rowNode(secondaryLabel.isEmpty ? "2" : secondaryLabel, secondaryID ?? primaryID)
            var col = DesignNode.column([r1, r2], gap: 2, name: "Pair")
            col.style.justify = .even
            ruleTargetID = r1.id
            children.append(col)

        case .metric, .script, .aiOrImport:
            var lbl = DesignNode.text([.literal(primaryLabel)], size: DesignOpticalDefaults.labelSize, name: "Label")
            lbl.style.opacity = DesignOpticalDefaults.labelOpacity
            lbl.style.tabular = false
            lbl.style.weight = .medium
            lbl.style.shrinkToFit = true
            var val = DesignNode.text([.value(primaryID)], size: DesignOpticalDefaults.valueSize, name: "Value")
            val.style.weight = .medium
            ruleTargetID = val.id
            if primaryLabel.trimmingCharacters(in: .whitespaces).isEmpty {
                children.append(val)
            } else {
                children.append(DesignNode.column([lbl, val], gap: 1.5, name: "Reading"))
            }
        }

        var root = DesignNode.row(children, gap: 5, name: "Sprite")
        root.style.color = colorPreset == .fixed ? fixedColor : "auto"
        root.style.fontDesign = fontDesign
        if usePill || quickLayout == .pill {
            root.style.background = "pill"
            root.style.padding = DesignOpticalDefaults.pillPadding
        } else {
            root.style.padding = 3
        }

        var design = SpriteDesign(root: root, variables: variables)

        // Apply quick layout conversion for metric/script blueprints when non-default chosen
        if selectedBlueprint == .metric || selectedBlueprint == .script {
            design.convertLayout(to: quickLayout)
            if usePill && quickLayout != .pill {
                design.root.style.background = "pill"
                design.root.style.padding = DesignOpticalDefaults.pillPadding
            }
            if let valueNode = design.root.flattened.first(where: { $0.name == "Value" || $0.kind == .bar }) {
                ruleTargetID = valueNode.id
            }
        }

        // Attach smart color rule preset
        let target = ruleTargetID.isEmpty ? design.root.id : ruleTargetID
        switch colorPreset {
        case .adaptive, .fixed:
            break
        case .threshold:
            design.rules.append(SpriteRule(
                name: "Threshold alert",
                branches: [
                    RuleBranch(conditions: [RuleCondition(variable: primaryID, comparison: .atLeast, operand: "85")],
                               actions: [RuleAction(kind: .color, target: target, value: "red")]),
                    RuleBranch(conditions: [RuleCondition(variable: primaryID, comparison: .atLeast, operand: "60")],
                               actions: [RuleAction(kind: .color, target: target, value: "orange")])
                ],
                otherwise: [RuleAction(kind: .color, target: target, value: "green")]
            ))
        case .smart:
            let metric = store.metric(primaryMetricID)
            if metric.group == .memory {
                let pID = design.freshVariableID("pressure")
                design.variables.append(SpriteVariable(id: pID, name: "Memory pressure", source: .reading(metric: "memory.pressure")))
                design.rules.append(SpriteRule(
                    name: "Memory pressure",
                    branches: [
                        RuleBranch(conditions: [RuleCondition(variable: pID, comparison: .equals, operand: "Critical")],
                                   actions: [RuleAction(kind: .color, target: target, value: "red")]),
                        RuleBranch(conditions: [RuleCondition(variable: pID, comparison: .equals, operand: "Warning")],
                                   actions: [RuleAction(kind: .color, target: target, value: "yellow")]),
                        RuleBranch(conditions: [RuleCondition(variable: pID, comparison: .equals, operand: "Normal")],
                                   actions: [RuleAction(kind: .color, target: target, value: "green")])
                    ]
                ))
            } else if metric.group == .ai && metric.unit == .percent {
                design.rules.append(SpriteRule(
                    name: "AI usage pace",
                    branches: [
                        RuleBranch(conditions: [RuleCondition(variable: primaryID, aspect: .pace, comparison: .equals, operand: "over")],
                                   actions: [RuleAction(kind: .color, target: target, value: "red")]),
                        RuleBranch(conditions: [RuleCondition(variable: primaryID, aspect: .pace, comparison: .equals, operand: "ahead")],
                                   actions: [RuleAction(kind: .color, target: target, value: "yellow")]),
                        RuleBranch(conditions: [RuleCondition(variable: primaryID, aspect: .pace, comparison: .equals, operand: "on track")],
                                   actions: [RuleAction(kind: .color, target: target, value: "green")])
                    ],
                    otherwise: [RuleAction(kind: .color, target: target, value: "gray")]
                ))
            } else {
                design.rules.append(SpriteRule(
                    name: "Smart highlight",
                    branches: [
                        RuleBranch(conditions: [RuleCondition(variable: primaryID, comparison: .atLeast, operand: "85")],
                                   actions: [RuleAction(kind: .color, target: target, value: "red")]),
                        RuleBranch(conditions: [RuleCondition(variable: primaryID, comparison: .atLeast, operand: "65")],
                                   actions: [RuleAction(kind: .color, target: target, value: "orange")])
                    ]
                ))
            }
        }

        let name = spriteName.trimmingCharacters(in: .whitespacesAndNewlines)
        var config = SpriteConfiguration(
            name: name.isEmpty ? "New Sprite" : name,
            symbol: symbol.isEmpty ? selectedBlueprint.defaultSymbol : symbol,
            metricIDs: design.displayedReadingIDs
        )
        config.design = design
        config.enabled = true
        config.showInMenuBar = true
        config.normalize()
        return config
    }
}
