import CryptoKit
import Foundation
import Testing
import os
@testable import LockeRuntime

private final class FixtureServer: URLProtocol, @unchecked Sendable {
    static let content = Data(repeating: 0x71, count: 1_000_000)
    static let requests = OSAllocatedUnfairLock(initialState: [String: [String]]())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let name = url.lastPathComponent
        let range = request.value(forHTTPHeaderField: "Range")
        let attempt = Self.requests.withLock {
            $0[name, default: []].append(range ?? "full")
            return $0[name]!.count
        }
        let resume = range == "bytes=300000-" && name != "ignore.gguf"
        var headers = ["Content-Length": resume ? "700000" : "1000000"]
        if resume {
            let start = name == "invalid.gguf" ? 20 : 300000
            headers["Content-Range"] = "bytes \(start)-999999/1000000"
        }
        let response = HTTPURLResponse(url: url, statusCode: resume ? 206 : 200, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if (name == "pause.gguf" || name == "retry.gguf") && attempt == 1 {
            client?.urlProtocol(self, didLoad: Self.content.prefix(300_000))
            if name == "retry.gguf" {
                // Close early after returning valid bytes. The receiver must
                // detect the short body and resume at the actual file length.
                client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        let body = resume ? Data(Self.content.dropFirst(300_000)) : Self.content
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private struct Fixture {
    let installer = ModelDownload(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let model: CatalogModel
    var configuration: URLSessionConfiguration {
        let value = URLSessionConfiguration.ephemeral
        value.protocolClasses = [FixtureServer.self]
        return value
    }
    var file: URL { installer.stagingDirectory(model).appendingPathComponent(model.filename) }

    init(_ name: String, badHash: Bool = false) {
        let hash = SHA256.hash(data: FixtureServer.content).map { String(format: "%02x", $0) }.joined()
        let file = CatalogModel.File(name: name, bytes: Int64(FixtureServer.content.count), sha256: badHash ? "bad" : hash)
        model = CatalogModel(provider: "Test", name: "Test", releaseDate: "2026-01-01", summary: "",
                             minimumGB: 1, comfortableGB: 1, engine: .gguf, sampling: CatalogModel.all[0].sampling,
                             repository: "test/fixture", quantization: "Q4_K_M",
                             revision: "a", upstream: nil, files: [file])
    }
    func partial() throws {
        try FileManager.default.createDirectory(at: installer.stagingDirectory(model), withIntermediateDirectories: true)
        try FixtureServer.content.prefix(300_000).write(to: file)
    }
    func clean() { try? FileManager.default.removeItem(at: installer.folder) }
}

@Test(.timeLimit(.minutes(1)))
func cancellationKeepsProgressAndResumesAfterRelaunch() async throws {
    let fixture = Fixture("pause.gguf")
    defer { fixture.clean() }
    let installer = fixture.installer
    let model = fixture.model
    let transfer = Task { try await installer.install(model, configuration: fixture.configuration) { _ in } }
    defer { transfer.cancel() }
    for _ in 0..<200 where installer.partialBytes(for: model) == 0 {
        try await Task.sleep(for: .milliseconds(10))
    }
    transfer.cancel()
    _ = await transfer.result
    let next = ModelDownload(folder: installer.folder)
    #expect(next.partialBytes(for: model) == 300_000)
    #expect(!FileManager.default.fileExists(atPath: next.destination(model).path))
    let events = OSAllocatedUnfairLock(initialState: [DownloadProgress]())
    let result = try await next.install(model, configuration: fixture.configuration) { event in
        events.withLock { $0.append(event) }
    }
    #expect(result.identifier == next.destination(model).path)
    #expect(try Data(contentsOf: next.destination(model)) == FixtureServer.content)
    #expect(FixtureServer.requests.withLock { $0["pause.gguf"] } == ["full", "bytes=300000-"])
    #expect(next.partialBytes(for: model) == 0)
    let updates = events.withLock { $0 }
    #expect(updates.first?.bytes == 300_000)
    #expect(updates.contains { $0.phase == .verifying && $0.fraction == 1 })
    #expect(updates.last?.phase == .installing)
}

@Test func unexpectedRangePreservesPartialAndDiscardOnlyRemovesStaging() async throws {
    let fixture = Fixture("invalid.gguf")
    defer { fixture.clean() }
    try fixture.partial()
    let installer = fixture.installer
    let target = installer.destination(fixture.model)
    try Data("old".utf8).write(to: target)
    await #expect(throws: (any Error).self) {
        try await installer.install(fixture.model, configuration: fixture.configuration) { _ in }
    }
    #expect(installer.partialBytes(for: fixture.model) == 300_000)
    try installer.discardPartial(fixture.model)
    #expect(installer.partialBytes(for: fixture.model) == 0)
    #expect(try Data(contentsOf: target) == Data("old".utf8))
}

@Test func fullResponseSafelyReplacesPartial() async throws {
    let fixture = Fixture("ignore.gguf")
    defer { fixture.clean() }
    try fixture.partial()
    _ = try await fixture.installer.install(fixture.model, configuration: fixture.configuration) { _ in }
    #expect(try Data(contentsOf: fixture.installer.destination(fixture.model)) == FixtureServer.content)
}

@Test func catalogCountsOnlyBytesStillNeededOnDisk() throws {
    let fixture = Fixture("capacity.gguf")
    defer { fixture.clean() }
    let installer = fixture.installer
    let entry = try #require(CatalogModel.all.first { $0.engine == .gguf && $0.files.count == 2 })
    let space = entry.requiredSpace - 300_000
    let mac = MacCapacity(memoryGB: entry.comfortableGB, storageBytes: space, appleSilicon: true)
    #expect(installer.catalog(on: mac).choices.first { $0.id == entry.id }?.fit == .insufficientStorage)
    let stage = installer.stagingDirectory(entry)
    try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
    try Data(count: 300_000).write(to: stage.appendingPathComponent(entry.files[0].filename))
    let resumed = try #require(installer.catalog(on: mac).choices.first { $0.id == entry.id })
    #expect(resumed.fit == .comfortable)
    #expect(!resumed.installed)
    #expect(resumed.partialBytes == 300_000)
    #expect(resumed.remainingBytes == entry.bytes - 300_000)
}

@Test func badChecksumCannotBeInstalledOrResumed() async throws {
    let fixture = Fixture("bad.gguf", badHash: true)
    defer { fixture.clean() }
    await #expect(throws: (any Error).self) {
        try await fixture.installer.install(fixture.model, configuration: fixture.configuration) { _ in }
    }
    #expect(fixture.installer.partialBytes(for: fixture.model) == 0)
    #expect(!FileManager.default.fileExists(atPath: fixture.installer.destination(fixture.model).path))
}

@Test func transientFailureRetriesFromLastWrite() async throws {
    let fixture = Fixture("retry.gguf")
    defer { fixture.clean() }
    _ = try await fixture.installer.install(fixture.model, configuration: fixture.configuration) { _ in }
    let requests = FixtureServer.requests.withLock { $0["retry.gguf"] }
    #expect(requests == ["full", "bytes=300000-"])
}

@Test func rateIgnoresSavedBytesAndStopsEstimatingDuringStalls() {
    var rate = DownloadRate()
    rate.record(8000, at: 0)
    rate.record(8100, at: 1)
    #expect(rate.secondsRemaining(total: 10_000, at: 1) == nil)
    rate.record(8200, at: 2)
    #expect(rate.bytesPerSecond(at: 2) == 100)
    #expect(rate.secondsRemaining(total: 10_000, at: 2) == 18)
    #expect(rate.secondsRemaining(total: 10_000, at: 11) == nil)
    rate.record(20, at: 12)
    #expect(rate.bytesPerSecond(at: 12) == nil)
}
