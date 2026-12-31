import Foundation
import Combine
import Darwin

let globallogger = Logger()

/// Single log sink for the app: keeps a short in-memory tail for SwiftUI and
/// appends every line to Documents/tsush1ma.log so the local HTTP endpoint can
/// serve it live.
final class Logger: ObservableObject {
    @Published private(set) var logs: [String] = []

    private let maxMemLines = 3000
    private let logURL: URL
    private var logHandle: FileHandle?
    private var stdoutPipe: Pipe?
    private var savedStdout: Int32 = -1
    private var savedStderr: Int32 = -1
    private var partial = ""
    private let captureQueue = DispatchQueue(label: "dev.besiple.tsush1ma.log.capture")
    private let writeQueue = DispatchQueue(label: "dev.besiple.tsush1ma.log.write")

    var logPath: String { logURL.path }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        // Device-side rename: keep old files but move them to Tsush1ma names.
        let fm = FileManager.default
        try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
        for (oldName, newName) in [("lara.log", "tsush1ma.log"),
                                   ("research.log", "tsush1ma-research.log")] {
            let oldURL = docs.appendingPathComponent(oldName)
            let newURL = docs.appendingPathComponent(newName)
            if fm.fileExists(atPath: oldURL.path) && !fm.fileExists(atPath: newURL.path) {
                try? fm.moveItem(at: oldURL, to: newURL)
            }
        }
        logURL = docs.appendingPathComponent("tsush1ma.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil,
                                       attributes: [.protectionKey: FileProtectionType.none])
        logHandle = try? FileHandle(forWritingTo: logURL)
        _ = try? logHandle?.truncate(atOffset: 0)
        _ = try? logHandle?.seekToEnd()
        let stamp = ISO8601DateFormatter().string(from: Date())
        appendFile("===== Tsush1ma start \(stamp) =====\n")
    }

    deinit {
        stopcapture()
        try? logHandle?.close()
    }

    func capture() {
        guard stdoutPipe == nil else { return }
        let pipe = Pipe()
        stdoutPipe = pipe

        savedStdout = dup(STDOUT_FILENO)
        savedStderr = dup(STDERR_FILENO)

        setvbuf(stdout, nil, _IOLBF, 0)
        setvbuf(stderr, nil, _IOLBF, 0)

        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { return }
            let chunk = String(decoding: data, as: UTF8.self)
            self?.consumeCaptured(chunk)
        }
    }

    func stopcapture() {
        guard let pipe = stdoutPipe else { return }
        pipe.fileHandleForReading.readabilityHandler = nil

        if savedStdout != -1 {
            dup2(savedStdout, STDOUT_FILENO)
            close(savedStdout)
            savedStdout = -1
        }
        if savedStderr != -1 {
            dup2(savedStderr, STDERR_FILENO)
            close(savedStderr)
            savedStderr = -1
        }

        try? pipe.fileHandleForWriting.close()
        try? pipe.fileHandleForReading.close()
        stdoutPipe = nil
    }

    private func consumeCaptured(_ chunk: String) {
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.partial += chunk
            var lines: [String] = []
            while let range = self.partial.range(of: "\n") {
                lines.append(String(self.partial[..<range.lowerBound]))
                self.partial = String(self.partial[range.upperBound...])
            }
            if !lines.isEmpty {
                self.appendLines(lines)
            }
        }
    }

    func log(_ message: String) {
        appendLines(message.components(separatedBy: "\n"))
    }

    func divider() {
        appendLines([""])
    }

    func clear() {
        DispatchQueue.main.async {
            self.logs.removeAll()
        }
        writeQueue.async { [weak self] in
            guard let self else { return }
            _ = try? self.logHandle?.truncate(atOffset: 0)
            _ = try? self.logHandle?.seekToEnd()
        }
    }

    private func appendLines(_ lines: [String]) {
        let clean = lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !clean.isEmpty else { return }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let prefix = "[\(formatter.string(from: Date()))] "
        let stamped = clean.map { prefix + $0 }
        let text = stamped.joined(separator: "\n") + "\n"

        DispatchQueue.main.async {
            self.logs.append(contentsOf: stamped)
            if self.logs.count > self.maxMemLines {
                self.logs.removeFirst(self.logs.count - self.maxMemLines)
            }
        }
        appendFile(text)
    }

    private func appendFile(_ text: String) {
        writeQueue.async { [weak self] in
            guard let self, let data = text.data(using: .utf8) else { return }
            try? self.logHandle?.write(contentsOf: data)
            try? self.logHandle?.synchronize()
        }
    }
}
