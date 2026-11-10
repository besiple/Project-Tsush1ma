import Foundation
import Darwin
import MachO
import UIKit
import os

struct SystemMetrics: Codable {
    let timestamp: String
    let bundleIdentifier: String
    let osVersion: String
    let machine: String
    let kernelRelease: String
    let kernelVersion: String
    let pageSizeBytes: Int
    let physicalMemoryMB: UInt64
    let availableJetsamMB: Double
    let appFootprintMB: Double
    let appResidentMB: Double
    let appVirtualMB: Double
    let loadedImageCount: Int
    let thermalState: String
    let lowPowerMode: Bool
}

struct DyldImageEntry: Identifiable, Hashable {
    let id: Int
    let path: String
    let name: String
    let isSystem: Bool
}

struct SandboxCheckEntry: Identifiable, Codable {
    var id: String { "\(label):\(path)" }
    let label: String
    let path: String
    let exists: Bool
    let readable: Bool
    let writable: Bool
}

struct LogLine: Identifiable {
    let id = UUID()
    let time: String
    let category: String
    let message: String
}

private struct FullTelemetryExport: Codable {
    let metrics: SystemMetrics
    let sandboxChecks: [SandboxCheckEntry]
    let dyldCount: Int
    let appImages: [String]
    let systemImages: [String]
}

@MainActor
final class TelemetryService: ObservableObject {
    @Published private(set) var metrics: SystemMetrics?
    @Published private(set) var dyldImages: [DyldImageEntry] = []
    @Published private(set) var sandboxChecks: [SandboxCheckEntry] = []
    @Published private(set) var logs: [LogLine] = []
    @Published private(set) var lastDocsSyncTime: String = "-"
    @Published var heartbeatEnabled = false {
        didSet { updateHeartbeatTimer() }
    }
    @Published var keepScreenAwake = false {
        didSet { UIApplication.shared.isIdleTimerDisabled = keepScreenAwake }
    }

    private let subsystem = Bundle.main.bundleIdentifier ?? "dev.besiple.altworld"
    private lazy var diagLogger = Logger(subsystem: subsystem, category: "diag")
    private lazy var dyldLogger = Logger(subsystem: subsystem, category: "dyld")
    private var heartbeatTimer: Timer?

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    init() {
        refreshAll(emitToUSB: true)
    }

    deinit {
        heartbeatTimer?.invalidate()
    }

    func refreshAll(emitToUSB: Bool) {
        let snap = collectSystemMetrics()
        self.metrics = snap
        self.dyldImages = collectDyldImages()
        self.sandboxChecks = collectSandboxChecks()

        if emitToUSB {
            emitSnapshotToUSB(snap)
        } else {
            persistDocumentsSnapshot(metrics: snap)
        }
    }

    func emitSnapshotToUSB(_ snap: SystemMetrics? = nil) {
        let current = snap ?? collectSystemMetrics()
        self.metrics = current

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(current),
           let json = String(data: data, encoding: .utf8) {
            diagLogger.notice("SNAPSHOT \(json, privacy: .public)")
            NSLog("[AltWorld] SNAPSHOT %@", json)
            appendConsole(category: "diag", message: "USB <- \(json)")
        }
        persistDocumentsSnapshot(metrics: current)
    }

    func emitDyldSummaryToUSB(filter: String) {
        let matched = dyldImages.filter {
            filter.isEmpty ||
            $0.name.localizedCaseInsensitiveContains(filter) ||
            $0.path.localizedCaseInsensitiveContains(filter)
        }
        let sample = matched.prefix(25).map(\.path).joined(separator: "; ")
        let msg = "DYLD_FILTER[\(filter.isEmpty ? "*" : filter)] count=\(matched.count)/\(dyldImages.count): \(sample)"
        dyldLogger.notice("\(msg, privacy: .public)")
        NSLog("[AltWorld] %@", msg)
        appendConsole(category: "dyld", message: "Sent \(matched.count) image paths to USB & Documents")
        persistDocumentsSnapshot()
    }

    func emitCustomMarker(_ tag: String) {
        let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        diagLogger.notice("MARKER \(clean, privacy: .public)")
        NSLog("[AltWorld] MARKER %@", clean)
        appendConsole(category: "marker", message: clean)
        persistDocumentsSnapshot()
    }

    func exportJSONString() -> String {
        guard let current = metrics ?? Optional(collectSystemMetrics()) else { return "{}" }
        let appImgs = dyldImages.filter { !$0.isSystem }.map(\.path)
        let sysImgs = dyldImages.filter { $0.isSystem }.map(\.path)
        let payload = FullTelemetryExport(
            metrics: current,
            sandboxChecks: sandboxChecks,
            dyldCount: dyldImages.count,
            appImages: appImgs,
            systemImages: sysImgs
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(payload),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    private func persistDocumentsSnapshot(metrics overrideMetrics: SystemMetrics? = nil) {
        if let overrideMetrics {
            self.metrics = overrideMetrics
        }
        guard let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }

        let jsonStr = exportJSONString()
        try? jsonStr.data(using: .utf8)?.write(to: docsURL.appendingPathComponent("telemetry.json"), options: .atomic)

        let dyldText = dyldImages
            .map { "\($0.id)\t\($0.isSystem ? "SYS" : "APP")\t\($0.path)" }
            .joined(separator: "\n") + "\n"
        try? dyldText.data(using: .utf8)?.write(to: docsURL.appendingPathComponent("dyld_images.txt"), options: .atomic)

        let logText = logs.reversed()
            .map { "[\($0.time)] [\($0.category)] \($0.message)" }
            .joined(separator: "\n") + "\n"
        try? logText.data(using: .utf8)?.write(to: docsURL.appendingPathComponent("session.log"), options: .atomic)

        lastDocsSyncTime = Self.shortTimeFormatter.string(from: Date())
    }

    private func updateHeartbeatTimer() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        if heartbeatEnabled {
            appendConsole(category: "timer", message: "USB heartbeat ON (5s)")
            emitSnapshotToUSB()
            heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.emitSnapshotToUSB()
                }
            }
        } else {
            appendConsole(category: "timer", message: "USB heartbeat OFF")
            persistDocumentsSnapshot()
        }
    }

    private func appendConsole(category: String, message: String) {
        let ts = Self.shortTimeFormatter.string(from: Date())
        logs.insert(LogLine(time: ts, category: category, message: message), at: 0)
        if logs.count > 150 {
            logs.removeLast(logs.count - 150)
        }
    }

    private func collectSystemMetrics() -> SystemMetrics {
        let proc = ProcessInfo.processInfo

        var uts = utsname()
        uname(&uts)
        let machine = Self.cString(from: uts.machine)
        let release = Self.cString(from: uts.release)
        let version = Self.cString(from: uts.version)

        var vmInfo = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }

        let mb = 1024.0 * 1024.0
        let footprintMB = (kr == KERN_SUCCESS) ? Double(vmInfo.phys_footprint) / mb : 0
        let residentMB = (kr == KERN_SUCCESS) ? Double(vmInfo.resident_size) / mb : 0
        let virtualMB = (kr == KERN_SUCCESS) ? Double(vmInfo.virtual_size) / mb : 0
        let availJetsamMB = Double(os_proc_available_memory()) / mb

        let thermal: String
        switch proc.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }

        return SystemMetrics(
            timestamp: Self.isoFormatter.string(from: Date()),
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "unknown",
            osVersion: proc.operatingSystemVersionString,
            machine: machine,
            kernelRelease: release,
            kernelVersion: version,
            pageSizeBytes: Int(sysconf(_SC_PAGESIZE)),
            physicalMemoryMB: proc.physicalMemory / (1024 * 1024),
            availableJetsamMB: (availJetsamMB * 100).rounded() / 100,
            appFootprintMB: (footprintMB * 100).rounded() / 100,
            appResidentMB: (residentMB * 100).rounded() / 100,
            appVirtualMB: (virtualMB * 100).rounded() / 100,
            loadedImageCount: Int(_dyld_image_count()),
            thermalState: thermal,
            lowPowerMode: proc.isLowPowerModeEnabled
        )
    }

    private func collectDyldImages() -> [DyldImageEntry] {
        let count = Int(_dyld_image_count())
        var result: [DyldImageEntry] = []
        result.reserveCapacity(count)

        for idx in 0..<count {
            guard let cStr = _dyld_get_image_name(UInt32(idx)) else { continue }
            let path = String(cString: cStr)
            let name = URL(fileURLWithPath: path).lastPathComponent
            let isSys = path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/Developer/")
            result.append(DyldImageEntry(id: idx, path: path, name: name, isSystem: isSys))
        }
        return result
    }

    private func collectSandboxChecks() -> [SandboxCheckEntry] {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? "-"
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?.path ?? "-"

        let targets: [(String, String)] = [
            ("App Bundle", Bundle.main.bundlePath),
            ("Home Container", NSHomeDirectory()),
            ("Documents", docs),
            ("Caches", caches),
            ("Temporary", NSTemporaryDirectory()),
            ("SystemVersion.plist", "/System/Library/CoreServices/SystemVersion.plist"),
            ("dyld", "/usr/lib/dyld"),
            ("/private/var/mobile", "/private/var/mobile")
        ]

        return targets.map { label, path in
            SandboxCheckEntry(
                label: label,
                path: path,
                exists: fm.fileExists(atPath: path),
                readable: fm.isReadableFile(atPath: path),
                writable: fm.isWritableFile(atPath: path)
            )
        }
    }

    private static func cString<T>(from tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let prefix = bytes.prefix { $0 != 0 }
            return String(decoding: prefix, as: UTF8.self)
        }
    }
}
