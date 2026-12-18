import Foundation
import Testing
import LockeCore
@testable import LockeRuntime

struct RuntimeTests {
    @Test func webSourcesAreBoundedAndLinkable() throws {
        let response = Data(#"{"results":[{"url":"file:///private/file","title":"Skip"},{"url":"https://example.com/a","title":"Read","text":"An excerpt"}]}"#.utf8)
        let text = try WebSearch.excerpts(response)
        #expect(text == "Read\nhttps://example.com/a\nAn excerpt")
    }
    @Test func rejectCorruptDownload() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not a model".utf8).write(to: url)
        let expected = CatalogModel.File(name: "test", bytes: 11, sha256: String(repeating: "0", count: 64))
        #expect(throws: LockeError.self) { try ModelDownload.verify(url, expected: expected) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOCKE_RUNTIME"] != nil))
    func bundledInference() async throws {
        let env = ProcessInfo.processInfo.environment
        let path = try #require(env["LOCKE_RUNTIME"])
        let file = try #require(env["LOCKE_MODEL"])
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: profile) }
        let runtime = Runtime(directory: URL(fileURLWithPath: path), profile: profile)
        do {
            let model = Model(file.hasSuffix(".gguf") ? .gguf : .mlx, file)
            let folder = URL(fileURLWithPath: file).deletingLastPathComponent()
            if let choice = ModelDownload(folder: folder).catalog().choices.first(where: {
                $0.model.identifier == file && $0.installed && $0.fit.usable
            }) {
                let result = try await runtime.benchmark(choice)
                #expect(result.valid)
                #expect(result.details?.engineVersion != nil)
                #expect(result.details?.recommendedSettings == true)
                if model.engine == .mlx {
                    #expect(result.samples.allSatisfy { ($0.mlxPeakBytes ?? 0) > 0 })
                }
                #expect(await runtime.lastBenchmark(for: choice)?.tokensPerSecond == result.tokensPerSecond)
            }
            for prompt in ["What is two plus two? Answer with just the digit.", "Reply with the number 4."] {
                let result = try await runtime.complete(Turn(model: model, system: "Be concise.", prompt: prompt)) { _ in }
                #expect(result.contains("4"))
            }
            let inFlight = Task {
                try await runtime.complete(Turn(model: model, system: "You are a writer.",
                                                prompt: "Write a 1000-word story.")) { _ in }
            }
            try await Task.sleep(for: .milliseconds(120))
            inFlight.cancel()
            await #expect(throws: CancellationError.self) { try await inFlight.value }
        } catch {
            await runtime.shutdown()
            throw error
        }
        await runtime.shutdown()
    }
}
