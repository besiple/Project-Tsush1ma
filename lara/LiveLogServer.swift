import Foundation
import Combine
import Network
import Darwin

@MainActor
final class LiveLogServer: ObservableObject {
    @Published private(set) var statusText = "not started"
    @Published private(set) var addressText = "http://<iphone-ip>:8899"
    @Published private(set) var listening = false

    private let port: UInt16 = 8899
    private let ioQueue = DispatchQueue(label: "dev.besiple.altworld.livelog")
    private var listener: NWListener?
    private var started = false

    func start() {
        guard !started else { return }
        started = true

        let ip = Self.localIPv4() ?? "127.0.0.1"
        addressText = "http://\(ip):\(port)"
        statusText = "starting \(addressText)"

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                statusText = "bad port"
                return
            }
            let l = try NWListener(using: params, on: nwPort)
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.listening = true
                        self.statusText = "listening \(self.addressText)"
                        globallogger.log("[http] listening \(self.addressText) (/log /status)")
                    case .failed(let error):
                        self.listening = false
                        self.statusText = "failed: \(error.localizedDescription)"
                        globallogger.log("[http] listener failed: \(error.localizedDescription)")
                    case .waiting(let error):
                        self.listening = false
                        self.statusText = "waiting: \(error.localizedDescription)"
                    case .cancelled:
                        self.listening = false
                        self.statusText = "cancelled"
                    default:
                        break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    self?.handle(connection)
                }
            }
            l.start(queue: ioQueue)
            listener = l
        } catch {
            statusText = "listen error: \(error.localizedDescription)"
            globallogger.log("[http] listen error: \(error.localizedDescription)")
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: ioQueue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let data, !data.isEmpty else {
                connection.cancel()
                return
            }
            let request = String(decoding: data, as: UTF8.self)
            Task { @MainActor in
                self?.respond(on: connection, request: request)
            }
        }
    }

    private func respond(on connection: NWConnection, request: String) {
        let requestLine = request.components(separatedBy: "\r\n").first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            send(connection, status: "400 Bad Request", type: "text/plain; charset=utf-8",
                 body: Data("bad request\n".utf8))
            return
        }
        let rawPath = String(parts[1])
        let path = rawPath.components(separatedBy: "?").first ?? rawPath

        switch path {
        case "/", "/index.html":
            send(connection, status: "200 OK", type: "text/html; charset=utf-8",
                 body: Data(Self.indexHTML.utf8))
        case "/log", "/logs":
            let text = Self.readLogTail()
            send(connection, status: "200 OK", type: "text/plain; charset=utf-8",
                 body: Data(text.utf8))
        case "/status", "/status.json":
            send(connection, status: "200 OK", type: "application/json; charset=utf-8",
                 body: statusJSON())
        default:
            send(connection, status: "404 Not Found", type: "text/plain; charset=utf-8",
                 body: Data("not found\n".utf8))
        }
    }

    private func send(_ connection: NWConnection, status: String, type: String, body: Data) {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        let data = Data(head.utf8) + body
        connection.send(content: data, contentMode: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func statusJSON() -> Data {
        let m = laramgr.shared
        let dict: [String: Any] = [
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "machine": Self.sysctlString("hw.machine") ?? "?",
            "build": Self.sysctlString("kern.osversion") ?? "?",
            "profileReady": lara_profile_ready(),
            "profileSource": String(cString: lara_profile_selected_source()),
            "exploitRunning": m.dsrunning,
            "exploitReady": m.dsready,
            "exploitFailed": m.dsfailed,
            "progress": m.dsprogress,
            "status": m.dsstatus,
            "kernelBase": String(format: "0x%llx", m.kernbase),
            "kernelSlide": String(format: "0x%llx", m.kernslide),
            "vfsReady": m.vfsready,
            "sbxReady": m.sbxready,
            "rcReady": m.rcready,
            "logPath": globallogger.logPath,
            "logLinesInMemory": globallogger.logs.count
        ]
        return (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]))
            ?? Data("{}".utf8)
    }

    private static func readLogTail(maxBytes: Int = 262144) -> String {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("lara.log")
        guard let url, let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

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

    private static func localIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        var fallback: String?
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = current {
            let ifa = ptr.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = host.withUnsafeMutableBufferPointer { buf -> Int32 in
                    getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                                buf.baseAddress, socklen_t(buf.count),
                                nil, 0, NI_NUMERICHOST)
                }
                if rc == 0 {
                    let ip = String(cString: host)
                    let name = String(cString: ifa.ifa_name)
                    if name == "en0" { return ip }
                    if fallback == nil && name != "lo0" { fallback = ip }
                }
            }
            current = ifa.ifa_next
        }
        return fallback
    }

    private static let indexHTML = """
    <!doctype html>
    <html><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>AltWorld live log</title>
    <style>
    body{background:#0b0f14;color:#cfe3ff;font:12px/1.35 ui-monospace,Menlo,monospace;margin:0;padding:10px}
    #status{color:#7fd6a4;white-space:pre-wrap;margin-bottom:8px}
    pre{white-space:pre-wrap;word-break:break-all;margin:0}
    </style></head><body>
    <div id="status">loading...</div>
    <pre id="log"></pre>
    <script>
    async function refresh(){
      try{
        const s=await fetch('/status',{cache:'no-store'});
        document.getElementById('status').textContent=await s.text();
        const r=await fetch('/log',{cache:'no-store'});
        const t=await r.text();
        const el=document.getElementById('log');
        const stick=(window.innerHeight+window.scrollY)>=(document.body.scrollHeight-80);
        el.textContent=t;
        if(stick) window.scrollTo(0,document.body.scrollHeight);
      }catch(e){
        document.getElementById('status').textContent='err '+e;
      }
    }
    refresh(); setInterval(refresh,1000);
    </script></body></html>
    """
}
