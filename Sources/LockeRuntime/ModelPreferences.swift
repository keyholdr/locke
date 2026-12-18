import Foundation
import LockeCore

public enum SamplingParameter: String, CaseIterable, Sendable {
    case temperature, topP, topK, minP, presencePenalty, repeatPenalty

    public var range: ClosedRange<Double> {
        switch self {
        case .temperature: 0...2
        case .topP: 0.001...1
        case .topK: 0...1000
        case .minP: 0...1
        case .presencePenalty: -2...2
        case .repeatPenalty: 0.5...2
        }
    }

    public func accepts(_ value: Double) -> Bool {
        range.contains(value) && (self != .topK || value.rounded() == value)
    }
}

extension CatalogModel.Sampling {
    public subscript(parameter: SamplingParameter) -> Double {
        switch parameter {
        case .temperature: temperature
        case .topP: top_p
        case .topK: Double(top_k)
        case .minP: min_p
        case .presencePenalty: presence_penalty ?? 0
        case .repeatPenalty: repeat_penalty ?? 1
        }
    }

    fileprivate func applying(_ overrides: [String: Double]) -> Self {
        var result = self
        for (key, value) in overrides {
            guard let parameter = SamplingParameter(rawValue: key), parameter.accepts(value) else { continue }
            switch parameter {
            case .temperature: result.temperature = value
            case .topP: result.top_p = value
            case .topK: result.top_k = Int(value)
            case .minP: result.min_p = value
            case .presencePenalty: result.presence_penalty = value
            case .repeatPenalty: result.repeat_penalty = value
            }
        }
        return result
    }
}

/// Store only edits, so untouched parameters follow new recommendations.
/// A profile's edits belong to its managed downloads, never to a gateway or
/// an unrelated file opened elsewhere with the same name.
public actor ModelPreferences {
    private let file: URL?
    private let installer: ModelDownload?
    private var overrides: [String: [String: Double]]

    public init(profile: URL? = nil) {
        file = profile?.appendingPathComponent("ModelSettings.json")
        installer = profile.map { ModelDownload(folder: $0.appendingPathComponent("Models")) }
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            overrides = saved
        } else {
            overrides = [:]
        }
    }

    public func settings(for entry: CatalogModel) -> CatalogModel.Sampling {
        entry.sampling.applying(overrides[entry.id] ?? [:])
    }

    public func save(_ values: [SamplingParameter: Double], for entry: CatalogModel) throws {
        var changes = [String: Double]()
        for (parameter, value) in values {
            guard parameter.accepts(value) else { throw LockeError.invalid("Check the highlighted model setting.") }
            if value != entry.sampling[parameter] { changes[parameter.rawValue] = value }
        }
        var updated = overrides
        updated[entry.id] = changes.isEmpty ? nil : changes
        if let file { try JSONEncoder().encode(updated).write(to: file, options: .atomic) }
        overrides = updated
    }

    func sampling(for model: Model) -> CatalogModel.Sampling? {
        guard let entry = CatalogModel.entry(for: model) else { return nil }
        if let installer, installer.destination(entry).path != model.identifier {
            return entry.sampling
        }
        return settings(for: entry)
    }
}
