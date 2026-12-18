import Foundation
import LockeCore

/// Locke's ordinal for everyday project work. The linked benchmarks have
/// different scales, so their raw values are never pooled or redistributed.
public struct ModelRank: Sendable {
    public enum Basis: String, Sendable, Decodable {
        case intelligence, progress, editorial
    }

    public let position: Int
    public let basis: Basis
    public let reference: URL?
}

extension CatalogModel {
    /// Bundled pins keep browsing offline and model downloads reproducible.
    private struct Manifest: Decodable {
        struct Reference: Decodable {
            let model: String
            let basis: ModelRank.Basis
            let page: String?
        }

        let ranking: [Reference]
        let models: [CatalogModel]
        let previous: [CatalogModel]
    }

    private static let manifest: Manifest = {
        // The signed desktop app copies the resource directly. SwiftPM uses its module bundle.
        let url = Bundle.main.url(forResource: "Models", withExtension: "json")
            ?? Bundle.module.url(forResource: "Models", withExtension: "json")
        guard let url, let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode(Manifest.self, from: data) else {
            return Manifest(ranking: [], models: [], previous: [])
        }
        return list
    }()

    public static let all = manifest.models
    static let previous = manifest.previous

    // The runtime opens an MLX folder or the first GGUF shard. Match exactly
    // without enumerating installations or reading model weights on each turn.
    private static let profiles: [Model: CatalogModel] = {
        var result = [Model: CatalogModel]()
        for entry in all + previous {
            let name = entry.engine == .mlx ? entry.filename : entry.files[0].filename
            result[Model(entry.engine, name)] = entry
        }
        return result
    }()

    static func entry(for model: Model) -> CatalogModel? {
        guard model.engine.local else { return nil }
        return profiles[Model(model.engine, URL(fileURLWithPath: model.identifier).lastPathComponent)]
    }

    static func sampling(for model: Model) -> Sampling? { entry(for: model)?.sampling }

    private static let ranks: [String: ModelRank] = {
        var result: [String: ModelRank] = [:]
        for (index, entry) in manifest.ranking.enumerated() {
            let fragment = entry.basis == .progress ? "#artificial-analysis-progress-index-chart" : ""
            let url = entry.page.flatMap { URL(string: "https://artificialanalysis.ai/models/" + $0 + fragment) }
            result[entry.model] = ModelRank(position: index + 1, basis: entry.basis, reference: url)
        }
        return result
    }()

    public static var rankedCount: Int { manifest.ranking.count }
    public var rank: ModelRank? { upstream.flatMap { Self.ranks[$0] } }
}
