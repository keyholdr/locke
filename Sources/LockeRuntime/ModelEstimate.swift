import Foundation
import Metal

/// Qualitative guidance for a short, single-user chat. Never a measured throughput.
public struct ModelEstimate: Sendable {
    public struct Hardware: Sendable {
        public let chip: String
        let workingSet: UInt64?

        public static let current: Hardware = {
            let gpu = MTLCreateSystemDefaultDevice()
            return Hardware(chip: gpu?.name ?? "This Mac", workingSet: gpu?.recommendedMaxWorkingSetSize)
        }()

        // Conservative bandwidth classes in GB/s. Chip names don't distinguish
        // every GPU bin, so use the slower class for models with several options.
        var bandwidth: Double? {
            switch chip {
            case "Apple M1": 68
            case "Apple M2", "Apple M3": 100
            case "Apple M4": 120
            case "Apple M5", "Apple M3 Pro": 150
            case "Apple M1 Pro", "Apple M2 Pro": 200
            case "Apple M4 Pro": 270
            case "Apple M5 Pro", "Apple M3 Max": 300
            case "Apple M1 Max", "Apple M2 Max", "Apple M4 Max": 400
            case "Apple M5 Max": 460
            case "Apple M1 Ultra", "Apple M2 Ultra", "Apple M3 Ultra": 800
            default: nil
            }
        }
    }

    public enum Speed: Sendable {
        case fast, steady, slower, constrained, unavailable, unknown
    }

    public let speed: Speed
    public let quality: String
    public let chip: String
    public let memoryFraction: Double

    public init(choice: ModelCatalog.Choice, capacity: MacCapacity, hardware: Hardware = .current) {
        let entry = choice.entry
        chip = hardware.chip
        memoryFraction = min(1, Double(entry.minimumGB) / Double(max(1, capacity.memoryGB)))
        // Ordinal bands for everyday work. Hardware changes speed and fit,
        // but does not increase the capability of the same model weights.
        switch entry.rank?.position {
        case .some(1...9): quality = "Excellent"
        case .some(10...20): quality = "Strong"
        case .some(21...31): quality = "Everyday"
        case .some: quality = "Basic"
        case nil: quality = "Unranked"
        }
        guard choice.fit.usable else { speed = .unavailable; return }
        if choice.fit == .limited || (hardware.workingSet.map { $0 > 0 && Double(entry.bytes) > Double($0) * 0.9 } ?? false) {
            speed = .constrained
            return
        }
        guard let bandwidth = hardware.bandwidth else { speed = .unknown; return }
        // Dense decoding reads most weights each step. For routed models
        // allow roughly one byte per active parameter including routing overhead.
        // The entire model still counts against the memory budget above.
        let sizeGB = Double(entry.bytes) / 1e9
        let work = min(sizeGB, entry.activeBillions ?? sizeGB)
        switch bandwidth / max(0.1, work) {
        case 45...: speed = .fast
        case 15...: speed = .steady
        default: speed = .slower
        }
    }
}
