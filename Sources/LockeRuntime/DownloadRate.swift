import Foundation

/// Samples monotonic time, independent of the wall clock and of bytes already
/// on disk. Very short bursts shouldn't make the time estimate jump.
public struct DownloadRate: Sendable {
    private var baseline: (bytes: Int64, time: TimeInterval)?
    private var average: Double?
    private var samples = 0
    private var lastChange: TimeInterval?
    private var lastBytes: Int64 = 0

    public init() {}

    public mutating func record(_ bytes: Int64, at now: TimeInterval) {
        if bytes < lastBytes { self = Self() }
        if lastChange == nil || bytes != lastBytes {
            lastChange = now
            lastBytes = bytes
        }
        guard let base = baseline else {
            baseline = (bytes, now)
            return
        }
        let elapsed = now - base.time
        guard elapsed >= 0.8 && bytes > base.bytes else { return }
        let speed = Double(bytes - base.bytes) / elapsed
        let weight = 1 - exp(-elapsed / 5)
        average = average.map { $0 + weight * (speed - $0) } ?? speed
        samples += 1
        baseline = (bytes, now)
    }

    public func stalled(at now: TimeInterval) -> Bool {
        guard let lastChange else { return false }
        return now - lastChange >= 8
    }

    public func bytesPerSecond(at now: TimeInterval) -> Double? {
        stalled(at: now) ? nil : average
    }

    public func secondsRemaining(total: Int64, at now: TimeInterval) -> Double? {
        guard samples >= 2, let speed = bytesPerSecond(at: now), speed > 0 else { return nil }
        return Double(max(0, total - lastBytes)) / speed
    }
}
