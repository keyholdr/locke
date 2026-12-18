import CryptoKit
import Foundation
import IOKit
import LockeCore

/// Local provenance for an explicit speed test. Never serialize this file as
/// a network request. Any future contribution needs a separate allowlist.
struct BenchmarkDetails: Codable, Sendable {
    let repository: String
    let upstream: String?
    let quantization: String
    let modelBytes: Int64
    let manifestSHA256: String
    let recommendedSettings: Bool
    let engineVersion: String?
    let appVersion: String?
    let macOS: String
    let cpuCores: Int
    let gpuCores: Int?
    let lowPowerMode: Bool
    let initialThermalState: String?
    var finalThermalState: String?

    init(entry: CatalogModel, directory: URL, sampling: CatalogModel.Sampling) {
        repository = entry.repository
        upstream = entry.upstream
        quantization = entry.quantization
        modelBytes = entry.bytes
        // Identify the exact file set, including tokenizer and template, without
        // reopening multi-GB weights or storing paths from the user's Mac.
        let manifest = entry.files.map(\.sha256).sorted().joined(separator: "\n")
        manifestSHA256 = SHA256.hash(data: Data(manifest.utf8)).map { String(format: "%02x", $0) }.joined()
        recommendedSettings = sampling == entry.sampling
        let versions = directory.appendingPathComponent("Engines/EngineVersions.json")
        let data = try? Data(contentsOf: versions)
        engineVersion = data.flatMap {
            try? JSONDecoder().decode([String: String].self, from: $0)[entry.engine.rawValue]
        }
        appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let process = ProcessInfo.processInfo
        let os = process.operatingSystemVersion
        macOS = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        cpuCores = process.processorCount
        gpuCores = Self.gpuCoreCount()
        lowPowerMode = process.isLowPowerModeEnabled
        initialThermalState = Self.thermalState
    }

    static var thermalState: String? {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: nil
        }
    }

    private static func gpuCoreCount() -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            let value = IORegistryEntryCreateCFProperty(device, "gpu-core-count" as CFString,
                                                        kCFAllocatorDefault, 0)?.takeRetainedValue()
            if let count = value as? NSNumber, count.intValue > 0 { return count.intValue }
        }
        return nil
    }

    /// Snapshot of the inference process after a pass, distinct from the
    /// MLX allocator peak. Missing OS counters must never fail a speed test.
    static func footprint(of pid: pid_t) -> UInt64? {
        guard pid > 0 else { return nil }
        var usage = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return status == 0 && usage.ri_phys_footprint > 0 ? usage.ri_phys_footprint : nil
    }
}
