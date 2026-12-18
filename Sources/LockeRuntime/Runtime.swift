import Foundation
import LockeCore

/// A single warm engine per application keeps unified-memory usage predictable.
public actor Runtime: Harness {
    private struct Request: Encodable {
        let model: Model
        let system: String
        let history: [Turn.Exchange]
        let prompt: String
        let sampling: CatalogModel.Sampling?
        let key: String?
    }
    private struct Event: Decodable {
        let delta: String?
        let error: String?
        let done: Bool?
        let pass: Int?
        let sample: ModelBenchmark.Sample?
        let enginePID: pid_t?
    }
    private struct BenchmarkRequest: Encodable {
        let benchmark = true
        let model: Model
        let sampling: CatalogModel.Sampling
    }
    private let directory: URL
    private var benchmarks: BenchmarkStore
    public nonisolated let preferences: ModelPreferences
    private var worker: Process?
    private var busy = false
    private var quitting = false

    public init(directory: URL, profile: URL? = nil) {
        self.directory = directory
        preferences = ModelPreferences(profile: profile)
        benchmarks = BenchmarkStore(profile: profile)
    }

    public static var executableFolders: [String] {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser.path
        var paths = [home + "/.local/bin",home + "/.antigravity/antigravity/bin",
                     "/opt/homebrew/bin","/usr/local/bin","/usr/bin","/bin"]
        let nvm = home + "/.nvm/versions/node"
        if let versions = try? manager.contentsOfDirectory(atPath: nvm) {
            for version in versions.sorted(by: { $0.localizedStandardCompare($1) == .orderedDescending })
            where version.first == "v" && !version.contains(":") {
                paths.append(nvm + "/" + version + "/bin")
            }
        }
        return paths
    }

    public static func validate(_ model: Model) throws {
        let fileManager = FileManager.default
        switch model.engine {
        case .gguf, .mlx:
            let path = model.identifier + (model.engine == .mlx ? "/config.json" : "")
            guard fileManager.isReadableFile(atPath: path) else {
                throw LockeError.invalid("Choose a readable model file or an MLX folder with a config.json.")
            }
        case .gateway:
            _ = try Gateway(model)
        case .venice:
            guard !model.identifier.isEmpty, try Keychain.read("Venice")?.isEmpty == false else {
                throw LockeError.invalid("Enter a Venice model name and API key.")
            }
        case .codex, .claude, .antigravity:
            let name = model.engine == .antigravity ? "agy" : model.engine.rawValue
            let app = model.engine == .codex ? "Codex" : model.engine == .claude ? "Claude Code" : "Antigravity"
            guard executableFolders.contains(where: { fileManager.isExecutableFile(atPath: $0 + "/" + name) }) else {
                throw LockeError.invalid("Install the official \(app) command-line app and sign in, or choose On this Mac.")
            }
        }
    }

    private func start() throws -> Process {
        if let worker, worker.isRunning { return worker }
        let process = Process()
        process.executableURL = directory.appendingPathComponent("node")
        process.arguments = [directory.appendingPathComponent("worker.mjs").path]
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let binaries = [directory.path] + Self.executableFolders
        process.environment = ["PATH":binaries.joined(separator:":"),"HOME":home,
                               "TMPDIR":NSTemporaryDirectory(),"LANG":"en_US.UTF-8"]
        process.standardInput = Pipe()
        process.standardOutput = Pipe()
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            throw LockeError.invalid("The runtime is missing. Open the complete Locke.app bundle.")
        }
        worker = process
        return process
    }

    public func complete(_ turn: Turn, update: @escaping Update) async throws -> String {
        while busy && !quitting { try await Task.sleep(for: .milliseconds(60)) }
        try Task.checkCancellation()
        guard !quitting else { throw CancellationError() }
        busy = true
        defer { busy = false }
        let key: String?
        switch turn.model.engine {
        case .gateway: key = try Keychain.read(Gateway(turn.model).account)
        case .venice: key = try Keychain.read("Venice")
        default: key = nil
        }
        if turn.model.engine == .venice && key == nil {
            throw LockeError.invalid("Add your Venice API key in Project settings.")
        }
        let request = Request(model: turn.model, system: turn.system, history: turn.history, prompt: turn.prompt,
                              sampling: await preferences.sampling(for: turn.model), key: key)
        let reply = try await exchange(request, update: update)
        guard !reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LockeError.invalid("The model returned an empty reply.")
        }
        return reply.text
    }

    public func lastBenchmark(for choice: ModelCatalog.Choice) async -> ModelBenchmark? {
        guard choice.installed, let sampling = await preferences.sampling(for: choice.model) else { return nil }
        let context = ModelBenchmark.Context(choice: choice, directory: directory, sampling: sampling)
        return benchmarks.result(for: choice.id, matching: context)
    }

    public func benchmark(_ choice: ModelCatalog.Choice,
                          progress: @escaping @Sendable (Int) async -> Void = { _ in }) async throws -> ModelBenchmark {
        guard !quitting else { throw CancellationError() }
        guard !busy else { throw LockeError.invalid("Wait for the current reply to finish, then try again.") }
        guard choice.installed, choice.fit.usable, choice.model.engine.local else {
            throw LockeError.invalid("Choose an installed model that fits this Mac.")
        }
        busy = true
        defer { busy = false }
        try Self.validate(choice.model)
        guard let sampling = await preferences.sampling(for: choice.model) else {
            throw LockeError.invalid("This model doesn’t support a speed test.")
        }
        let context = ModelBenchmark.Context(choice: choice, directory: directory, sampling: sampling)
        let request = BenchmarkRequest(model: choice.model, sampling: sampling)
        var details = BenchmarkDetails(entry: choice.entry, directory: directory, sampling: sampling)
        let reply = try await exchange(request, progress: progress)
        try Task.checkCancellation()
        details.finalThermalState = BenchmarkDetails.thermalState
        let result = ModelBenchmark(context: context, samples: reply.samples, measuredAt: Date(), details: details)
        try benchmarks.save(result, for: choice.id)
        return result
    }

    private func exchange(_ request: some Encodable & Sendable, update: @escaping Update = { _ in },
                          progress: @escaping @Sendable (Int) async -> Void = { _ in })
        async throws -> (text: String, samples: [ModelBenchmark.Sample]) {
        try Task.checkCancellation()
        guard !quitting else { throw CancellationError() }
        let process = try start()
        guard let input = process.standardInput as? Pipe, let output = process.standardOutput as? Pipe else {
            throw LockeError.invalid("Couldn’t open the runtime connection.")
        }
        return try await withTaskCancellationHandler {
            do {
                var data = try JSONEncoder().encode(request)
                data.append(10)
                try input.fileHandleForWriting.write(contentsOf: data)
                var answer = ""
                var samples: [ModelBenchmark.Sample] = []
                var last = ContinuousClock.now
                for try await line in output.fileHandleForReading.bytes.lines {
                    try Task.checkCancellation()
                    let event = try JSONDecoder().decode(Event.self, from: Data(line.utf8))
                    if let error = event.error { throw LockeError.invalid(error) }
                    if let pass = event.pass { await progress(pass) }
                    if var sample = event.sample {
                        sample.footprintBytes = event.enginePID.flatMap(BenchmarkDetails.footprint)
                        samples.append(sample)
                    }
                    if let delta = event.delta {
                        answer += delta
                        if last.duration(to: .now) > .milliseconds(45) {
                            await update(answer)
                            last = .now
                        }
                    }
                    if event.done == true { return (answer, samples) }
                }
                throw LockeError.invalid("The engine stopped. Send your message again to restart it.")
            } catch {
                if worker === process { worker = nil }
                Self.stop(process)
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    public func shutdown() {
        quitting = true
        if let worker { Self.stop(worker) }
        worker = nil
    }

    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        let grouped = getpgid(pid) == pid && pid != getpgrp()
        if grouped { kill(-pid, SIGTERM) } else { process.terminate() }
        for _ in 0..<40 where process.isRunning { Thread.sleep(forTimeInterval: 0.05) }
        if grouped { kill(-pid, SIGKILL) }
        else if process.isRunning { kill(pid, SIGKILL) }
    }
}
