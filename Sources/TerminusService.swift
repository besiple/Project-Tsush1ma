import Combine
import Darwin
import Foundation
import os

@MainActor
final class TerminusService: ObservableObject {
    @Published private(set) var profileName: String?
    @Published private(set) var isRunning = false
    @Published private(set) var didPass = false
    @Published private(set) var summary: String?
    @Published private(set) var errorText: String?
    @Published private(set) var logText = ""
    @Published private(set) var lastRunTime = "-"

    let machine: String
    let build: String

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.besiple.altworld",
                                category: "terminus")
    private var runLogLines: [String] = []
    private var flushScheduled = false
    private let maxLogLines = 500

    init() {
        let machine = Self.sysctlString("hw.machine") ?? "?"
        let build = Self.sysctlString("kern.osversion") ?? "?"
        self.machine = machine
        self.build = build
        self.profileName = TerminusBridge.profileName(forMachine: machine, build: build)
    }

    var statusText: String {
        if isRunning { return "running..." }
        if didPass { return "PASS" }
        if errorText != nil { return "FAIL" }
        return "idle"
    }

    func runProbe() {
        guard !isRunning, profileName != nil else { return }
        isRunning = true
        didPass = false
        summary = nil
        errorText = nil
        runLogLines.removeAll()
        logText = ""
        flushScheduled = false

        logger.notice("PROBE START \(self.machine, privacy: .public)/\(self.build, privacy: .public) profile=\(self.profileName ?? "none", privacy: .public)")
        NSLog("[AltWorld][Terminus] PROBE START %@/%@ profile=%@",
              machine, build, profileName ?? "none")

        TerminusBridge.runProbe(logHandler: { [weak self] line in
            Task { @MainActor [weak self] in
                self?.consume(line)
            }
        }, completion: { [weak self] success, info, error in
            Task { @MainActor [weak self] in
                self?.finish(success: success, info: info, error: error)
            }
        })
    }

    private func consume(_ line: String) {
        runLogLines.append(line)
        if runLogLines.count > maxLogLines {
            runLogLines.removeFirst(runLogLines.count - maxLogLines)
        }
        logger.notice("\(line, privacy: .public)")
        NSLog("[AltWorld][Terminus] %@", line)
        scheduleFlush()
    }

    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self = self else { return }
            self.flushScheduled = false
            self.flushLog()
        }
    }

    private func flushLog() {
        logText = runLogLines.joined(separator: "\n")
    }

    private func finish(success: Bool, info: [String: Any]?, error: String?) {
        isRunning = false
        lastRunTime = Self.timeFormatter.string(from: Date())
        if success, let info = info {
            didPass = true
            let base = (info["kernelBase"] as? NSNumber)?.uint64Value ?? 0
            let slide = (info["kernelSlide"] as? NSNumber)?.uint64Value ?? 0
            let caps = (info["capabilities"] as? NSNumber)?.uint64Value ?? 0
            let scratch = (info["reversibleScratchBase"] as? NSNumber)?.uint64Value ?? 0
            let readSize = (info["primitiveReadSize"] as? NSNumber)?.intValue ?? 0
            let bulk = (info["bulkReadWindowSize"] as? NSNumber)?.intValue ?? 0
            let stable = (info["stableSocket"] as? NSNumber)?.boolValue ?? false
            summary = String(format: "Kernel base: 0x%llx\nKernel slide: 0x%llx\nCapabilities: 0x%llx\nRead width: %ld B\nBulk window: %ld B\nScratch: 0x%llx\nStable socket: %@",
                             base, slide, caps, readSize, bulk, scratch,
                             stable ? "yes" : "no")
            let message = String(format: "PROBE PASS base=0x%llx slide=0x%llx caps=0x%llx",
                                 base, slide, caps)
            logger.notice("\(message, privacy: .public)")
            NSLog("[AltWorld][Terminus] %@", message)
        } else {
            let message = error ?? "Terminus probe failed"
            errorText = message
            logger.error("PROBE FAIL \(message, privacy: .public)")
            NSLog("[AltWorld][Terminus] PROBE FAIL %@", message)
        }
        flushLog()
        persistLog()
    }

    private func persistLog() {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let header = "Terminus target=\(machine)/\(build) profile=\(profileName ?? "unsupported") status=\(statusText)\n"
        let body = header + logText + "\n"
        try? body.data(using: .utf8)?.write(to: docs.appendingPathComponent("terminus.log"), options: .atomic)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        let sizeOK = name.withCString { cName -> Bool in
            sysctlbyname(cName, nil, &size, nil, 0) == 0
        }
        guard sizeOK, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        let ok = name.withCString { cName -> Bool in
            bytes.withUnsafeMutableBytes { raw -> Bool in
                sysctlbyname(cName, raw.baseAddress, &size, nil, 0) == 0
            }
        }
        guard ok else { return nil }
        if let end = bytes.firstIndex(of: 0) {
            bytes = Array(bytes[..<end])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
