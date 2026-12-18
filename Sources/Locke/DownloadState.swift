import Foundation
import Observation
import LockeCore
import LockeRuntime

/// A single transfer, shared by onboarding, project settings and chat.
@MainActor @Observable
final class DownloadState {
    enum Status: Equatable {
        case active, pausing, paused, failed(String), ready
    }

    let choice: ModelCatalog.Choice
    private let installer: ModelDownload
    private let finish: @MainActor (Model?) -> Void
    @ObservationIgnored private var work: Task<Void, Never>?
    private(set) var status: Status = .active
    private(set) var progress: DownloadProgress
    private(set) var rate = DownloadRate()

    init(choice: ModelCatalog.Choice, installer: ModelDownload, finish: @escaping @MainActor (Model?) -> Void) {
        self.choice = choice
        self.installer = installer
        self.finish = finish
        progress = .init(phase: .connecting, bytes: choice.partialBytes, total: choice.entry.bytes)
    }

    var canPause: Bool {
        status == .active && progress.phase != .installing && progress.phase != .verifying
    }

    var percentage: String {
        if progress.bytes == 0 { return "0%" }
        if progress.bytes == progress.total { return "100%" }
        if progress.fraction < 0.001 { return "<0.1%" }
        return String(format: "%.1f%%", floor(progress.fraction * 1000) / 10)
    }

    var menuSummary: String {
        let label: String
        switch status {
        case .paused, .pausing: label = "Paused"
        case .failed: label = "Download interrupted"
        case .ready: label = "Ready"
        case .active:
            switch progress.phase {
            case .connecting: label = "Connecting"
            case .downloading: label = "Downloading \(percentage)"
            case .retrying: label = "Reconnecting"
            case .verifying: label = "Checking \(percentage)"
            case .installing: label = "Finishing setup"
            }
        }
        return choice.entry.name + " · " + label
    }

    func start() {
        guard work == nil else { return }
        status = .active
        rate = DownloadRate()
        let entry = choice.entry
        progress = .init(phase: .connecting, bytes: installer.partialBytes(for: entry), total: entry.bytes)
        work = Task {
            defer { work = nil }
            do {
                let (updates, sink) = AsyncStream<DownloadProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
                let observer = Task {
                    for await update in updates {
                        guard status == .active else { break }
                        if update.phase != progress.phase { rate = DownloadRate() }
                        if update.phase == .downloading || update.phase == .verifying {
                            rate.record(update.bytes, at: ProcessInfo.processInfo.systemUptime)
                        }
                        progress = update
                    }
                }
                defer { sink.finish(); observer.cancel() }
                let model = try await installer.install(entry, allowLowMemory: choice.fit == .insufficientMemory) {
                    sink.yield($0)
                }
                try Task.checkCancellation()
                try Runtime.validate(model)
                status = .ready
                progress = .init(phase: .installing, bytes: entry.bytes, total: entry.bytes)
                try await Task.sleep(for: .milliseconds(750))
                finish(model)
            } catch {
                progress = .init(phase: .connecting, bytes: installer.partialBytes(for: entry), total: entry.bytes)
                if Task.isCancelled {
                    status = .paused
                } else if (error as NSError).code == NSFileWriteOutOfSpaceError {
                    status = .failed("Your Mac is out of space. Free up some storage, then try again.")
                } else {
                    status = .failed(error.localizedDescription)
                }
            }
        }
    }

    func pause() {
        guard canPause else { return }
        status = .pausing
        work?.cancel()
    }

    func leave(discard: Bool) {
        guard work == nil else { return }
        do {
            if discard { try installer.discardPartial(choice.entry) }
            finish(nil)
        } catch {
            status = .failed("Couldn’t remove the partial download. Check your storage and try again.")
        }
    }

    func shutdown() async {
        work?.cancel()
        await work?.value
    }
}
