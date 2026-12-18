import Foundation
import LockeCore
import Testing
@testable import LockeRuntime

@Test func samplingEditsFollowOneModelAcrossRelaunchAndReset() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let installer = ModelDownload(folder: home.appendingPathComponent("Models"))
    let mlx = try #require(CatalogModel.all.first { $0.name == "Qwen3 0.6B" })
    let gguf = try #require(CatalogModel.all.first { $0.name == "Qwen4 35B A3B" })
    let model = Model(.mlx, installer.destination(mlx).path)
    let shard = Model(.gguf, installer.destination(gguf).path)
    let settings = ModelPreferences(profile: home)
    let input: [SamplingParameter: Double] = [
        .temperature: 0.32, .topP: 0.89, .topK: 0, .minP: 0.005, .presencePenalty: -0.1, .repeatPenalty: 1.06
    ]
    try await settings.save(input, for: mlx)
    let customized = try #require(await settings.sampling(for: model))
    for (parameter, expected) in input { #expect(customized[parameter] == expected) }
    #expect(await settings.sampling(for: shard) == gguf.sampling)
    #expect(await settings.sampling(for: Model(.gateway, model.identifier)) == nil)
    #expect(await settings.sampling(for: Model(.mlx, "/Other/" + mlx.filename)) == mlx.sampling)
    try await settings.save([.topP: 0.34], for: gguf)
    let reopened = ModelPreferences(profile: home)
    #expect(await reopened.sampling(for: model) == customized)
    #expect(await reopened.sampling(for: shard)?[.topP] == 0.34)
    try await reopened.save([:], for: mlx)
    let restored = ModelPreferences(profile: home)
    #expect(await restored.sampling(for: model) == mlx.sampling)
    #expect(await restored.sampling(for: shard)?[.topP] == 0.34)
    let data = try Data(contentsOf: home.appendingPathComponent("ModelSettings.json"))
    let file = try JSONDecoder().decode([String: [String: Double]].self, from: data)
    #expect(file == [gguf.id: ["topP": 0.34]])
}

@Test func invalidEditsAndWriteFailuresKeepPreviousSettings() async throws {
    let entry = try #require(CatalogModel.all.first)
    let settings = ModelPreferences()
    try await settings.save([.temperature: 0.4], for: entry)
    let invalid: [(SamplingParameter, Double)] = [
        (.temperature, .nan), (.temperature, 2.1), (.presencePenalty, -2.01), (.topK, 1.5),
        (.topK, 1001), (.topP, 0), (.minP, -0.1), (.repeatPenalty, 0.4)
    ]
    for (key, value) in invalid {
        await #expect(throws: LockeError.self) { try await settings.save([key: value], for: entry) }
    }
    #expect(await settings.settings(for: entry)[.temperature] == 0.4)
    let missing = ModelPreferences(profile: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    await #expect(throws: (any Error).self) { try await missing.save([.temperature: 0.4], for: entry) }
    #expect(await missing.settings(for: entry) == entry.sampling)
}

@Test func modelEstimatesSeparateQualityFromHardwareLimits() throws {
    let capacity = MacCapacity(memoryGB: 64, storageBytes: 500_000_000_000, appleSilicon: true)
    let catalog = ModelDownload(folder: FileManager.default.temporaryDirectory).catalog(on: capacity)
    let model = try #require(catalog.choices.first { $0.entry.name == "Gemma 4 12B" })
    let small = ModelEstimate(choice: model, capacity: capacity, hardware: .init(chip: "Apple M1", workingSet: nil))
    let large = ModelEstimate(choice: model, capacity: capacity, hardware: .init(chip: "Apple M5 Max", workingSet: nil))
    #expect(small.quality == large.quality)
    #expect(small.speed != large.speed)
    let unknown = ModelEstimate(choice: model, capacity: capacity, hardware: .init(chip: "Unknown", workingSet: nil))
    #expect(unknown.speed == .unknown)
    let limited = ModelEstimate.Hardware(chip: "Apple M5 Pro", workingSet: 4_000_000_000)
    #expect(ModelEstimate(choice: model, capacity: capacity, hardware: limited).speed == .constrained)
    let huge = try #require(catalog.choices.first { $0.fit == .insufficientMemory })
    let estimate = ModelEstimate(choice: huge, capacity: capacity, hardware: limited)
    #expect(estimate.speed == .unavailable)
    #expect(estimate.memoryFraction == 1)
    let routed = try #require(catalog.choices.first { $0.entry.name == "Qwen4 35B A3B" })
    #expect(ModelEstimate(choice: routed, capacity: capacity, hardware: .init(chip: "Apple M5 Pro", workingSet: nil)).speed == .fast)
    for entry in CatalogModel.all {
        for parameter in SamplingParameter.allCases { #expect(parameter.accepts(entry.sampling[parameter])) }
    }
}

@Test func liveWorkerReceivesEditsAndResetOnTheNextTurn() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let node = home.appendingPathComponent("node")
    // Capture the actual encoded request at the worker boundary without loading weights.
    let script = #"""
    #!/bin/sh
    while IFS= read -r line; do
        printf '%s' "$line" > "$0.request"
        printf '{"delta":"%s","done":true}\n' "$$"
    done
    """#
    try Data(script.utf8).write(to: node)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: node.path)
    let runtime = Runtime(directory: home, profile: home)
    let installer = ModelDownload(folder: home.appendingPathComponent("Models"))
    let entry = try #require(CatalogModel.all.first)
    let model = Model(entry.engine, installer.destination(entry).path)
    struct Request: Decodable { let sampling: CatalogModel.Sampling }
    func request() async throws -> (String, CatalogModel.Sampling) {
        let pid = try await runtime.complete(Turn(model: model, system: "Test", prompt: "Hello")) { _ in }
        let data = try Data(contentsOf: node.appendingPathExtension("request"))
        return (pid, try JSONDecoder().decode(Request.self, from: data).sampling)
    }
    do {
        let (pid, defaults) = try await request()
        #expect(defaults == entry.sampling)
        try await runtime.preferences.save([.temperature: 1.83, .repeatPenalty: 1.21], for: entry)
        let (sameWorker, changed) = try await request()
        #expect(sameWorker == pid)
        #expect(changed[.temperature] == 1.83 && changed[.repeatPenalty] == 1.21)
        try await runtime.preferences.save([:], for: entry)
        let (lastWorker, restored) = try await request()
        #expect(lastWorker == pid)
        #expect(restored == entry.sampling)
    } catch {
        await runtime.shutdown()
        throw error
    }
    await runtime.shutdown()
}
