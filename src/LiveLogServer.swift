import Foundation
import Combine
import Network
import Darwin

private func laraDirectWrite(_ path: String, _ data: Data) -> (Bool, String) {
    let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    if fd < 0 {
        let e = errno
        return (false, "open errno=\(e) \(String(cString: strerror(e)))")
    }
    defer { close(fd) }
    var total = 0
    let ok = data.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) -> Bool in
        guard let base = ptr.baseAddress else { return ptr.count == 0 }
        while total < ptr.count {
            let n = write(fd, base.advanced(by: total), ptr.count - total)
            if n <= 0 { return false }
            total += n
        }
        return true
    }
    if !ok {
        let e = errno
        return (false, "write errno=\(e) \(String(cString: strerror(e)))")
    }
    return (true, "ok (\(total) bytes)")
}

@MainActor
final class LiveLogServer: ObservableObject {
    @Published private(set) var statusText = "not started"
    @Published private(set) var addressText = "http://<iphone-ip>:8899"
    @Published private(set) var listening = false

    private let port: UInt16 = 8899
    private let ioQueue = DispatchQueue(label: "dev.besiple.tsush1ma.livelog")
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
        let comps = rawPath.components(separatedBy: "?")
        let path = comps.first ?? rawPath
        let query = Self.queryParams(comps.count > 1 ? comps[1] : "")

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
        case "/ctl/run", "/ctl/chain":
            globallogger.log("[ctl] run full chain")
            ctlRun { obj in self.sendJSON(connection, obj) }
        case "/ctl/exploit":
            globallogger.log("[ctl] exploit")
            ctlExploit { obj in self.sendJSON(connection, obj) }
        case "/ctl/vfs":
            globallogger.log("[ctl] vfs")
            ctlStep("vfs") { obj in self.sendJSON(connection, obj) }
        case "/ctl/sbx":
            globallogger.log("[ctl] sbx")
            ctlStep("sbx") { obj in self.sendJSON(connection, obj) }
        case "/ctl/rc":
            globallogger.log("[ctl] rc")
            ctlStep("rc") { obj in self.sendJSON(connection, obj) }
        case "/ctl/elevate":
            globallogger.log("[ctl] elevate")
            ctlStep("elevate") { obj in self.sendJSON(connection, obj) }
        case "/ctl/amfi":
            globallogger.log("[ctl] amfi")
            ctlStep("amfi") { obj in self.sendJSON(connection, obj) }
        case "/ctl/research/fetchkc", "/ctl/fetchkc":
            globallogger.log("[ctl] research fetchkc")
            ctlFetchKC { obj in self.sendJSON(connection, obj) }
        case "/ctl/probe":
            globallogger.log("[ctl] probe")
            ctlProbe { obj in self.sendJSON(connection, obj) }
        case "/ctl/exec":
            globallogger.log("[ctl] exec")
            ctlExec(query) { obj in self.sendJSON(connection, obj) }
        case "/ctl/execdiag":
            globallogger.log("[ctl] execdiag")
            ctlExecDiag(query) { obj in self.sendJSON(connection, obj) }
        case "/ctl/audittest":
            globallogger.log("[ctl] audittest")
            ctlAuditTest { obj in self.sendJSON(connection, obj) }
        case "/ctl/rcspawn":
            globallogger.log("[ctl] rcspawn")
            ctlRcSpawn(query) { obj in self.sendJSON(connection, obj) }
        case "/ctl/txm":
            globallogger.log("[ctl] txm")
            ctlTxm(query) { obj in self.sendJSON(connection, obj) }
        case "/ctl/research/xpf", "/ctl/xpf":
            globallogger.log("[ctl] research xpf dump")
            ctlXpfDump { obj in self.sendJSON(connection, obj) }
        case "/ctl/research/xpf/all", "/ctl/xpf/all":
            globallogger.log("[ctl] research xpf print all")
            DispatchQueue.global(qos: .userInitiated).async {
                let rc = aw_xpf_print_all_items()
                DispatchQueue.main.async {
                    self.sendJSON(connection, ["ok": rc == 0, "rc": Int(rc)])
                }
            }
        case "/ctl/kernelcache/meta":
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("kernelcache")
            var obj: [String: Any] = ["ok": false]
            if let url, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) {
                obj = ["ok": true, "size": (attrs[.size] as? NSNumber)?.int64Value ?? 0]
            }
            sendJSON(connection, obj)
        case "/ctl/file/download":
            let name = query["name"] ?? ""
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            var obj: [String: Any] = ["ok": false, "error": "bad name"]
            if !name.isEmpty, !name.contains("/"), !name.contains(".."), let docs {
                let url = docs.appendingPathComponent(name)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let size = (attrs[.size] as? NSNumber)?.int64Value {
                    obj = ["ok": true, "name": name, "size": size]
                }
            }
            if query["meta"] != nil || !(obj["ok"] as? Bool ?? false) {
                sendJSON(connection, obj)
                return
            }
            let url = docs!.appendingPathComponent(name)
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                sendJSON(connection, ["ok": false, "error": "open failed"])
                return
            }
            defer { try? handle.close() }
            let data = handle.readDataToEndOfFile()
            send(connection, status: "200 OK", type: "application/octet-stream", body: data)
        case "/ctl/kernelcache/download", "/kernelcache":
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("kernelcache")
            guard let url, let handle = try? FileHandle(forReadingFrom: url) else {
                sendJSON(connection, ["ok": false, "error": "no kernelcache"])
                return
            }
            defer { try? handle.close() }
            let off = Self.parseHex(query["off"]) ?? 0
            let len = max(1, Int(Self.parseHex(query["len"]) ?? 0x100000))
            let total = (try? handle.seekToEnd()) ?? 0
            guard off < total else {
                send(connection, status: "416 Range Not Satisfiable", type: "text/plain; charset=utf-8", body: Data())
                return
            }
            let toRead = min(len, Int(total - off))
            try? handle.seek(toOffset: off)
            let data = (try? handle.read(upToCount: toRead)) ?? Data()
            send(connection, status: "200 OK", type: "application/octet-stream", body: data)
        case "/research/log", "/ctl/research/log":
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("tsush1ma-research.log")
            let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            send(connection, status: "200 OK", type: "text/plain; charset=utf-8",
                 body: Data(text.utf8))
        case "/ctl/research/resolve", "/ctl/resolve":
            ctlResolve(query) { obj in self.sendJSON(connection, obj) }
        case "/ctl/kread64", "/ctl/kread32":
            ctlKread(path, query) { obj in self.sendJSON(connection, obj) }
        case "/ctl/kwrite64", "/ctl/kwrite32":
            ctlKwrite(path, query) { obj in self.sendJSON(connection, obj) }
        case "/ctl/respring":
            globallogger.log("[ctl] respring")
            laramgr.shared.respring()
            sendJSON(connection, ["ok": true, "result": "respring requested"])
        case "/ctl/unload":
            globallogger.log("[ctl] unload")
            DispatchQueue.main.async {
                laramgr.shared.safeUnload()
            }
            sendJSON(connection, ["ok": true, "result": "safe unload requested"])
        default:
            send(connection, status: "404 Not Found", type: "text/plain; charset=utf-8",
                 body: Data("not found\n".utf8))
        }
    }

    private static func queryParams(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in raw.components(separatedBy: "&") where !pair.isEmpty {
            let kv = pair.components(separatedBy: "=")
            let key = kv[0].removingPercentEncoding ?? kv[0]
            let val = kv.count > 1 ? (kv[1].removingPercentEncoding ?? kv[1]) : ""
            out[key] = val
        }
        return out
    }

    private func sendJSON(_ connection: NWConnection, _ obj: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]))
            ?? Data("{}".utf8)
        send(connection, status: "200 OK", type: "application/json; charset=utf-8", body: data)
    }

    private static func parseHex(_ text: String?) -> UInt64? {
        guard var s = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasPrefix("0x") || s.hasPrefix("0X") { s.removeFirst(2) }
        guard !s.isEmpty else { return nil }
        return UInt64(s, radix: 16)
    }

    // MARK: - Control actions (driven from the cable via /ctl/...)

    private func ctlRun(_ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        if m.dsready && m.vfsready && m.sbxready && m.rcready {
            reply(["ok": true, "result": "already ready"])
            return
        }
        if !m.dsready {
            ctlExploit { obj in
                if obj["ok"] as? Bool == true {
                    self.ctlAfterExploit { o in reply(o) }
                } else {
                    reply(obj)
                }
            }
            return
        }
        ctlAfterExploit { o in reply(o) }
    }

    private func ctlExploit(_ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        if m.dsready {
            reply(["ok": true, "result": "exploit already ready"])
            return
        }
        if m.dsrunning {
            reply(["ok": false, "error": "exploit already running"])
            return
        }
        offsets_init()
        m.run { ok in
            reply(["ok": ok, "step": "exploit", "status": m.dsstatus,
                   "kernelBase": String(format: "0x%llx", m.kernbase),
                   "kernelSlide": String(format: "0x%llx", m.kernslide)])
        }
    }

    private func ctlAfterExploit(_ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        let doRc = {
            if m.rcready {
                reply(["ok": true, "result": "all ready"])
                return
            }
            m.rcinit(process: "SpringBoard") { ok in
                reply(["ok": ok, "step": "rc", "rcReady": m.rcready, "error": m.rcLastError ?? ""])
            }
        }
        let doSbx = {
            if m.sbxready {
                doRc()
                return
            }
            m.sbxescape { ok in
                if ok { doRc() } else { reply(["ok": false, "step": "sbx"]) }
            }
        }
        if m.vfsready {
            doSbx()
            return
        }
        m.vfsinit { ok in
            if ok { doSbx() } else { reply(["ok": false, "step": "vfs"]) }
        }
    }

    private func ctlStep(_ step: String, _ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        switch step {
        case "vfs":
            if m.vfsready { reply(["ok": true, "vfsReady": true]); return }
            m.vfsinit { ok in reply(["ok": ok, "step": "vfs", "vfsReady": m.vfsready]) }
        case "sbx":
            if m.sbxready { reply(["ok": true, "sbxReady": true]); return }
            m.sbxescape { ok in reply(["ok": ok, "step": "sbx", "sbxReady": m.sbxready]) }
        case "rc":
            if m.rcready { reply(["ok": true, "rcReady": true]); return }
            m.rcinit(process: "SpringBoard") { ok in
                reply(["ok": ok, "step": "rc", "rcReady": m.rcready, "error": m.rcLastError ?? ""])
            }
        case "elevate":
            m.sbxelevate { ok in
                reply(["ok": ok, "step": "elevate", "elevated": m.elevated, "uid": getuid()])
            }
        case "amfi":
            m.sbxamfi { ok in
                reply(["ok": ok, "step": "amfi", "amfiBypassed": m.amfibypassed])
            }
        default:
            reply(["ok": false, "error": "unknown step"])
        }
    }

    private func ctlFetchKC(_ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        guard m.dsready else {
            reply(["ok": false, "error": "exploit not ready"])
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let present = aw_kcache_present()
            var ok = present
            var fwOK = false
            if !present {
                let fetched = fetchkcache()
                fwOK = fetchsptmtxm()
                ok = fetched ? dlkcache() : false
            } else {
                fwOK = fetchsptmtxm()
                ok = dlkcache()
            }
            let state = aw_kcache_present()
            DispatchQueue.main.async {
                if ok { m.hasOffsets = true }
                reply(["ok": ok, "step": present ? "resolve" : "fetch", "kernelcache": state, "sptmTxm": fwOK])
            }
        }
    }

    private func ctlXpfDump(_ reply: @escaping ([String: Any]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let rc = aw_xpf_dump_items()
            DispatchQueue.main.async {
                reply(["ok": rc == 0, "rc": Int(rc), "kernelcache": aw_kcache_present()])
            }
        }
    }

    private func ctlResolve(_ query: [String: String], _ reply: @escaping ([String: Any]) -> Void) {
        guard let raw = query["name"], !raw.isEmpty else {
            reply(["ok": false, "error": "missing name"])
            return
        }
        let kept = raw
        DispatchQueue.global(qos: .userInitiated).async {
            let v = kept.withCString { aw_xpf_resolve($0) }
            DispatchQueue.main.async {
                reply(["ok": v != 0, "name": kept, "value": String(format: "0x%llx", v)])
            }
        }
    }

    private func ctlProbe(_ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        let sbxReady = m.sbxready
        let vfsReady = m.vfsready
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var res: [String: Any] = [
                "uid": getuid(),
                "euid": geteuid(),
                "sbxReady": sbxReady,
                "vfsReady": vfsReady,
            ]
            res["jbExistsBefore"] = fm.fileExists(atPath: "/var/jb")
            let mk = mkdir("/var/jb", 0o755)
            let mkErr = errno
            res["mkdirRc"] = Int(mk)
            res["mkdirErrno"] = Int(mkErr)
            res["mkdirErrText"] = String(cString: strerror(mkErr))
            res["jbExistsAfter"] = fm.fileExists(atPath: "/var/jb")
            let mobile = laraDirectWrite("/var/mobile/lara_probe.txt", Data("lara probe\n".utf8))
            res["mobileWriteOk"] = mobile.0
            res["mobileWriteMsg"] = mobile.1
            let varRoot = laraDirectWrite("/var/lara_probe.txt", Data("lara probe\n".utf8))
            res["varWriteOk"] = varRoot.0
            res["varWriteMsg"] = varRoot.1
            let jb = laraDirectWrite("/var/jb/lara_probe.txt", Data("lara probe\n".utf8))
            res["jbWriteOk"] = jb.0
            res["jbWriteMsg"] = jb.1
            if jb.0, let back = fm.contents(atPath: "/var/jb/lara_probe.txt") {
                res["jbReadBack"] = String(decoding: back, as: UTF8.self)
            }
            if let statInfo = try? fm.attributesOfItem(atPath: "/var/jb"),
               let t = statInfo[.type] as? FileAttributeType {
                res["jbType"] = t.rawValue
            }
            DispatchQueue.main.async { reply(res) }
        }
    }

    private func ctlExec(_ query: [String: String], _ reply: @escaping ([String: Any]) -> Void) {
        let requested = query["src"] ?? ""
        let arg = query["arg"] ?? "/"
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var res: [String: Any] = ["arg": arg]
            var src = requested
            if src.isEmpty {
                let candidates = ["/bin/ls", "/usr/bin/ls", "/usr/bin/true", "/bin/df"]
                for c in candidates {
                    if fm.fileExists(atPath: c) && fm.isReadableFile(atPath: c) {
                        src = c
                        break
                    }
                }
            }
            res["src"] = src
            guard !src.isEmpty, let data = fm.contents(atPath: src), !data.isEmpty else {
                res["error"] = "cannot read source binary"
                DispatchQueue.main.async { reply(res) }
                return
            }
            res["srcSize"] = data.count

            var signedOut = [CChar](repeating: 0, count: 2048)
            let signedSt = src.withCString { p in
                arg.withCString { a in
                    sbx_spawn_capture(p, a, &signedOut, signedOut.count)
                }
            }
            res["signedStatus"] = Int(signedSt)
            res["signedOut"] = String(cString: signedOut)

            var patched = data
            let last = patched.index(before: patched.endIndex)
            patched[last] = patched[last] ^ UInt8(0xFF)
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
            let outURL = docs.appendingPathComponent("unsigned_test")
            do {
                try patched.write(to: outURL)
            } catch {
                res["error"] = "write copy failed: \(error.localizedDescription)"
                DispatchQueue.main.async { reply(res) }
                return
            }
            chmod(outURL.path, 0o755)
            res["unsignedPath"] = outURL.path
            var unsignedOut = [CChar](repeating: 0, count: 2048)
            let unsignedSt = outURL.path.withCString { p in
                arg.withCString { a in
                    sbx_spawn_capture(p, a, &unsignedOut, unsignedOut.count)
                }
            }
            res["unsignedStatus"] = Int(unsignedSt)
            res["unsignedOut"] = String(cString: unsignedOut)
            DispatchQueue.main.async { reply(res) }
        }
    }

    private func ctlExecDiag(_ query: [String: String], _ reply: @escaping ([String: Any]) -> Void) {
        let requested = query["src"] ?? ""
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var res: [String: Any] = [:]
            var src = requested
            if src.isEmpty {
                let candidates = ["/bin/ls", "/usr/bin/ls", "/usr/bin/true", "/bin/df"]
                for c in candidates {
                    if fm.fileExists(atPath: c) && fm.isReadableFile(atPath: c) {
                        src = c
                        break
                    }
                }
            }
            res["src"] = src
            guard !src.isEmpty, let data = fm.contents(atPath: src), !data.isEmpty else {
                res["error"] = "cannot read source binary"
                DispatchQueue.main.async { reply(res) }
                return
            }
            var patched = data
            let last = patched.index(before: patched.endIndex)
            patched[last] = patched[last] ^ UInt8(0xFF)
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
            let outURL = docs.appendingPathComponent("unsigned_test")
            do {
                try patched.write(to: outURL)
            } catch {
                res["error"] = "write copy failed: \(error.localizedDescription)"
                DispatchQueue.main.async { reply(res) }
                return
            }
            chmod(outURL.path, 0o755)
            res["unsignedPath"] = outURL.path
            var diag = [CChar](repeating: 0, count: 16384)
            _ = src.withCString { sp in
                outURL.path.withCString { up in
                    sbx_exec_diag(sp, up, &diag, diag.count)
                }
            }
            res["diag"] = String(cString: diag)
            DispatchQueue.main.async { reply(res) }
        }
    }

    private func ctlAuditTest(_ reply: @escaping ([String: Any]) -> Void) {
        guard laramgr.shared.dsready else {
            reply(["ok": false, "error": "exploit not ready"])
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var buf = [CChar](repeating: 0, count: 2048)
            _ = sbx_audittest(&buf, buf.count)
            let text = String(cString: buf)
            if let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                DispatchQueue.main.async { reply(obj) }
            } else {
                DispatchQueue.main.async { reply(["ok": false, "raw": text]) }
            }
        }
    }

    private func ctlRcSpawn(_ query: [String: String], _ reply: @escaping ([String: Any]) -> Void) {
        guard laramgr.shared.dsready else {
            reply(["ok": false, "error": "exploit not ready"])
            return
        }
        let cmd = query["cmd"] ?? "id; uname -a; id -u"
        DispatchQueue.global(qos: .userInitiated).async {
            var buf = [CChar](repeating: 0, count: 8192)
            let rc = cmd.withCString { lara_rclaunchd_spawn($0, &buf, buf.count) }
            let text = String(cString: buf)
            DispatchQueue.main.async {
                reply(["ok": true, "rc": Int(rc), "output": text])
            }
        }
    }

    private func ctlTxm(_ query: [String: String], _ reply: @escaping ([String: Any]) -> Void) {
        guard laramgr.shared.dsready else {
            reply(["ok": false, "error": "exploit not ready"])
            return
        }
        let step = query["step"] ?? ""
        let mode: Int32
        let action: String
        switch step {
        case "node":
            mode = 1
            action = "node"
        case "link":
            mode = 2
            action = "link"
        default:
            if (query["apply"] ?? "") == "1" {
                mode = 3
                action = "apply"
            } else {
                mode = 0
                action = "diag"
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let dst = docs.appendingPathComponent("rc_df_tc_test").path
            var buf = [CChar](repeating: 0, count: 8192)
            let rc = dst.withCString { p in
                txm_tc_diag("/bin/df", p, mode, &buf, buf.count)
            }
            let text = String(cString: buf)
            DispatchQueue.main.async {
                reply(["ok": true, "rc": Int(rc), "action": action, "output": text])
            }
        }
    }

    private func ctlKread(_ path: String, _ query: [String: String], _ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        guard m.dsready else { reply(["ok": false, "error": "exploit not ready"]); return }
        guard let addr = Self.parseHex(query["addr"]) else {
            reply(["ok": false, "error": "bad addr"])
            return
        }
        if path.hasSuffix("64") {
            let v = m.kread64(address: addr)
            reply(["ok": true, "width": 64, "addr": String(format: "0x%llx", addr), "value": String(format: "0x%llx", v)])
        } else {
            let v = m.kread32(address: addr)
            reply(["ok": true, "width": 32, "addr": String(format: "0x%llx", addr), "value": String(format: "0x%x", v)])
        }
    }

    private func ctlKwrite(_ path: String, _ query: [String: String], _ reply: @escaping ([String: Any]) -> Void) {
        let m = laramgr.shared
        guard m.dsready else { reply(["ok": false, "error": "exploit not ready"]); return }
        guard let addr = Self.parseHex(query["addr"]), let val = Self.parseHex(query["val"]) else {
            reply(["ok": false, "error": "bad addr/val"])
            return
        }
        if path.hasSuffix("64") {
            m.kwrite64(address: addr, value: val)
            let chk = m.kread64(address: addr)
            reply(["ok": true, "width": 64, "addr": String(format: "0x%llx", addr),
                   "value": String(format: "0x%llx", val), "readback": String(format: "0x%llx", chk)])
        } else {
            let v32 = UInt32(truncatingIfNeeded: val)
            m.kwrite32(address: addr, value: v32)
            let chk = m.kread32(address: addr)
            reply(["ok": true, "width": 32, "addr": String(format: "0x%llx", addr),
                   "value": String(format: "0x%x", v32), "readback": String(format: "0x%x", chk)])
        }
    }

    private func send(_ connection: NWConnection, status: String, type: String, body: Data) {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        let data = Data(head.utf8) + body
        connection.send(content: data, completion: .contentProcessed { _ in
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
            .appendingPathComponent("tsush1ma.log")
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
    <title>Tsush1ma live log</title>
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
