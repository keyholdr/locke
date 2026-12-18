import Foundation
import LockeCore

public struct CatalogModel: Identifiable, Sendable, Decodable {
    /// OpenAI-compatible fields shared by llama.cpp and the MLX bridge.
    public struct Sampling: Codable, Sendable, Equatable {
        var temperature: Double
        var top_p: Double
        var top_k: Int
        var min_p: Double
        var presence_penalty: Double?
        var repeat_penalty: Double?
    }

    struct File: Sendable, Decodable {
        let name: String
        let bytes: Int64
        let sha256: String
        var filename: String { (name as NSString).lastPathComponent }
    }

    public let provider: String
    public let name: String
    // Approximate upstream release (YYYY-MM-DD), independent of the conversion date.
    let releaseDate: String
    public let summary: String
    public let minimumGB: Int
    public let comfortableGB: Int
    /// Approximate active parameter count for routed models, in billions.
    var activeBillions: Double? = nil
    public let engine: Engine
    public let sampling: Sampling
    public let repository: String
    let quantization: String
    let revision: String
    // Shared by all formats of a release. Retired downloads can remain unranked.
    public let upstream: String?
    let files: [File]

    public var id: String { repository }
    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    public var size: String { Self.format(bytes) }
    public var source: URL { URL(string: "https://huggingface.co/" + repository)! }
    public var requiredSpace: Int64 { bytes + 200_000_000 }
    var folderInstall: Bool { engine == .mlx || files.count > 1 }
    var filename: String { folderInstall ? String(repository.split(separator: "/").last!) : files[0].filename }

    func url(for file: File) -> URL {
        source.appending(path: "resolve/\(revision)/\(file.name)")
    }

    public static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

public struct MacCapacity: Sendable {
    public let memoryGB: Int
    public let storageBytes: Int64?
    let appleSilicon: Bool

    static func current(at folder: URL) -> Self {
        #if arch(arm64)
        let supported = true
        #else
        let supported = false
        #endif
        let volume = FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        let info = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Self(memoryGB: Int(ProcessInfo.processInfo.physicalMemory >> 30),
                    storageBytes: info?.volumeAvailableCapacity.map(Int64.init), appleSilicon: supported)
    }
}

public struct ModelCatalog: Sendable {
    public enum Fit: Equatable, Sendable {
        case comfortable, limited, insufficientMemory, insufficientStorage, unsupported

        public var usable: Bool { self == .comfortable || self == .limited }
    }

    public struct Choice: Identifiable, Sendable {
        public let entry: CatalogModel
        public let model: Model
        public let installed: Bool
        public let fit: Fit
        public internal(set) var partialBytes: Int64 = 0
        public var remainingBytes: Int64 { installed ? 0 : entry.bytes - partialBytes }
        public var id: String { entry.id }

        public var guidance: String {
            switch fit {
            case .comfortable: "Good fit"
            case .limited: "May run slowly · \(entry.comfortableGB) GB preferred"
            case .insufficientMemory: "Needs \(entry.minimumGB) GB memory"
            case .insufficientStorage: "Needs \(CatalogModel.format(entry.requiredSpace - partialBytes)) free"
            case .unsupported: "Requires Apple silicon"
            }
        }
    }

    public let capacity: MacCapacity
    public let choices: [Choice]
    public let recommended: Choice?

    public var providers: [String] {
        Set(choices.map(\.entry.provider)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public enum Section: Hashable, Sendable {
        case all, installed, lab(String)
    }

    public func sections(query: String, includeUnavailable: Bool = false) -> [Section: [Choice]] {
        let matches = results(provider: nil, query: query, includeUnavailable: includeUnavailable)
        var sections = Dictionary(grouping: matches) { Section.lab($0.entry.provider) }
        sections[.all] = matches
        // Keep the filter visible even when the current search has no installed matches.
        if choices.contains(where: \.installed) {
            sections[.installed] = matches.filter(\.installed)
        }
        return sections
    }

    public func results(provider: String?, query: String, includeUnavailable: Bool = false) -> [Choice] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return choices.filter { choice in
            guard includeUnavailable || choice.fit.usable else { return false }
            let entry = choice.entry
            guard provider == nil || entry.provider == provider else { return false }
            guard !terms.isEmpty else { return true }
            let searchable = [entry.name, entry.provider, entry.engine.rawValue, entry.repository].joined(separator: " ")
            return terms.allSatisfy { searchable.localizedCaseInsensitiveContains(String($0)) }
        }
    }

    init(capacity: MacCapacity, choices: [Choice]) {
        self.capacity = capacity
        self.choices = choices.sorted { a, b in
            let left = a.entry.rank?.position ?? Int.max
            let right = b.entry.rank?.position ?? Int.max
            if left != right { return left < right }
            // A rank belongs to a single upstream release across formats.
            return left != Int.max && a.entry.engine == .mlx && b.entry.engine != .mlx
        }
        self.recommended = self.choices.first { $0.fit == .comfortable && $0.entry.rank != nil }
    }

    public func choice(for selection: Model?) -> Choice? {
        guard let selection else { return recommended }
        return choices.first { $0.model == selection }
    }

    public func displayName(for model: Model) -> String {
        choice(for: model)?.entry.name ?? model.label
    }

    static func fit(_ entry: CatalogModel, on mac: MacCapacity, installed: Bool, partialBytes: Int64 = 0) -> Fit {
        guard mac.appleSilicon else { return .unsupported }
        if !installed, let space = mac.storageBytes, space < entry.requiredSpace - partialBytes { return .insufficientStorage }
        guard mac.memoryGB >= entry.minimumGB else { return .insufficientMemory }
        return mac.memoryGB >= entry.comfortableGB ? .comfortable : .limited
    }
}
