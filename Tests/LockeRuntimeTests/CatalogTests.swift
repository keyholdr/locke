import Foundation
import Testing
import LockeCore
@testable import LockeRuntime

private func capacity(_ memory: Int, free: Int64 = 100_000_000_000, arm: Bool = true) -> MacCapacity {
    MacCapacity(memoryGB: memory, storageBytes: free, appleSilicon: arm)
}

private func temporaryInstaller() -> ModelDownload {
    ModelDownload(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
}

@Test func catalogHasDistinctPinnedDownloads() throws {
    let entries = CatalogModel.all + CatalogModel.previous
    #expect(Set(entries.map(\.id)).count == entries.count)
    #expect(Set(entries.map(\.filename)).count == entries.count)
    #expect(Set(entries.map(\.engine)) == [.gguf, .mlx])
    for entry in entries {
        #expect(!entry.provider.isEmpty)
        #expect(!entry.quantization.isEmpty)
        #expect(entry.releaseDate.count == 10)
        #expect((try? Date(entry.releaseDate, strategy: .iso8601.year().month().day())) != nil)
        #expect(Set(entry.files.map(\.filename)).count == entry.files.count)
        #expect(entry.comfortableGB >= entry.minimumGB)
        #expect(entry.revision.count == 40)
        #expect(entry.revision.allSatisfy { $0.isHexDigit })
        #expect(!entry.files.isEmpty)
        if entry.engine == .gguf {
            #expect(entry.files.allSatisfy { $0.filename.hasSuffix(".gguf") })
            if entry.files.count > 1 {
                for (index, file) in entry.files.enumerated() {
                    #expect(file.filename.hasSuffix(String(format: "-%05d-of-%05d.gguf", index + 1, entry.files.count)))
                }
            }
        } else {
            let names = Set(entry.files.map(\.name))
            #expect(names.isSuperset(of: ["config.json", "tokenizer.json", "tokenizer_config.json"]))
            #expect(names.contains { $0.hasSuffix(".safetensors") })
        }
        for file in entry.files {
            #expect(file.name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.hasPrefix(".") && !$0.isEmpty
            })
            #expect(file.bytes > 0)
            #expect(file.sha256.count == 64 && file.sha256.allSatisfy(\.isHexDigit))
            #expect(entry.url(for: file).absoluteString == "https://huggingface.co/\(entry.repository)/resolve/\(entry.revision)/\(file.name)")
        }
    }
}

@Test func localSamplingMatchesEveryInstalledPathIncludingShards() throws {
    let installer = temporaryInstaller()
    for entry in CatalogModel.all + CatalogModel.previous {
        let model = Model(entry.engine, installer.destination(entry).path)
        let sampling = try #require(CatalogModel.sampling(for: model))
        #expect(sampling == entry.sampling)
        #expect((0...2).contains(sampling.temperature))
        #expect((0...1).contains(sampling.min_p))
        #expect((0...1000).contains(sampling.top_k))
        #expect(sampling.top_p > 0 && sampling.top_p <= 1)
        #expect((0...2).contains(sampling.presence_penalty ?? 0))
        #expect((0.5...2).contains(sampling.repeat_penalty ?? 1))
    }
    let qwen = try #require(CatalogModel.sampling(for: Model(.mlx, "/Models/Qwen3-0.6B-4bit")))
    #expect(qwen.temperature == 0.7 && qwen.top_p == 0.8 && qwen.top_k == 20)
    #expect(qwen.presence_penalty == 1.5)
    let gemma = try #require(CatalogModel.sampling(for: Model(.mlx, "/Models/gemma-4-e2b-it-4bit")))
    #expect(gemma.temperature == 1 && gemma.top_p == 0.95 && gemma.top_k == 64)
    #expect(CatalogModel.sampling(for: Model(.mlx, "/Models/Unknown-Qwen3-0.6B-4bit")) == nil)
    #expect(CatalogModel.sampling(for: Model(.gateway, "Qwen3-0.6B-4bit")) == nil)
}

@Test func catalogExplainsMemoryAndSpaceLimits() throws {
    let installer = temporaryInstaller()
    let eight = installer.catalog(on: capacity(8))
    #expect(eight.recommended?.entry.name == "Qwen3.5 2B")
    #expect(eight.choices.first { $0.entry.name == "Qwen3.5 4B" }?.fit == .limited)
    #expect(eight.choices.first { $0.entry.name == "Qwen3.8 27B" }?.fit == .insufficientMemory)
    #expect(installer.catalog(on: capacity(12)).recommended?.entry.name == "Qwen3.5 4B")
    #expect(installer.catalog(on: capacity(16)).recommended?.entry.name == "Qwen3.5 9B")
    #expect(installer.catalog(on: capacity(32)).recommended?.entry.name == "Qwen3.8 27B")
    #expect(installer.catalog(on: capacity(48)).recommended?.entry.name == "Qwen3.8 27B")
    let large = installer.catalog(on: capacity(64))
    #expect(large.recommended?.entry.name == "Qwen4 35B A3B")
    #expect(large.recommended?.model.engine == .gguf)
    let tightDisk = installer.catalog(on: capacity(64, free: 25_000_000_000))
    #expect(tightDisk.recommended?.entry.name == "Qwen3.8 27B")
    let lowDisk = installer.catalog(on: capacity(32, free: 750_000_000))
    #expect(lowDisk.recommended?.entry.name == "Qwen3 0.6B")
    let full = installer.catalog(on: capacity(32, free: 10))
    #expect(full.recommended == nil)
    #expect(full.choices.allSatisfy { $0.fit == .insufficientStorage && !$0.fit.usable })
    let incompatible = installer.catalog(on: capacity(32, arm: false))
    #expect(incompatible.recommended == nil)
    #expect(incompatible.choices.allSatisfy { $0.fit == .unsupported })
}

@Test func modelRankComesBeforeFormatAndInstallation() throws {
    let mac = capacity(64)
    let choices = temporaryInstaller().catalog(on: mac).choices
    let qwen4 = try #require(choices.first { $0.entry.name == "Qwen4 35B A3B" })
    let earlier = try #require(choices.first { $0.entry.name == "Qwen3.8 27B" })
    let installed = ModelCatalog.Choice(entry: earlier.entry, model: earlier.model, installed: true, fit: .comfortable)
    #expect(ModelCatalog(capacity: mac, choices: [installed, qwen4]).recommended?.id == qwen4.id)

    // Simulate a future compatible MLX conversion of the same upstream model.
    let entry = qwen4.entry
    let mlx = CatalogModel(provider: entry.provider, name: entry.name, releaseDate: entry.releaseDate,
                           summary: entry.summary, minimumGB: entry.minimumGB, comfortableGB: entry.comfortableGB,
                           engine: .mlx, sampling: entry.sampling, repository: "fixture/mlx",
                           quantization: earlier.entry.quantization, revision: entry.revision,
                           upstream: entry.upstream, files: earlier.entry.files)
    let alternative = ModelCatalog.Choice(entry: mlx, model: Model(.mlx, "fixture"), installed: false, fit: .comfortable)
    for variants in [[qwen4, alternative], [alternative, qwen4]] {
        #expect(ModelCatalog(capacity: mac, choices: variants).recommended?.id == alternative.id)
    }
    let tooBig = ModelCatalog.Choice(entry: mlx, model: alternative.model, installed: false, fit: .insufficientStorage)
    #expect(ModelCatalog(capacity: mac, choices: [tooBig, qwen4]).recommended?.id == qwen4.id)
}

@Test func mistralNanoIsAvailableWithoutDisplacingQwenOn64GB() throws {
    let installer = temporaryInstaller()
    let mac = installer.catalog(on: capacity(64))
    let nano = try #require(mac.results(provider: "Mistral AI", query: "5 nano").first)
    #expect(nano.entry.name == "Mistral 5 Nano")
    #expect(nano.entry.rank?.reference?.lastPathComponent == "mistral-5-0-nano")
    #expect(nano.entry.files.count == 2)
    #expect(nano.entry.engine == .gguf)
    #expect(nano.fit == .limited)
    #expect(mac.recommended?.entry.name == "Qwen4 35B A3B")
    #expect(installer.catalog(on: capacity(96)).recommended?.id == nano.id)
    #expect(installer.catalog(on: capacity(96, free: 50_000_000_000)).recommended?.entry.name == "Qwen4 35B A3B")
}

@Test func catalogFiltersByFitWithoutChangingRanks() throws {
    let installer = temporaryInstaller()
    let catalog = installer.catalog(on: capacity(64, free: 800_000_000_000))
    let visible = catalog.results(provider: nil, query: "")
    let all = catalog.results(provider: nil, query: "", includeUnavailable: true)
    #expect(visible.map(\.id) == all.filter { $0.fit.usable }.map(\.id))
    #expect(visible.first?.entry.name == "Mistral 5 Nano")
    #expect(visible.first?.fit == .limited)
    #expect(visible.first?.entry.rank?.position == 2)
    #expect(catalog.recommended?.entry.name == "Qwen4 35B A3B")
    #expect(catalog.results(provider: "DeepSeek", query: "4.1").isEmpty)
    #expect(catalog.results(provider: "DeepSeek", query: "4.1", includeUnavailable: true).count == 1)
    for mac in [capacity(64, free: 1), capacity(64, arm: false)] {
        let unavailable = installer.catalog(on: mac)
        #expect(unavailable.results(provider: nil, query: "").isEmpty)
        #expect(unavailable.results(provider: nil, query: "", includeUnavailable: true).count == all.count)
    }
}

@Test func labAndFamilySearchKeepCatalogOrder() throws {
    let catalog = temporaryInstaller().catalog(on: capacity(32))
    let all = catalog.results(provider: nil, query: "", includeUnavailable: true)
    #expect(Set(catalog.providers) == ["Alibaba", "DeepSeek", "Google DeepMind", "Hugging Face", "Meta",
                                      "Microsoft", "MiniMax", "Mistral AI", "NVIDIA", "OpenAI", "Thinking Machines Lab", "Z.ai"])
    let qwen = catalog.results(provider: "Alibaba", query: "", includeUnavailable: true)
    #expect(!qwen.isEmpty)
    #expect(qwen.map(\.id) == all.filter { $0.entry.name.hasPrefix("Qwen") }.map(\.id))
    for term in ["qwen", "alibaba"] {
        #expect(catalog.results(provider: nil, query: term, includeUnavailable: true).map(\.id) == qwen.map(\.id))
    }
    #expect(CatalogModel.previous.filter { $0.name.hasPrefix("Qwen") }.allSatisfy { $0.provider == "Alibaba" })
    let gemma = catalog.results(provider: "Google DeepMind", query: "gemma")
    #expect(!gemma.isEmpty)
    let search = catalog.results(provider: nil, query: "inkling", includeUnavailable: true)
    #expect(search.map(\.entry.name) == ["Inkling 2 Small", "Inkling 2 Mini"])
    for rows in [all, qwen, gemma, search] {
        let positions = rows.compactMap { $0.entry.rank?.position }
        #expect(positions == positions.sorted())
    }
}

@Test func everyCurrentReleaseHasAnIndependentRankAndTraceableBasis() throws {
    let catalog = temporaryInstaller().catalog(on: capacity(64, free: 500_000_000_000))
    let ranked = catalog.results(provider: nil, query: "", includeUnavailable: true)
    let releases = Set(CatalogModel.all.compactMap(\.upstream))
    #expect(releases.count == CatalogModel.rankedCount)
    let positions = ranked.compactMap { $0.entry.rank?.position }
    #expect(positions == positions.sorted())
    #expect(Set(positions) == Set(1...releases.count))
    for choice in ranked {
        let rank = try #require(choice.entry.rank)
        if rank.basis == .editorial {
            #expect(rank.reference == nil)
        } else {
            #expect(rank.reference?.scheme == "https")
            #expect(rank.reference?.host == "artificialanalysis.ai")
            #expect(rank.reference?.path.hasPrefix("/models/") == true)
        }
    }
    let qwen = catalog.results(provider: "Alibaba", query: "35B", includeUnavailable: true)
    #expect(qwen.first?.entry.rank?.reference?.lastPathComponent == "qwen4-35b-a3b")
    #expect(qwen.last?.entry.rank?.basis == .progress)
    #expect(catalog.recommended?.id == ranked.first { $0.fit == .comfortable }?.id)
    #expect(catalog.recommended?.entry.name == "Qwen4 35B A3B")
    #expect(temporaryInstaller().catalog(on: capacity(512, free: 500_000_000_000))
        .recommended?.entry.name == "DeepSeek V4.1 Flash 1214")
}

@Test func browsingIncludesLargeModelsAndRespectsProviderAndSearch() throws {
    let installer = temporaryInstaller()
    let catalog = installer.catalog(on: capacity(64, free: 800_000_000_000))
    let all = catalog.results(provider: nil, query: "", includeUnavailable: true)
    #expect(all.count == CatalogModel.all.count)
    #expect(all.first?.entry.rank?.position == 1)
    let grouped = catalog.providers.flatMap { catalog.results(provider: $0, query: "", includeUnavailable: true) }
    #expect(Set(grouped.map(\.id)) == Set(all.map(\.id)))
    #expect(catalog.results(provider: "Thinking Machines Lab", query: "inkling 2", includeUnavailable: true).count == 2)
    #expect(catalog.results(provider: "Google DeepMind", query: "inkling").isEmpty)
    #expect(catalog.results(provider: "Thinking Machines Lab", query: "MINI").first?.fit == .comfortable)
    let deepSeek = try #require(catalog.results(provider: nil, query: "deepseek 4.1 gguf", includeUnavailable: true).first)
    #expect(deepSeek.fit == .insufficientMemory)
    #expect(deepSeek.id != catalog.recommended?.id)
    #expect(deepSeek.entry.upstream == "deepseek-ai/DeepSeek-V4.1-Flash-1214")
    #expect(ModelCatalog.fit(deepSeek.entry, on: capacity(64), installed: false) == .insufficientStorage)
    #expect(ModelCatalog.fit(deepSeek.entry, on: capacity(384), installed: true) == .limited)
}

@Test func installedSectionRespectsSearchFitAndRank() throws {
    let mac = capacity(64)
    let catalog = temporaryInstaller().catalog(on: mac)
    #expect(catalog.sections(query: "")[.installed] == nil)

    func installed(_ name: String) throws -> ModelCatalog.Choice {
        let choice = try #require(catalog.choices.first { $0.entry.name == name })
        return .init(entry: choice.entry, model: choice.model, installed: true,
                     fit: ModelCatalog.fit(choice.entry, on: mac, installed: true))
    }
    let gemma = try installed("Gemma 4 31B")
    let qwen = try installed("Qwen4 35B A3B")
    let large = try installed("DeepSeek V4.1 Flash 1214")
    let other = try #require(catalog.choices.first { $0.entry.name == "Qwen3.8 27B" })
    let mixed = ModelCatalog(capacity: mac, choices: [gemma, other, large, qwen])
    let sections = mixed.sections(query: "")
    #expect(sections[.installed]?.map(\.id) == [qwen.id, gemma.id])
    #expect(sections[.lab("Alibaba")]?.map(\.id) == [qwen.id, other.id])
    #expect(mixed.sections(query: "qwen")[.installed]?.map(\.id) == [qwen.id])
    #expect(mixed.sections(query: "deepseek")[.installed]?.isEmpty == true)
    #expect(mixed.sections(query: "", includeUnavailable: true)[.installed]?.map(\.id) == [large.id, qwen.id, gemma.id])
}

@Test func splitGGUFNeedsAllShardsAndOpensTheFirst() throws {
    let installer = temporaryInstaller()
    let entry = try #require(CatalogModel.all.first { $0.engine == .gguf && $0.files.count == 2 })
    let first = installer.destination(entry)
    #expect(first.lastPathComponent == entry.files[0].filename)
    #expect(first.deletingLastPathComponent().lastPathComponent == entry.filename)
    try FileManager.default.createDirectory(at: first.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: installer.folder) }
    for file in entry.files {
        let partial = installer.catalog(on: capacity(64))
        #expect(partial.choices.first { $0.id == entry.id }?.installed == false)
        #expect(partial.sections(query: "", includeUnavailable: true)[.installed] == nil)
        let url = first.deletingLastPathComponent().appendingPathComponent(file.filename)
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(file.bytes))
        try handle.close()
    }
    let catalog = installer.catalog(on: capacity(64, free: 0))
    #expect(catalog.choice(for: Model(.gguf, first.path))?.installed == true)
    #expect(catalog.sections(query: "", includeUnavailable: true)[.installed]?.map(\.id) == [entry.id])
}

@Test func modelNamesStaySeparateFromWhereTheyRun() throws {
    let catalog = temporaryInstaller().catalog(on: capacity(16))
    for choice in catalog.choices {
        #expect(catalog.displayName(for: choice.model) == choice.entry.name)
    }
    let file = Model(.gguf, "/models/My_Model-1.7B-Q4_K_M.gguf")
    let folder = Model(.mlx, "/models/Model-2.5-4bit")
    #expect(catalog.displayName(for: file) == "My Model-1.7B")
    #expect(catalog.displayName(for: folder) == "Model-2.5")
    let gateway = try Gateway(address: "http://localhost:1234/v1", identifier: "project-model").model
    let venice = Model(.venice, "project-model")
    #expect(catalog.displayName(for: gateway) == "project-model")
    #expect(catalog.displayName(for: venice) == catalog.displayName(for: gateway))
    #expect(gateway.destinationName == "localhost:1234")
    #expect(!gateway.engine.local && !gateway.sharesDestination(with: venice))
    #expect(catalog.displayName(for: Model(.claude)) == "Claude")
    #expect(catalog.displayName(for: Model(.codex)) == "ChatGPT")
}

@Test func catalogRecognizesExistingDownloadsAndRejectsPartialMLX() throws {
    let installer = temporaryInstaller()
    try FileManager.default.createDirectory(at: installer.folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: installer.folder) }
    let starter = try #require(CatalogModel.previous.first { $0.name == "Qwen3 1.7B" })
    #expect(!installer.catalog(on: capacity(64)).choices.contains { $0.id == starter.id })
    let file = installer.destination(starter)
    #expect(file.lastPathComponent == "Qwen3-1.7B-Q4_K_M.gguf")
    try Data().write(to: file)
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: UInt64(starter.bytes))
    try handle.close()
    let cached = installer.catalog(on: capacity(64, free: 0))
    #expect(cached.choice(for: Model(.gguf, file.path))?.installed == true)
    #expect(cached.recommended == nil)
    let mlx = try #require(CatalogModel.all.first { $0.engine == .mlx })
    let folder = installer.destination(mlx)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: folder.appendingPathComponent("config.json"))
    #expect(installer.catalog(on: capacity(32)).choices.first { $0.id == mlx.id }?.installed == false)
}

@Test func gatewayNormalizesAndProtectsCredentials() throws {
    let first = try Gateway(address: " HTTPS://EXAMPLE.org:443/ ", identifier: " chat ")
    let second = try Gateway(address: "https://example.org/v1/chat/completions/", identifier: "chat")
    #expect(first.model == second.model)
    #expect(first.account == second.account)
    #expect(first.model.identifier == "chat")
    #expect(first.model.baseURL == "https://example.org/v1")
    #expect(try Gateway(address: "http://localhost:1234", identifier: "x").model.baseURL == "http://localhost:1234/v1")
    #expect(try Gateway(address: "http://127.0.0.1:8080/api/v1", identifier: "x").model.baseURL == "http://127.0.0.1:8080/api/v1")
    #expect(try Gateway(address: "https://example.org/different", identifier: "x").account != first.account)
    let original = try JSONDecoder().decode(Model.self, from: Data(#"{"engine":"codex","identifier":""}"#.utf8))
    #expect(original == Model(.codex))
    for address in ["http://example.org", "http://localhost.example.org", "https://u:p@host", "file:///path",
                    "https://example.org/?key=secret", "https://example.org/a#b", "https://example.org:99999"] {
        #expect(throws: LockeError.self) { try Gateway(address: address, identifier: "example") }
    }
    #expect(throws: LockeError.self) { try Gateway(address: "https://example.org", identifier: " ") }
    #expect(throws: LockeError.self) { try Runtime.validate(Model(.gateway, "chat")) }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LOCKE_TEST_DOWNLOAD"] == "1"))
func installSmallestCatalogModel() async throws {
    let installer = temporaryInstaller()
    defer { try? FileManager.default.removeItem(at: installer.folder) }
    let entry = try #require(CatalogModel.all.min { $0.bytes < $1.bytes })
    let model = try await installer.install(entry) { _ in }
    try Runtime.validate(model)
    #expect(installer.catalog().choice(for: model)?.installed == true)
    let cached = try await installer.install(entry) { _ in Issue.record("Re-downloaded an installed model") }
    #expect(cached == model)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LOCKE_TEST_DOWNLOAD"] == "1"))
func mlxStagingRequiresEveryFileToVerify() async throws {
    let installer = temporaryInstaller()
    defer { try? FileManager.default.removeItem(at: installer.folder) }
    let mlx = try #require(CatalogModel.previous.first { $0.engine == .mlx })
    // Exercise the multi-file transfer using just two small, pinned metadata files.
    let config = try #require(mlx.files.first { $0.name == "config.json" })
    let tokens = try #require(mlx.files.first { $0.name == "added_tokens.json" })
    func fixture(_ second: CatalogModel.File) -> CatalogModel {
        CatalogModel(provider: "Test", name: "Fixture", releaseDate: mlx.releaseDate, summary: "",
                     minimumGB: 1, comfortableGB: 1,
                     engine: .mlx, sampling: mlx.sampling, repository: mlx.repository,
                     quantization: mlx.quantization, revision: mlx.revision,
                     upstream: nil, files: [config, second])
    }
    let bad = fixture(.init(name: tokens.name, bytes: tokens.bytes, sha256: config.sha256))
    await #expect(throws: LockeError.self) { try await installer.install(bad) { _ in } }
    // A bad file is removed, while the other part can be rechecked on retry.
    #expect(installer.partialBytes(for: bad) == config.bytes)
    #expect(!FileManager.default.fileExists(atPath: installer.destination(bad).path))
    let model = try await installer.install(fixture(tokens)) { _ in }
    #expect(model.engine == .mlx)
    let files = try FileManager.default.contentsOfDirectory(atPath: model.identifier)
    #expect(Set(files) == [config.name, tokens.name])
    #expect(installer.catalog().choice(for: model) == nil)
}
