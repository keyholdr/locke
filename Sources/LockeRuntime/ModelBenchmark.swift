import Foundation
import LockeCore

/// A short, warmed generation test. No prompts, completions or chat identifiers
/// are retained. Pool elapsed time so short samples don't get extra weight.
public struct ModelBenchmark: Codable, Sendable {
    struct Sample: Codable, Sendable {
        let tokens: Int
        let milliseconds: Double
        var inputTokens: Int?
        var evaluatedTokens: Int?
        var promptMilliseconds: Double?
        var footprintBytes: UInt64?
        var mlxPeakBytes: UInt64?
    }

    struct Context: Codable, Equatable, Sendable {
        // Bump when the benchmark workload or timing method changes.
        let version: Int
        let revision: String
        let engine: Engine
        let engineBuild: Date?
        let installation: Date?
        let chip: String
        let memory: UInt64
        let sampling: CatalogModel.Sampling

        init(choice: ModelCatalog.Choice, directory: URL, sampling: CatalogModel.Sampling) {
            version = 1
            revision = choice.entry.revision
            engine = choice.model.engine
            engineBuild = Self.modified(directory.appendingPathComponent("Engines/.ready"))
            installation = Self.modified(URL(fileURLWithPath: choice.model.identifier))
            chip = ModelEstimate.Hardware.current.chip
            memory = ProcessInfo.processInfo.physicalMemory
            self.sampling = sampling
        }

        private static func modified(_ url: URL) -> Date? {
            try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
    }

    let context: Context
    let samples: [Sample]
    public let measuredAt: Date
    // Legacy measurements have no provenance beyond their local context.
    var details: BenchmarkDetails?

    var valid: Bool {
        samples.count == 3 && samples.allSatisfy {
            (16...64).contains($0.tokens) && $0.milliseconds.isFinite && $0.milliseconds > 0
        } && tokensPerSecond.isFinite && tokensPerSecond > 0
    }

    public var tokens: Int { samples.reduce(0) { $0 + $1.tokens } }
    public var tokensPerSecond: Double {
        Double(tokens) * 1000 / samples.reduce(0) { $0 + $1.milliseconds }
    }
}

/// Owned by Runtime, which serializes measurements and updates to this file.
struct BenchmarkStore {
    private struct Archive: Codable {
        let schemaVersion: Int
        var results: [String: [ModelBenchmark]]
    }

    static let historyLimit = 10
    private let file: URL?
    private var archive: Archive?

    init(profile: URL?) {
        file = profile?.appendingPathComponent("ModelBenchmarks.json")
        guard let file, FileManager.default.fileExists(atPath: file.path) else {
            archive = Archive(schemaVersion: 2, results: [:])
            return
        }
        guard let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        if let saved = try? decoder.decode(Archive.self, from: data) {
            if saved.schemaVersion == 2 { archive = saved }
        } else if let legacy = try? decoder.decode([String: ModelBenchmark].self, from: data) {
            archive = Archive(schemaVersion: 2, results: legacy.mapValues { [$0] })
        }
    }

    func result(for id: String, matching context: ModelBenchmark.Context) -> ModelBenchmark? {
        archive?.results[id]?.last { $0.context == context && $0.valid }
    }

    mutating func save(_ result: ModelBenchmark, for id: String) throws {
        guard result.valid else { throw LockeError.invalid("The speed test didn’t return enough timing data.") }
        guard var updated = archive else {
            throw LockeError.invalid("Locke couldn’t read your saved speed tests. Your existing results are unchanged.")
        }
        var history = updated.results[id] ?? []
        history.append(result)
        updated.results[id] = Array(history.suffix(Self.historyLimit))
        if let file { try JSONEncoder().encode(updated).write(to: file, options: .atomic) }
        archive = updated
    }
}
