import SwiftUI
import AppKit
import Combine

// MARK: - Spacebar sustain key monitor

/// Captures global Spacebar key down/up for the software-sustain experiment.
/// Installed only while `softwareSustainEnabled` is on; ignores key repeats
/// and yields to text fields (SysEx console input stays editable).
final class SustainKeyboardMonitor {
    private var monitor: Any?

    func start(onDown: @escaping () -> Void, onUp: @escaping () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            guard event.keyCode == 49, !event.isARepeat else { return event } // Space
            if let responder = event.window?.firstResponder,
               responder is NSTextView || responder is NSTextField {
                return event
            }
            if event.type == .keyDown { onDown() } else { onUp() }
            return nil // swallow so focused buttons don't activate
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit { stop() }
}

// MARK: - View-local UI state

/// UI-local dashboard state. Uses an `ObservableObject` instead of `@State`
/// because the Command Line Tools toolchain lacks the SwiftUI macro plugin
/// required by `@State`/`@StateObject`/`@Binding`.
final class DashboardState: ObservableObject {
    @Published var state = PX860State()
    @Published var rawHexInput = ""
    @Published var rawHexError: String?
    @Published var presetNameInput = ""
    @Published var showingSaveSheet = false
    @Published var selectedPresetID: PX860Preset.ID?
    @Published var volume: Int = 64
    @Published var isDebugExpanded = false
}

// MARK: - Studio Dark Design System

private enum StudioPalette {
    static let bgTop = Color(red: 0.07, green: 0.08, blue: 0.11)
    static let bgBottom = Color(red: 0.10, green: 0.11, blue: 0.15)
    static let cardFill = Color.white.opacity(0.055)
    static let cardBorder = Color.white.opacity(0.10)
    static let subCardFill = Color.black.opacity(0.24)
    static let subCardBorder = Color.white.opacity(0.07)
    static let accent = Color(red: 0.36, green: 0.51, blue: 0.98)
    static let accentSoft = Color(red: 0.27, green: 0.40, blue: 0.88)
    static let emerald = Color(red: 0.20, green: 0.83, blue: 0.60)
    static let amber = Color(red: 0.98, green: 0.72, blue: 0.24)
    static let rose = Color(red: 0.95, green: 0.38, blue: 0.42)
}

private struct StudioCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(StudioPalette.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(StudioPalette.cardBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 4)
    }
}

private struct SectionHeader<Trailing: View>: View {
    let title: String
    let systemImage: String
    let trailing: Trailing

    init(_ title: String, systemImage: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StudioPalette.accent)
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            trailing
        }
    }
}

private extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, systemImage: String) {
        self.init(title, systemImage: systemImage) { EmptyView() }
    }
}

private struct ValueBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.08), in: Capsule())
    }
}

// MARK: - ContentView

/// Main dashboard: responsive Studio-Dark single-window controller for the
/// Casio Privia PX-860.
struct ContentView: View {
    @ObservedObject var midi: MIDIManager
    @ObservedObject var presets: PresetStore
    @ObservedObject var ui: DashboardState

    private let sustainMonitor = SustainKeyboardMonitor()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [StudioPalette.bgTop, StudioPalette.bgBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 14) {
                    headerCard
                    presetsCard
                    toneSelectorCard
                    effectsCard
                    sustainCard
                    debugConsoleCard
                }
                .padding(16)
                .frame(maxWidth: 1180)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 680, minHeight: 520)
        .preferredColorScheme(.dark)
        .onAppear {
            midi.refreshPorts()
            updateSustainMonitor()
        }
        .onDisappear { sustainMonitor.stop() }
        .onChange(of: midi.softwareSustainEnabled) { _ in updateSustainMonitor() }
        .sheet(isPresented: $ui.showingSaveSheet) { savePresetSheet }
    }

    private func updateSustainMonitor() {
        if midi.softwareSustainEnabled {
            sustainMonitor.start(
                onDown: { midi.setSustainPedal(down: true) },
                onUp: { midi.setSustainPedal(down: false) }
            )
        } else {
            sustainMonitor.stop()
        }
    }

    // MARK: 1. Header & Connection Card

    private var headerCard: some View {
        StudioCard {
            VStack(spacing: 12) {
                // Row 1: Branding, live status pill, model badge, panic button
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        brandingGroup
                        Spacer(minLength: 12)
                        statusPill
                        if midi.detectedModel == 3 {
                            modelBadge
                        }
                        panicButton
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            brandingGroup
                            Spacer()
                            if midi.detectedModel == 3 {
                                modelBadge
                            }
                        }
                        HStack(spacing: 10) {
                            statusPill
                            Spacer()
                            panicButton
                        }
                    }
                }

                Divider().overlay(Color.white.opacity(0.08))

                // Row 2: Destination picker, Refresh, Sync, and horizontal Tone Index control
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        destinationControl
                        refreshAndSyncButtons
                        Spacer(minLength: 8)
                        toneIndexControl
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            destinationControl
                            Spacer(minLength: 8)
                            refreshAndSyncButtons
                        }
                        toneIndexControl
                    }
                }
            }
        }
    }

    private var brandingGroup: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [StudioPalette.accent, StudioPalette.accentSoft],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 34, height: 34)
                Image(systemName: "pianokeys")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("PX-860 Studio")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .fixedSize()
                Text("Casio Privia SysEx Controller")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private var statusPill: some View {
        let color = midi.isConnected ? StudioPalette.emerald : StudioPalette.rose
        return HStack(spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.8), radius: 4)
            Text(midi.isConnected ? (midi.selectedDestination?.displayName ?? "Connected") : "Disconnected")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 1))
    }

    private var modelBadge: some View {
        Text("PX-860")
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(StudioPalette.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(StudioPalette.accent.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(StudioPalette.accent.opacity(0.4), lineWidth: 1))
            .fixedSize()
    }

    private var panicButton: some View {
        Button {
            midi.silenceStrayParts()
        } label: {
            Label("Silence Layer / Panic", systemImage: "speaker.slash.fill")
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
        }
        .buttonStyle(.bordered)
        .tint(StudioPalette.amber)
        .controlSize(.small)
    }

    private var destinationControl: some View {
        HStack(spacing: 8) {
            Text("MIDI Out")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            Picker("Destination", selection: $midi.selectedDestination) {
                Text("No Destination").tag(MIDIPortInfo?.none)
                ForEach(midi.destinations) { port in
                    Text(port.displayName).tag(MIDIPortInfo?.some(port))
                }
            }
            .labelsHidden()
            .frame(minWidth: 170, maxWidth: 260)
        }
    }

    private var refreshAndSyncButtons: some View {
        HStack(spacing: 8) {
            Button {
                midi.refreshPorts()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                midi.syncFromPiano()
            } label: {
                Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Request model ID from piano via IPR")
        }
    }

    private var toneIndexControl: some View {
        HStack(spacing: 8) {
            Text("Tone Index")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            Picker("", selection: zeroBasedBinding) {
                Text("0-based").tag(true)
                Text("1-based").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 148)
        }
    }

    private var zeroBasedBinding: Binding<Bool> {
        Binding(
            get: { ui.state.useZeroBasedToneIndex },
            set: { newValue in
                ui.state.useZeroBasedToneIndex = newValue
                sendTone()
            }
        )
    }

    // MARK: 2. Presets Card

    private var presetsCard: some View {
        StudioCard {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "star.square.on.square")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StudioPalette.accent)
                        Text("PRESETS")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    presetPicker
                    Spacer(minLength: 8)
                    presetButtons
                }
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader("Presets", systemImage: "star.square.on.square")
                    HStack(spacing: 10) {
                        presetPicker
                        Spacer(minLength: 8)
                        presetButtons
                    }
                }
            }
        }
    }

    private var presetPicker: some View {
        Picker("Preset", selection: $ui.selectedPresetID) {
            Text("Choose a preset…").tag(PX860Preset.ID?.none)
            ForEach(presets.presets) { preset in
                Text(preset.name).tag(PX860Preset.ID?.some(preset.id))
            }
        }
        .labelsHidden()
        .frame(minWidth: 160, maxWidth: 280)
        .onChange(of: ui.selectedPresetID) { newValue in
            if let id = newValue, let preset = presets.presets.first(where: { $0.id == id }) {
                applyPreset(preset.state)
            }
        }
    }

    private var presetButtons: some View {
        HStack(spacing: 8) {
            Button {
                ui.presetNameInput = ""
                ui.showingSaveSheet = true
            } label: {
                Label("Save Preset", systemImage: "plus.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioPalette.accent)
            .controlSize(.small)

            Button {
                if let id = ui.selectedPresetID {
                    presets.deletePreset(id: id)
                    ui.selectedPresetID = nil
                }
            } label: {
                Label("Delete", systemImage: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .tint(StudioPalette.rose)
            .controlSize(.small)
            .disabled(ui.selectedPresetID == nil)
        }
    }

    // MARK: 3. Tone Selector Hero Card

    private var toneSelectorCard: some View {
        StudioCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Tone Selector — Part A01", systemImage: "music.note.list") {
                    if let active = CasioToneCatalog.tone(id: ui.state.toneID) {
                        ValueBadge(text: String(format: "%02d · %@", active.id, active.name))
                    }
                }

                ForEach(ToneCategory.allCases) { category in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(category.title)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 150, maximum: 230), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(CasioToneCatalog.all.filter { $0.category == category }) { tone in
                                toneTile(tone)
                            }
                        }
                    }
                }
            }
        }
    }

    private func toneTile(_ tone: CasioTone) -> some View {
        let isSelected = tone.id == ui.state.toneID
        return Button {
            ui.state.toneID = tone.id
            sendTone()
        } label: {
            HStack(spacing: 8) {
                Text(String(format: "%02d", tone.id))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(isSelected ? .white : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        isSelected ? Color.white.opacity(0.22) : Color.black.opacity(0.28),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                Text(tone.name)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isSelected
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [StudioPalette.accent, StudioPalette.accentSoft],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            : AnyShapeStyle(StudioPalette.subCardFill)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.white.opacity(0.45) : StudioPalette.subCardBorder,
                        lineWidth: 1
                    )
            )
            .shadow(color: isSelected ? StudioPalette.accent.opacity(0.35) : .clear, radius: 6, x: 0, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 4. Effects & Master Volume Card

    private var effectsCard: some View {
        StudioCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Effects & Volume", systemImage: "slider.horizontal.3")

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220), spacing: 12)],
                    spacing: 12
                ) {
                    effectSubCard(
                        title: "Reverb",
                        systemImage: "waveform.path.ecg",
                        badge: "\(ui.state.reverbSend)"
                    ) {
                        Picker("", selection: reverbTypeBinding) {
                            ForEach(CasioReverbType.allCases) { type in
                                Text(type.displayName).tag(type)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        sliderRow(label: "Send", value: reverbSendBinding, range: 0...127)
                    }

                    effectSubCard(
                        title: "Chorus",
                        systemImage: "sparkles",
                        badge: "\(ui.state.chorusSend)"
                    ) {
                        Picker("", selection: chorusTypeBinding) {
                            ForEach(CasioChorusType.allCases) { type in
                                Text(type.displayName).tag(type)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        sliderRow(label: "Send", value: chorusSendBinding, range: 0...127)
                    }

                    effectSubCard(
                        title: "Brilliance",
                        systemImage: "sun.max.fill",
                        badge: "\(ui.state.brilliance > 0 ? "+" : "")\(ui.state.brilliance)"
                    ) {
                        Slider(value: brillianceBinding, in: -12...12, step: 1)
                            .tint(StudioPalette.accent)
                        HStack {
                            Text("Mellow")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Reset to 0") {
                                ui.state.brilliance = 0
                                sendBrilliance()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .fixedSize()
                            Spacer()
                            Text("Bright")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    effectSubCard(
                        title: "Part A01 Volume",
                        systemImage: "speaker.wave.2.fill",
                        badge: "\(ui.volume)"
                    ) {
                        Slider(value: volumeBinding, in: 0...127)
                            .tint(StudioPalette.accent)
                        HStack {
                            Text("0")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Default: 100")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("127")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func effectSubCard<Content: View>(
        title: String,
        systemImage: String,
        badge: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudioPalette.accent)
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .fixedSize()
                Spacer()
                ValueBadge(text: badge)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudioPalette.subCardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioPalette.subCardBorder, lineWidth: 1)
        )
    }

    private func sliderRow(label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
            Slider(value: value, in: range)
                .tint(StudioPalette.accent)
        }
    }

    // MARK: 5. Software Sustain Card

    private var sustainCard: some View {
        StudioCard {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    sustainToggleBlock
                    Spacer(minLength: 10)
                    pedalIndicator
                }
                VStack(alignment: .leading, spacing: 10) {
                    sustainToggleBlock
                    pedalIndicator
                }
            }
        }
    }

    private var sustainToggleBlock: some View {
        HStack(spacing: 12) {
            Toggle(isOn: $midi.softwareSustainEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Software Sustain Mode")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Text("EXPERIMENTAL")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioPalette.amber)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(StudioPalette.amber.opacity(0.16), in: Capsule())
                    }
                    Text("Hold Spacebar as your damper pedal while the physical harness is disconnected.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
        }
    }

    private var pedalIndicator: some View {
        let active = midi.isSustainPressed
        let color = active ? StudioPalette.amber : Color.gray.opacity(0.55)
        return HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .shadow(color: active ? StudioPalette.amber.opacity(0.9) : .clear, radius: 6)
            Text(active ? "PEDAL DOWN" : "PEDAL UP")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(active ? StudioPalette.amber : .secondary)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            (active ? StudioPalette.amber : Color.white).opacity(active ? 0.16 : 0.06),
            in: Capsule()
        )
        .overlay(
            Capsule().strokeBorder(
                active ? StudioPalette.amber.opacity(0.6) : StudioPalette.subCardBorder,
                lineWidth: 1
            )
        )
    }

    // MARK: 6. Debug / Raw SysEx Console Card

    private var debugConsoleCard: some View {
        StudioCard {
            DisclosureGroup(isExpanded: $ui.isDebugExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(midi.midiLog) { entry in
                                    Text(entry.text)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(entry.direction == .tx ? StudioPalette.emerald : Color.cyan)
                                        .textSelection(.enabled)
                                        .id(entry.id)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 160)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black.opacity(0.45))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(StudioPalette.subCardBorder, lineWidth: 1)
                        )
                        .onChange(of: midi.midiLog.count) { _ in
                            if let last = midi.midiLog.last {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("F0 44 17 01 7F 01 ... F7", text: $ui.rawHexInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit { sendRawHex() }
                        Button("Send") { sendRawHex() }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioPalette.accent)
                            .controlSize(.small)
                            .fixedSize()
                        Button("Clear") { midi.clearLog() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                    }

                    if let rawHexError = ui.rawHexError {
                        Text(rawHexError)
                            .font(.caption)
                            .foregroundStyle(StudioPalette.rose)
                    }
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudioPalette.accent)
                    Text("RAW SYSEX CONSOLE")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ValueBadge(text: "\(midi.midiLog.count) msgs")
                }
            }
        }
    }

    // MARK: Save Preset Sheet

    private var savePresetSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Current State")
                .font(.system(size: 16, weight: .bold, design: .rounded))
            TextField("Preset name", text: $ui.presetNameInput)
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
            HStack {
                Spacer()
                Button("Cancel") { ui.showingSaveSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let name = ui.presetNameInput.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        presets.savePreset(name: name, state: ui.state)
                        ui.showingSaveSheet = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(StudioPalette.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(ui.presetNameInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
    }

    // MARK: Bindings

    private var reverbTypeBinding: Binding<CasioReverbType> {
        Binding(
            get: { ui.state.reverbType },
            set: { newValue in
                ui.state.reverbType = newValue
                send { try CasioSysExBuilder.reverbType(newValue) }
            }
        )
    }

    private var reverbSendBinding: Binding<Double> {
        Binding(
            get: { Double(ui.state.reverbSend) },
            set: { newValue in
                let level = UInt8(newValue)
                ui.state.reverbSend = level
                send { try CasioSysExBuilder.reverbSend(level) }
            }
        )
    }

    private var chorusTypeBinding: Binding<CasioChorusType> {
        Binding(
            get: { ui.state.chorusType },
            set: { newValue in
                ui.state.chorusType = newValue
                send { try CasioSysExBuilder.chorusType(newValue) }
            }
        )
    }

    private var chorusSendBinding: Binding<Double> {
        Binding(
            get: { Double(ui.state.chorusSend) },
            set: { newValue in
                let level = UInt8(newValue)
                ui.state.chorusSend = level
                send { try CasioSysExBuilder.chorusSend(level) }
            }
        )
    }

    private var brillianceBinding: Binding<Double> {
        Binding(
            get: { Double(ui.state.brilliance) },
            set: { newValue in
                ui.state.brilliance = Int(newValue)
                sendBrilliance()
            }
        )
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { Double(ui.volume) },
            set: { newValue in
                let level = UInt8(newValue)
                ui.volume = Int(newValue)
                send { try CasioSysExBuilder.partVolume(level) }
            }
        )
    }

    // MARK: Actions

    private func sendTone() {
        let number = UInt8(clamping: ui.state.toneID)
        let zeroBased = ui.state.useZeroBasedToneIndex
        midi.currentToneID = ui.state.toneID
        midi.currentUseZeroBased = zeroBased
        send { try CasioSysExBuilder.toneSelect(number: number, partNumber: 0, zeroBased: zeroBased) }
        if midi.softwareSustainEnabled {
            send { try CasioSysExBuilder.toneSelect(number: number, partNumber: 16, zeroBased: zeroBased) }
        }
    }

    private func sendBrilliance() {
        let value = ui.state.brilliance
        send { try CasioSysExBuilder.brilliance(value) }
    }

    private func applyPreset(_ presetState: PX860State) {
        ui.state = presetState
        ui.volume = Int(midi.rememberedPartVolume ?? 64)
        sendTone()
        send { try CasioSysExBuilder.reverbType(presetState.reverbType) }
        send { try CasioSysExBuilder.reverbSend(presetState.reverbSend) }
        send { try CasioSysExBuilder.chorusType(presetState.chorusType) }
        send { try CasioSysExBuilder.chorusSend(presetState.chorusSend) }
        sendBrilliance()
    }

    private func sendRawHex() {
        let trimmed = ui.rawHexInput.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            ui.rawHexError = "Enter a SysEx message (F0 ... F7)."
            return
        }
        guard CasioHex.parseSysExHex(trimmed) != nil else {
            ui.rawHexError = "Invalid: must be even-length hex bytes framed F0 ... F7."
            return
        }
        ui.rawHexError = nil
        if !midi.sendRawHex(trimmed) {
            ui.rawHexError = "Send failed — is a destination selected and connected?"
        }
    }

    /// Sends a SysEx message built by `makeBytes`, logging build errors inline.
    private func send(_ makeBytes: () throws -> [UInt8]) {
        do {
            _ = midi.sendSysEx(try makeBytes())
        } catch {
            midi.midiLog.append(MIDILogEntry(direction: .tx, text: "TX error: \(error)"))
        }
    }
}

// MARK: - Pretty display names for effect types

extension CasioReverbType {
    var displayName: String { prettyCamelCase(String(describing: self)) }
}

extension CasioChorusType {
    var displayName: String { prettyCamelCase(String(describing: self)) }
}

/// Converts a camelCase enum case name to spaced words ("standardHall" -> "Standard Hall").
private func prettyCamelCase(_ name: String) -> String {
    var out = ""
    for char in name {
        if char.isUppercase && !out.isEmpty { out += " " }
        out.append(char)
    }
    return out.prefix(1).uppercased() + out.dropFirst()
}
