import Foundation
import CryptoKit
import LockeCore

public struct ModelDownload: Sendable {
    let folder: URL
    public init(folder: URL) { self.folder = folder }

    private func root(_ entry: CatalogModel) -> URL {
        folder.appendingPathComponent(entry.filename, isDirectory: entry.folderInstall)
    }

    func destination(_ entry: CatalogModel) -> URL {
        // llama.cpp opens the first part and locates the remaining shards beside it.
        let target = root(entry)
        return entry.engine == .gguf && entry.folderInstall ? target.appendingPathComponent(entry.files[0].filename) : target
    }

    private func installed(_ entry: CatalogModel) -> Bool {
        let root = root(entry)
        return entry.files.allSatisfy { file in
            let url = entry.folderInstall ? root.appendingPathComponent(file.filename) : root
            let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isReadableKey])
            return info?.isRegularFile == true && info?.isReadable == true && Int64(info?.fileSize ?? 0) == file.bytes
        }
    }

    public func catalog() -> ModelCatalog {
        catalog(on: MacCapacity.current(at: folder))
    }

    func catalog(on mac: MacCapacity) -> ModelCatalog {
        let entries = CatalogModel.all + CatalogModel.previous.filter(installed)
        return ModelCatalog(capacity: mac, choices: entries.map { entry in
            let cached = installed(entry)
            let partial = cached ? 0 : partialBytes(for: entry)
            let fit = ModelCatalog.fit(entry, on: mac, installed: cached, partialBytes: partial)
            return .init(entry: entry, model: Model(entry.engine, destination(entry).path), installed: cached,
                         fit: fit, partialBytes: partial)
        })
    }

    // Reuse only bytes belonging to the exact pinned release. The final model
    // path is untouched until every file has passed verification.
    func stagingDirectory(_ entry: CatalogModel) -> URL {
        let identity = entry.repository + "@" + entry.revision
        let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(".download-" + digest, isDirectory: true)
    }

    private func length(_ url: URL) -> Int64 {
        let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        return info?.isRegularFile == true ? Int64(info?.fileSize ?? 0) : 0
    }

    public func partialBytes(for entry: CatalogModel) -> Int64 {
        let stage = stagingDirectory(entry)
        guard FileManager.default.fileExists(atPath: stage.path) else { return 0 }
        return entry.files.reduce(0) { bytes, file in
            let count = length(stage.appendingPathComponent(file.filename))
            return bytes + (count <= file.bytes ? count : 0)
        }
    }

    private func lockFolder() throws -> Int32 {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw LockeError.invalid("Another download is active. Try again when it finishes.")
        }
        return fd
    }

    public func discardPartial(_ entry: CatalogModel) throws {
        let stage = stagingDirectory(entry)
        guard FileManager.default.fileExists(atPath: stage.path) else { return }
        let fd = try lockFolder()
        defer { close(fd) }
        try FileManager.default.removeItem(at: stage)
    }

    public func install(_ entry: CatalogModel, allowLowMemory: Bool = false,
                        progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> Model {
        try await install(entry, allowLowMemory: allowLowMemory, configuration: .ephemeral, progress: progress)
    }

    func install(_ entry: CatalogModel, allowLowMemory: Bool = false, configuration: URLSessionConfiguration,
                 progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> Model {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = try lockFolder()
        defer { close(fd) }
        let target = root(entry)
        let model = Model(entry.engine, destination(entry).path)
        let cached = installed(entry)
        let partial = cached ? 0 : partialBytes(for: entry)
        let fit = ModelCatalog.fit(entry, on: MacCapacity.current(at: folder), installed: cached, partialBytes: partial)
        guard fit.usable || (allowLowMemory && fit == .insufficientMemory) else {
            let choice = ModelCatalog.Choice(entry: entry, model: model, installed: cached, fit: fit, partialBytes: partial)
            throw LockeError.invalid(entry.name + " · " + choice.guidance + ". Choose another model.")
        }
        if cached { return model }

        let stage = stagingDirectory(entry)
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer {
            // Keep interrupted transfers, but never leave empty staging folders.
            if partialBytes(for: entry) == 0 { try? manager.removeItem(at: stage) }
        }
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let total = entry.bytes
        var received = partial
        progress(.init(phase: .connecting, bytes: received, total: total))
        for file in entry.files {
            try Task.checkCancellation()
            let path = stage.appendingPathComponent(file.filename)
            let existing = length(path)
            if existing == file.bytes { continue }
            if existing > file.bytes { try manager.removeItem(at: path) }
            let otherBytes = received - (existing > file.bytes ? 0 : existing)
            let transfer = ModelTransfer(session: session, url: entry.url(for: file), destination: path, size: file.bytes)
            for attempt in 0...3 {
                do {
                    try await transfer.fetch { bytes in
                        progress(.init(phase: .downloading, bytes: otherBytes + bytes, total: total))
                    }
                    break
                } catch let error as URLError {
                    try Task.checkCancellation()
                    let transient: Set<URLError.Code> = [.timedOut, .cannotFindHost, .cannotConnectToHost,
                        .networkConnectionLost, .dnsLookupFailed, .notConnectedToInternet, .resourceUnavailable]
                    guard transient.contains(error.code) else {
                        throw LockeError.invalid("The download source didn’t send the expected file. Please try again.")
                    }
                    guard attempt < 3 else {
                        throw LockeError.invalid("The connection was interrupted. Check your internet connection and try again.")
                    }
                    progress(.init(phase: .retrying, bytes: otherBytes + length(path), total: total))
                    try await Task.sleep(for: .seconds(2 << attempt))
                }
            }
            received = otherBytes + file.bytes
        }

        var checked: Int64 = 0
        progress(.init(phase: .verifying, bytes: 0, total: total))
        for file in entry.files {
            try Task.checkCancellation()
            let path = stage.appendingPathComponent(file.filename)
            do {
                try Self.verify(path, expected: file) { bytes in
                    progress(.init(phase: .verifying, bytes: checked + bytes, total: total))
                }
            } catch let error as LockeError {
                try manager.removeItem(at: path)
                throw error
            }
            checked += file.bytes
        }
        try Task.checkCancellation()
        progress(.init(phase: .installing, bytes: total, total: total))
        let ready = entry.folderInstall ? stage : stage.appendingPathComponent(entry.filename)
        if manager.fileExists(atPath: target.path) {
            _ = try manager.replaceItemAt(target, withItemAt: ready)
        } else {
            try manager.moveItem(at: ready, to: target)
        }
        return model
    }

    static func verify(_ url: URL, expected: CatalogModel.File, progress: (Int64) -> Void = { _ in }) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var bytes: Int64 = 0
        var lastUpdate = ProcessInfo.processInfo.systemUptime
        while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
            bytes += Int64(block.count)
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastUpdate >= 0.2 || bytes == expected.bytes {
                progress(bytes)
                lastUpdate = now
            }
        }
        guard bytes == expected.bytes,
              hash.finalize().map({ String(format: "%02x", $0) }).joined() == expected.sha256 else {
            throw LockeError.invalid("Part of the download didn’t match the original. Try again to replace that part.")
        }
    }
}
