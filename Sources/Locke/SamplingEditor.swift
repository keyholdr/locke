import SwiftUI
import LockeRuntime

struct SamplingEditor: View {
    let entry: CatalogModel
    let preferences: ModelPreferences
    let finish: (CatalogModel.Sampling) -> Void

    @State private var saved: CatalogModel.Sampling
    @State private var fields: [SamplingParameter: String]
    @State private var saving = false
    @State private var feedback: String?
    @State private var failed = false

    init(entry: CatalogModel, preferences: ModelPreferences, saved: CatalogModel.Sampling,
         finish: @escaping (CatalogModel.Sampling) -> Void) {
        self.entry = entry
        self.preferences = preferences
        self.finish = finish
        _saved = State(initialValue: saved)
        _fields = State(initialValue: Self.display(saved))
    }

    private static func display(_ settings: CatalogModel.Sampling) -> [SamplingParameter: String] {
        Dictionary(uniqueKeysWithValues: SamplingParameter.allCases.map { ($0, $0.display(settings[$0])) })
    }

    private var values: [SamplingParameter: Double] {
        let separator = Locale.current.decimalSeparator ?? "."
        return fields.compactMapValues {
            Double($0.replacingOccurrences(of: separator, with: ".").replacingOccurrences(of: ",", with: "."))
        }
    }

    var body: some View {
        let input = values
        let invalid = SamplingParameter.allCases.contains { input[$0].map($0.accepts) != true }
        let changed = SamplingParameter.allCases.contains { input[$0] != saved[$0] }
        let recommended = SamplingParameter.allCases.allSatisfy { input[$0] == entry.sampling[$0] }
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            HStack {
                Text("Advanced").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("Applies to all chats using this model.").font(.system(size: 12)).foregroundStyle(Color.soft)
            }.padding(.vertical, 13)
            ForEach(SamplingParameter.allCases, id: \.self) { parameter in
                parameterRow(parameter, value: input[parameter])
            }
            Divider().padding(.top, 10)
            if let feedback {
                Text(feedback).font(.system(size: 12)).foregroundStyle(failed ? Color.spice : Color.soft)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            HStack(spacing: 5) {
                Button { save([:], reset: true) } label: {
                    HStack(spacing: 6) { Glyph("arrow.counterclockwise", size: 13); Text("Reset to recommended") }
                }.buttonStyle(.plain).foregroundStyle(Color.spice)
                    .disabled(recommended && saved == entry.sampling)
                Spacer()
                if changed {
                    Button("Cancel") { finish(saved) }.buttonStyle(QuietAction()).keyboardShortcut(.cancelAction)
                    Button("Save changes") { save(input) }.buttonStyle(SetupAction(compact: true))
                        .disabled(invalid).keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { finish(saved) }.buttonStyle(SetupAction(compact: true)).keyboardShortcut(.cancelAction)
                }
            }.padding(.top, 15)
        }
        .disabled(saving).interactiveDismissDisabled(saving)
    }

    private func parameterRow(_ parameter: SamplingParameter, value: Double?) -> some View {
        let accepted = value.flatMap { parameter.accepts($0) ? $0 : nil }
        let valid = accepted != nil
        let recommended = parameter.display(entry.sampling[parameter])
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(parameter.label).fontWeight(.medium)
                Text(valid ? parameter.hint : "Enter \(parameter.allowed).")
                    .font(.system(size: 11)).foregroundStyle(valid ? Color.soft : Color.spice)
            }.frame(maxWidth: .infinity, alignment: .leading)
            ParameterTrack(parameter: parameter, value: accepted ?? saved[parameter],
                           recommended: entry.sampling[parameter]) { newValue in
                fields[parameter] = parameter.display(newValue)
                feedback = nil
            }.frame(width: 160, height: 24)
            TextField("", text: Binding(get: { fields[parameter] ?? "" }, set: {
                fields[parameter] = $0
                feedback = nil
            }))
            .textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit()
            .padding(.horizontal, 8).frame(width: 66, height: 30)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(valid ? Color.line : Color.spice))
            .accessibilityLabel(parameter.label).accessibilityHint("Recommended value \(recommended)")
        }
        .frame(height: 48)
        .help("\(parameter.label) · Recommended \(recommended) · \(parameter.allowed)")
    }

    private func save(_ input: [SamplingParameter: Double], reset: Bool = false) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await preferences.save(input, for: entry)
                saved = await preferences.settings(for: entry)
                if reset {
                    fields = Self.display(saved)
                    failed = false
                    feedback = "Recommended settings restored."
                } else { finish(saved) }
            } catch {
                failed = true
                feedback = "Couldn’t save these settings. Your previous settings are still in use."
            }
        }
    }
}

private extension SamplingParameter {
    var label: String {
        switch self {
        case .temperature: "Temperature"
        case .topP: "Top P"
        case .topK: "Top K"
        case .minP: "Min P"
        case .presencePenalty: "Presence penalty"
        case .repeatPenalty: "Repetition penalty"
        }
    }

    var hint: String {
        switch self {
        case .temperature: "Higher values give more varied replies."
        case .topP: "Lower values favor likely words."
        case .topK: "Limits word choices. Zero turns it off."
        case .minP: "Filters out unlikely words."
        case .presencePenalty: "Higher values encourage new words."
        case .repeatPenalty: "Above 1 discourages repetition."
        }
    }

    var allowed: String {
        let limits = "\(display(range.lowerBound)) to \(display(range.upperBound))"
        return self == .topK ? "a whole number from " + limits : limits
    }

    func display(_ value: Double) -> String {
        // Keep small probabilities and manual entries intact across edits.
        let raw = value.rounded() == value ? String(Int(value)) : String(value)
        return raw.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
    }
}

private struct ParameterTrack: View {
    let parameter: SamplingParameter
    let value: Double
    let recommended: Double
    let set: (Double) -> Void

    private var bounds: ClosedRange<Double> { parameter.range }
    private var span: Double { bounds.upperBound - bounds.lowerBound }
    private var step: Double { parameter == .topK ? 1 : parameter == .minP ? 0.001 : 0.01 }

    // Give the most common Top K values (0–100) room at the start of the track.
    private func position(_ value: Double) -> Double {
        let fraction = (value - bounds.lowerBound) / span
        return parameter == .topK ? sqrt(fraction) : fraction
    }

    private func adjust(_ proposed: Double) {
        let scale = (1 / step).rounded()
        set(min(bounds.upperBound, max(bounds.lowerBound, (proposed * scale).rounded() / scale)))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width - 12)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.line).frame(height: 4)
                Capsule().fill(Color.spice).frame(width: width * position(value) + 6, height: 4)
                Circle().fill(Color.soft).frame(width: 4, height: 4).offset(x: width * position(recommended) + 4)
                Circle().fill(Color.text).frame(width: 12, height: 12).offset(x: width * position(value))
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let x = min(1, max(0, (drag.location.x - 6) / width))
                adjust(bounds.lowerBound + span * (parameter == .topK ? x * x : x))
            })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parameter.label)
        .accessibilityValue(parameter.display(value))
        .accessibilityAdjustableAction { direction in
            adjust(value + (direction == .increment ? step : -step))
        }
    }
}
