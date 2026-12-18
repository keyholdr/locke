import Foundation
import os

public struct DownloadProgress: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case connecting, downloading, retrying, verifying, installing
    }

    public let phase: Phase
    public let bytes: Int64
    public let total: Int64
    public var fraction: Double { total > 0 ? min(1, Double(bytes) / Double(total)) : 0 }

    public init(phase: Phase, bytes: Int64, total: Int64) {
        self.phase = phase
        self.bytes = bytes
        self.total = total
    }
}

/// Stream to the revision's staging directory, so a pause or quit doesn't depend
/// on the lifetime of a URLSession temporary file. Only the session's serial
/// delegate queue touches the file handle and mutable counters.
private final class FileReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let file: FileHandle
    let size: Int64
    let progress: @Sendable (Int64) -> Void
    let completion: CheckedContinuation<Void, Error>
    private var offset: Int64
    private var lastUpdate: TimeInterval = 0
    private var failure: Error?

    init(file: FileHandle, offset: Int64, size: Int64, progress: @escaping @Sendable (Int64) -> Void,
         completion: CheckedContinuation<Void, Error>) {
        self.file = file
        self.offset = offset
        self.size = size
        self.progress = progress
        self.completion = completion
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            switch http.statusCode {
            case 206:
                guard http.value(forHTTPHeaderField: "Content-Range") == "bytes \(offset)-\(size - 1)/\(size)" else {
                    throw URLError(.badServerResponse)
                }
            case 200:
                // Some mirrors ignore Range. Never append a full response to a partial file.
                guard response.expectedContentLength < 0 || response.expectedContentLength == size else {
                    throw URLError(.badServerResponse)
                }
                if offset != 0 {
                    try file.truncate(atOffset: 0)
                    offset = 0
                    progress(0)
                }
            case 408, 429, 500...599: throw URLError(.resourceUnavailable)
            default: throw URLError(.badServerResponse)
            }
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard Int64(data.count) <= size - offset else { throw URLError(.badServerResponse) }
            try file.write(contentsOf: data)
            offset += Int64(data.count)
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastUpdate >= 0.2 || offset == size {
                progress(offset)
                lastUpdate = now
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = failure ?? error {
            completion.resume(throwing: error)
        } else if offset < size {
            completion.resume(throwing: URLError(.networkConnectionLost))
        } else {
            completion.resume()
        }
    }
}

struct ModelTransfer {
    let session: URLSession
    let url: URL
    let destination: URL
    let size: Int64

    func fetch(progress: @escaping @Sendable (Int64) -> Void) async throws {
        if !FileManager.default.fileExists(atPath: destination.path) {
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        let offset = Int64(try file.seekToEnd())
        if offset == size { return }
        guard offset < size else { throw URLError(.badServerResponse) }
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }

        // Register and cancel under the same lock, including cancellation before
        // resume(). Wait for didComplete before another transfer can open the file.
        let active = OSAllocatedUnfairLock<URLSessionDataTask?>(initialState: nil)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
                active.withLock { [request] current in
                    guard !Task.isCancelled else {
                        completion.resume(throwing: CancellationError())
                        return
                    }
                    let task = session.dataTask(with: request)
                    task.delegate = FileReceiver(file: file, offset: offset, size: size,
                                                 progress: progress, completion: completion)
                    current = task
                    task.resume()
                }
            }
        } onCancel: {
            active.withLock { $0?.cancel() }
        }
    }
}
