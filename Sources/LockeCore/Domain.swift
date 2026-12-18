import Foundation

public enum Engine: String, Codable, CaseIterable, Sendable {
    case gguf, mlx, codex, claude, antigravity, venice, gateway

    public var name: String {
        switch self {
        case .gguf: "GGUF · llama.cpp"
        case .mlx: "MLX"
        case .codex: "ChatGPT"
        case .claude: "Claude"
        case .antigravity: "Google Antigravity"
        case .venice: "Venice"
        case .gateway: "Custom Gateway"
        }
    }
    public var local: Bool { self == .gguf || self == .mlx }
}

public struct Model: Codable, Equatable, Hashable, Sendable {
    public let engine: Engine
    public let identifier: String
    public let baseURL: String?
    public init(_ engine: Engine, _ identifier: String = "", baseURL: String? = nil) {
        self.engine = engine
        self.identifier = identifier
        self.baseURL = engine == .gateway ? baseURL : nil
    }

    public func sharesDestination(with other: Model) -> Bool {
        if engine.local && other.engine.local { return true }
        guard engine == other.engine else { return false }
        return engine != .gateway || (baseURL != nil && baseURL == other.baseURL)
    }

    public var destinationName: String {
        if engine == .gateway, let baseURL, let url = URL(string: baseURL), let host = url.host {
            return host + (url.port.map { ":\($0)" } ?? "")
        }
        return engine.name
    }
    public var label: String {
        if !engine.local {
            let name = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? engine.name : name
        }
        let url = URL(fileURLWithPath: identifier)
        let file = engine == .gguf ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        let name = file.replacingOccurrences(of: #"(?i)[-_](?:Q\d|IQ\d|\d+bit|fp16).*"#,
                                              with: "", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
        return name.isEmpty ? file : name
    }
}

public struct Project: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let model: Model
    public let instructions: String
}

public struct Conversation: Identifiable, Sendable {
    public let id: String
    public let projectID: String
    public let title: String
    public let isCoordinator: Bool
    public let settled: Bool
    public let locked: Bool
    public let model: Model?
    public let summary: String
}

public struct Message: Identifiable, Sendable {
    public enum Role: String, Sendable { case user, assistant, event, assignment }
    public let id: String
    public let role: Role
    public let body: String
    public let link: String?
    public let time: Date
}

public struct MemoryItem: Identifiable, Sendable {
    public let id: String
    public let text: String
    public let threadID: String
    public let sourceID: String?
    public let sourceTitle: String
}

public struct Workspace: Sendable {
    public let project: Project
    public let coordinator: Conversation
    public let threads: [Conversation]
    public let memories: [MemoryItem]

    public func conversation(_ id: String) -> Conversation? {
        id == coordinator.id ? coordinator : threads.first { $0.id == id }
    }
}

public enum LockeError: LocalizedError, Sendable {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let message): message }
    }
}

public struct Turn: Sendable {
    public struct Exchange: Sendable, Encodable, Equatable {
        public let user: String
        public let assistant: String

        public init(user: String, assistant: String) {
            self.user = user
            self.assistant = assistant
        }
    }

    public let model: Model
    public let system: String
    public let history: [Exchange]
    public let prompt: String
    public init(model: Model, system: String, prompt: String, history: [Exchange] = []) {
        self.model = model
        self.system = system
        self.history = history
        self.prompt = prompt
    }
}

public typealias Update = @Sendable (String) async -> Void

public protocol Harness: Sendable {
    func complete(_ turn: Turn, update: @escaping Update) async throws -> String
}
