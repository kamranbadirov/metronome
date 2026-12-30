import SwiftUI

struct ContentView: View {
    @StateObject private var engine = MetronomeEngine()
    @AppStorage("cadence") private var cadence = 163
    @AppStorage("onMinutes") private var onMinutes = 1.0
    @AppStorage("offMinutes") private var offMinutes = 3.0
    @AppStorage("soundOn") private var soundOn = true
    @AppStorage("showFeet") private var showFeet = true
    @FocusState private var editing: Bool

    private let runColor = Color(red: 0.91, green: 0.25, blue: 0.17)
    private let restColor = Color(red: 0.12, green: 0.48, blue: 0.55)

    private var settings: MetronomeEngine.Settings {
        .init(cadence: min(240, max(60, cadence)),
              onMinutes: min(60, max(0.25, onMinutes)),
              offMinutes: min(60, max(0, offMinutes)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    TimelineView(.periodic(from: .now, by: 0.1)) { context in
                        statusCard(now: context.date)
                    }
                    if showFeet { feetCard }
                    startButton
                    settingsCard
                    if let message = engine.errorMessage {
                        Text(message).font(.footnote).foregroundStyle(runColor)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Run Metronome")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editing = false }
                }
            }
        }
        .onAppear { engine.isSoundOn = soundOn }
        .onChange(of: soundOn) { engine.isSoundOn = $0 }
        .onChange(of: settings) { new in
            if engine.isRunning { engine.update(new) }
        }
    }

    // MARK: - Status

    private func statusCard(now: Date) -> some View {
        let running = engine.isRunning && engine.startDate != nil
        let position = engine.position(at: now)
        let elapsed = engine.startDate.map { max(0, now.timeIntervalSince($0)) } ?? 0
        let inRun = position < engine.onSeconds
        let color: Color = !running ? .secondary : (inRun ? runColor : restColor)

        let title: String
        let clock: String
        let progress: Double
        let left: String
        let right: String
        if !running {
            title = "Ready"
            clock = format(settings.onMinutes * 60)
            progress = 0
            let rest = settings.offMinutes > 0 ? "\(trim(settings.offMinutes)) min off" : "no breaks"
            left = "\(settings.cadence) spm, \(trim(settings.onMinutes)) min on, \(rest)"
            right = ""
        } else if engine.isContinuous {
            title = "Run"
            clock = format(elapsed.rounded(.down))
            progress = 1
            left = "\(settings.cadence) spm"
            right = ""
        } else {
            let from = inRun ? 0 : engine.onSeconds
            let to = inRun ? engine.onSeconds : engine.cycleSeconds
            title = inRun ? "Run" : "Rest"
            clock = format((to - position).rounded(.up))
            progress = min(1, (position - from) / max(0.001, to - from))
            left = "Round \(Int(elapsed / engine.cycleSeconds) + 1) · \(settings.cadence) spm"
            right = "Total " + format(elapsed.rounded(.down))
        }

        return VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(clock)
                .font(.system(size: 96, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            ProgressView(value: progress)
                .tint(color)
            HStack {
                Text(left)
                Spacer()
                Text(right)
            }
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .top) {
            Rectangle().fill(color).frame(height: 6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var feetCard: some View {
        FeetView(pace: .init(startDate: engine.isRunning ? engine.startDate : nil,
                             cadence: settings.cadence,
                             onSeconds: engine.onSeconds,
                             cycleSeconds: engine.cycleSeconds))
            .frame(height: 190)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityHidden(true)
    }

    // MARK: - Controls

    private var startButton: some View {
        Button {
            editing = false
            if engine.isRunning {
                engine.stop()
            } else {
                clampStored()
                engine.start(settings)
            }
        } label: {
            Text(engine.isRunning ? "STOP" : "START")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .tint(engine.isRunning ? Color(.label) : runColor)
        .foregroundStyle(engine.isRunning ? Color(.systemBackground) : .white)
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                label("Cadence, steps per minute", .secondary)
                HStack(spacing: 10) {
                    stepButton("minus") { cadence = max(60, cadence - 1) }
                    TextField("163", value: $cadence, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .focused($editing)
                        .modifier(NumberField(size: 52))
                    stepButton("plus") { cadence = min(240, cadence + 1) }
                }
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    label("Minutes on", runColor)
                    TextField("1", value: $onMinutes, format: .number)
                        .keyboardType(.decimalPad)
                        .focused($editing)
                        .modifier(NumberField(size: 32))
                }
                VStack(alignment: .leading, spacing: 6) {
                    label("Minutes off", restColor)
                    TextField("3", value: $offMinutes, format: .number)
                        .keyboardType(.decimalPad)
                        .focused($editing)
                        .modifier(NumberField(size: 32))
                }
            }
            Toggle("Sound", isOn: $soundOn)
                .tint(runColor)
            Toggle("Striding feet", isOn: $showFeet)
                .tint(runColor)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .onChange(of: editing) { isEditing in
            if !isEditing { clampStored() }
        }
    }

    private func label(_ text: String, _ color: Color) -> some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .frame(width: 56, height: 56)
                .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol == "plus" ? "Raise cadence by 1" : "Lower cadence by 1")
    }

    /// Write the clamped values back, so the fields never show something the app is not using.
    private func clampStored() {
        let valid = settings
        if cadence != valid.cadence { cadence = valid.cadence }
        if onMinutes != valid.onMinutes { onMinutes = valid.onMinutes }
        if offMinutes != valid.offMinutes { offMinutes = valid.offMinutes }
    }

    private func format(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    private func trim(_ minutes: Double) -> String {
        minutes == minutes.rounded() ? String(Int(minutes)) : String(minutes)
    }
}

private struct NumberField: ViewModifier {
    let size: CGFloat

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
    }
}
