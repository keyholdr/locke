import Foundation
import LockeCore
import Testing
@testable import LockeRuntime

private struct BenchmarkFixture {
    let folder: URL
    let choice: ModelCatalog.Choice

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let installer = ModelDownload(folder: folder.appendingPathComponent("Models"))
        let entry = try #require(CatalogModel.all.first { $0.engine == .mlx })
        let path = installer.destination(entry)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: path.appendingPathComponent("config.json"))
        choice = .init(entry: entry, model: Model(.mlx, path.path), installed: true, fit: .comfortable)
    }

    func mockWorker(_ script: String) throws {
        let node = folder.appendingPathComponent("node")
        try Data(("#!/bin/sh\n" + script).utf8).write(to: node)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: node.path)
    }
}

@Test func benchmarkPersistsOnlyValidCompleteTimings() async throws {
    let fixture = try BenchmarkFixture()
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    let choice = fixture.choice
    let context = ModelBenchmark.Context(choice: choice, directory: fixture.folder, sampling: choice.entry.sampling)
    let sample = ModelBenchmark.Sample(tokens: 64, milliseconds: 250)
    var store = BenchmarkStore(profile: fixture.folder)
    for invalid in [[sample], [sample, sample, .init(tokens: 0, milliseconds: 20)],
                    [sample, sample, .init(tokens: 64, milliseconds: 0)]] {
        let result = ModelBenchmark(context: context, samples: invalid, measuredAt: Date())
        #expect(throws: LockeError.self) { try store.save(result, for: choice.id) }
    }
    #expect(store.result(for: choice.id, matching: context) == nil)
    let result = ModelBenchmark(context: context, samples: [sample, sample, .init(tokens: 32, milliseconds: 500)], measuredAt: Date())
    try store.save(result, for: choice.id)
    let restored = BenchmarkStore(profile: fixture.folder)
    #expect(restored.result(for: choice.id, matching: context)?.tokensPerSecond == 160)
    #expect(restored.result(for: "other", matching: context) == nil)
    try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: choice.model.identifier)
    let changed = ModelBenchmark.Context(choice: choice, directory: fixture.folder, sampling: choice.entry.sampling)
    #expect(restored.result(for: choice.id, matching: changed) == nil)
}

@Test func benchmarkArchiveMigratesWithoutInventingMetadataAndBoundsRetests() throws {
    let fixture = try BenchmarkFixture()
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    let choice = fixture.choice
    let file = fixture.folder.appendingPathComponent("ModelBenchmarks.json")
    let context = ModelBenchmark.Context(choice: choice, directory: fixture.folder, sampling: choice.entry.sampling)
    let samples = Array(repeating: ModelBenchmark.Sample(tokens: 64, milliseconds: 200), count: 3)
    let legacy = ModelBenchmark(context: context, samples: samples, measuredAt: .distantPast)
    try JSONEncoder().encode([choice.id: legacy, "other": legacy]).write(to: file)
    var store = BenchmarkStore(profile: fixture.folder)
    let migrated = try #require(store.result(for: choice.id, matching: context))
    #expect(migrated.details == nil)
    #expect(migrated.samples.first?.footprintBytes == nil)
    var custom = choice.entry.sampling
    custom.temperature += 0.1
    let changed = ModelBenchmark.Context(choice: choice, directory: fixture.folder, sampling: custom)
    let retest = ModelBenchmark(context: changed, samples: samples, measuredAt: Date())
    try store.save(retest, for: choice.id)
    #expect(BenchmarkStore(profile: fixture.folder).result(for: choice.id, matching: context) != nil)
    for _ in 1...BenchmarkStore.historyLimit {
        try store.save(retest, for: choice.id)
    }
    let reopened = BenchmarkStore(profile: fixture.folder)
    #expect(reopened.result(for: choice.id, matching: changed)?.measuredAt == retest.measuredAt)
    #expect(reopened.result(for: choice.id, matching: context) == nil)
    #expect(reopened.result(for: "other", matching: context)?.measuredAt == .distantPast)
}

@Test func benchmarkArchivePreservesUnreadableOrNewerFiles() throws {
    let fixture = try BenchmarkFixture()
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    let choice = fixture.choice
    let file = fixture.folder.appendingPathComponent("ModelBenchmarks.json")
    let context = ModelBenchmark.Context(choice: choice, directory: fixture.folder, sampling: choice.entry.sampling)
    let samples = Array(repeating: ModelBenchmark.Sample(tokens: 64, milliseconds: 250), count: 3)
    let result = ModelBenchmark(context: context, samples: samples, measuredAt: Date())
    for data in [Data("corrupt".utf8), Data(#"{"schemaVersion":99,"results":{}}"#.utf8)] {
        try data.write(to: file)
        var store = BenchmarkStore(profile: fixture.folder)
        #expect(throws: LockeError.self) { try store.save(result, for: choice.id) }
        #expect(try Data(contentsOf: file) == data)
    }
}

@Test func benchmarkUsesCurrentProfileAndLeavesChatAvailable() async throws {
    let fixture = try BenchmarkFixture()
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    try fixture.mockWorker(#"""
    while IFS= read -r line; do
        case "$line" in
        *'"benchmark":true'*)
            printf '%s' "$line" > "$0.request"
            echo '{"pass":1}'
            for time in 500 600 400; do
                printf '{"enginePID":%d,"sample":{"tokens":64,"milliseconds":%d,"inputTokens":24,"evaluatedTokens":24,"promptMilliseconds":5,"mlxPeakBytes":1000}}\n' "$$" "$time"
            done
            echo '{"done":true}' ;;
        *) echo '{"delta":"hello","done":true}' ;;
        esac
    done
    """#)
    let engines = fixture.folder.appendingPathComponent("Engines")
    try FileManager.default.createDirectory(at: engines, withIntermediateDirectories: true)
    try Data(#"{"mlx":"mlx@1 mlx-lm@2","gguf":"llama.cpp@3"}"#.utf8)
        .write(to: engines.appendingPathComponent("EngineVersions.json"))
    let runtime = Runtime(directory: fixture.folder, profile: fixture.folder)
    let choice = fixture.choice
    let uninstalled = ModelCatalog.Choice(entry: choice.entry, model: choice.model, installed: false, fit: .comfortable)
    await #expect(throws: LockeError.self) { try await runtime.benchmark(uninstalled) }
    #expect(await runtime.lastBenchmark(for: choice) == nil)
    do {
        try await runtime.preferences.save([.temperature: 0.4], for: choice.entry)
        let result = try await runtime.benchmark(choice)
        #expect(result.tokensPerSecond == 128)
        let data = try Data(contentsOf: fixture.folder.appendingPathComponent("node.request"))
        let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(request.keys) == ["benchmark", "model", "sampling"])
        #expect((request["sampling"] as? [String: Double])?["temperature"] == 0.4)
        let turn = Turn(model: choice.model, system: "Test", prompt: "Hi")
        let answer = try await runtime.complete(turn) { _ in }
        #expect(answer == "hello")
    } catch {
        await runtime.shutdown()
        throw error
    }
    await runtime.shutdown()
    let reopened = Runtime(directory: fixture.folder, profile: fixture.folder)
    let restored = try #require(await reopened.lastBenchmark(for: choice))
    #expect(restored.tokensPerSecond == 128)
    let details = try #require(restored.details)
    #expect(details.repository == choice.id)
    #expect(details.upstream == choice.entry.upstream)
    #expect(details.quantization == choice.entry.quantization)
    #expect(details.manifestSHA256.count == 64)
    #expect(details.modelBytes == choice.entry.bytes)
    #expect(details.engineVersion == "mlx@1 mlx-lm@2")
    #expect(!details.recommendedSettings)
    #expect(details.cpuCores > 0)
    #expect(restored.samples.allSatisfy { $0.inputTokens == 24 && $0.evaluatedTokens == 24 &&
        $0.promptMilliseconds == 5 && $0.mlxPeakBytes == 1000 })
    #expect(BenchmarkDetails.footprint(of: -1) == nil)
    let json = try String(contentsOf: fixture.folder.appendingPathComponent("ModelBenchmarks.json"), encoding: .utf8)
    for excluded in [fixture.folder.path, "enginePID", "history", "\"prompt\"", "hello", "node.request"] {
        #expect(!json.contains(excluded))
    }
    try await reopened.preferences.save([:], for: choice.entry)
    #expect(await reopened.lastBenchmark(for: choice) == nil)
}

@Test func cancelledSpeedTestDoesNotPersistAPartialResult() async throws {
    let fixture = try BenchmarkFixture()
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    try fixture.mockWorker(#"""
    IFS= read -r line
    echo '{"pass":0}'
    IFS= read -r wait
    """#)
    let runtime = Runtime(directory: fixture.folder, profile: fixture.folder)
    let running = Task {
        try await runtime.benchmark(fixture.choice) { _ in
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    await #expect(throws: CancellationError.self) { try await running.value }
    #expect(await runtime.lastBenchmark(for: fixture.choice) == nil)
    await runtime.shutdown()
}
