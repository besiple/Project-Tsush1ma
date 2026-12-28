//
//  AltWorldApp.swift
//  AltWorld
//
//  Dopamine-style shell around the lara-f2 data-only exploit toolkit.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Darwin

// Referenced by laramgr's ds log callback.
var gAutorunMode: Bool = false

func awSysctlString(_ name: String) -> String {
    var size = 0
    guard name.withCString({ sysctlbyname($0, nil, &size, nil, 0) }) == 0, size > 0 else {
        return "?"
    }
    var bytes = [UInt8](repeating: 0, count: size)
    let ok = name.withCString { cName in
        bytes.withUnsafeMutableBytes { raw in
            sysctlbyname(cName, raw.baseAddress, &size, nil, 0) == 0
        }
    }
    guard ok else { return "?" }
    if let end = bytes.firstIndex(of: 0) {
        bytes = Array(bytes[..<end])
    }
    return String(decoding: bytes, as: UTF8.self)
}

func awHex(_ v: UInt64) -> String {
    String(format: "0x%llx", v)
}

func awParseHex(_ text: String) -> UInt64? {
    var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("0x") || s.hasPrefix("0X") { s.removeFirst(2) }
    guard !s.isEmpty else { return nil }
    return UInt64(s, radix: 16)
}

@main
struct AltWorldApp: App {
    @StateObject private var mgr = laramgr.shared
    @StateObject private var server = LiveLogServer()
    @Environment(\.scenePhase) private var scenePhase
    @State private var booted = false

    init() {
        let fixMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.fix_init(forOpeningContentTypes:asCopy:)))!
        let origMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:)))!
        method_exchangeImplementations(origMethod, fixMethod)
        globallogger.capture()
    }

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(mgr)
                .environmentObject(server)
                .preferredColorScheme(.dark)
                .overlay {
                    if mgr.showrespring {
                        respringview()
                            .brightness(-1.0)
                            .ignoresSafeArea()
                    }
                }
                .onAppear {
                    if !booted {
                        booted = true
                        startup()
                    }
                }
                .onChange(of: scenePhase) { phase in
                    handleScenePhase(phase)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    print("[lifecycle] willTerminate")
                    fflush(stdout)
                    mgr.terminateForLifecycle()
                }
        }
    }

    private func startup() {
        gAutorunMode = false
        mgr.sceneIsActive = true
        server.start()

        let machine = awSysctlString("hw.machine")
        let build = awSysctlString("kern.osversion")
        globallogger.log("[boot] AltWorld \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") machine=\(machine) build=\(build)")

        _ = RemoteProfileUpdater.shared.ensureProfileForStartup()
        offsets_init()
        init_offsets()
        RemoteProfileUpdater.shared.startAsync()
        mgr.hasOffsets = emergencyfixfunctiontobereplacedlateronquestionmark()

        let ready = lara_profile_ready()
        let source = String(cString: lara_profile_selected_source())
        globallogger.log("[boot] profileReady=\(ready) source=\(source) hasOffsets=\(mgr.hasOffsets)")
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            print("[lifecycle] scene inactive (state preserved)")
            fflush(stdout)

        case .background:
            print("[lifecycle] scene background")
            fflush(stdout)
            if !CommandLine.arguments.contains("-lifetest") && !CommandLine.arguments.contains("-sysinit") && !CommandLine.arguments.contains("-sigtermtest") { globallogger.stopcapture() }
            handlebg("background")

        case .active:
            print("[lifecycle] scene active")
            fflush(stdout)
            if !CommandLine.arguments.contains("-lifetest") && !CommandLine.arguments.contains("-sysinit") && !CommandLine.arguments.contains("-sigtermtest") { globallogger.capture() }
            mgr.handleSceneBecameActive()

        @unknown default:
            break
        }
    }

    private func handlebg(_ reason: String) {
        print("[lifecycle] handlebg start reason=\(reason) dsrunning=\(mgr.dsrunning) dsready=\(mgr.dsready) rcready=\(mgr.rcready) inFlight=\(mgr.lifecycleTeardownInFlight)")
        fflush(stdout)
        mgr.sceneIsActive = false
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = UIApplication.shared.beginBackgroundTask(
            withName: "altworld-lifecycle-teardown", expirationHandler: {
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                    bgTask = .invalid
                }
            })
        mgr.teardownForLifecycle(reason: reason, completion: {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }, reinitAfter: true, waitSeconds: 8.0)
        print("[lifecycle] handlebg returned")
        fflush(stdout)
    }
}

// MARK: - Main view (Dopamine style)

struct MainView: View {
    @EnvironmentObject private var mgr: laramgr
    @EnvironmentObject private var server: LiveLogServer
    @ObservedObject private var logger = globallogger

    @State private var showSettings = false
    @State private var showResearch = false
    @State private var showLogs = false
    @State private var busy = false
    @State private var expandLog = false
    @State private var stepText = ""

    private var allReady: Bool { mgr.dsready && mgr.vfsready && mgr.sbxready && mgr.rcready }
    private var anyRunning: Bool { mgr.dsrunning || mgr.vfsrunning || mgr.sbxrunning || mgr.rcrunning }

    private var buttonTitle: String {
        if allReady { return "Jailbroken" }
        if mgr.dsready { return "Initialize" }
        return "Jailbreak"
    }

    private var statusLine: String {
        if busy || anyRunning {
            if !stepText.isEmpty { return stepText }
            if mgr.dsrunning { return mgr.dsstatus.isEmpty ? "Running exploit…" : mgr.dsstatus }
            if mgr.vfsrunning { return "Initializing VFS…" }
            if mgr.sbxrunning { return "Escaping sandbox…" }
            if mgr.rcrunning { return "Starting RemoteCall…" }
            return "Working…"
        }
        if allReady { return "Ready · R/W · VFS · SBX · RemoteCall" }
        if mgr.dsready { return "Kernel R/W ready" }
        return "Not ready"
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.47, blue: 0.31),
                    Color(red: 0.03, green: 0.24, blue: 0.20),
                    Color(red: 0.02, green: 0.10, blue: 0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                    .padding(.top, 28)

                HStack {
                    Spacer()
                    actionMenu
                }
                .padding(.horizontal, 22)
                .padding(.top, 26)

                Spacer()

                if expandLog || busy || mgr.dsrunning || mgr.vfsrunning || mgr.sbxrunning || mgr.rcrunning {
                    logCard
                        .padding(.horizontal, 22)
                        .padding(.bottom, 12)
                }

                jailbreakButton
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(server)
        }
        .sheet(isPresented: $showResearch) {
            ResearchView()
        }
        .sheet(isPresented: $showLogs) {
            LogSheet(logger: logger)
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 84, height: 84)
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text("AltWorld")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("iOS \(UIDevice.current.systemVersion) · \(awSysctlString("hw.machine")) · data-only toolkit")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var actionMenu: some View {
        VStack(alignment: .trailing, spacing: 8) {
            menuButton("Settings", icon: "gearshape.fill") { showSettings = true }
            menuButton("Research", icon: "sparkles") { showResearch = true }
            menuButton("View Logs", icon: "terminal.fill") { showLogs = true }
            menuButton("Restart SpringBoard", icon: "arrow.clockwise") {
                mgr.respring()
            }
            .disabled(!mgr.dsready && !mgr.vfsready)
            .opacity((mgr.dsready || mgr.vfsready) ? 1 : 0.5)
            menuButton("Safe Unload", icon: "power") {
                mgr.safeUnload()
            }
            .disabled(!mgr.dsready && !mgr.vfsready && !mgr.sbxready && !mgr.rcready)
            .opacity((mgr.dsready || mgr.vfsready || mgr.sbxready || mgr.rcready) ? 1 : 0.5)
        }
    }

    private func menuButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minWidth: 190, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.32))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(busy || anyRunning ? Color.yellow : (allReady ? Color.green : Color.white.opacity(0.5)))
                    .frame(width: 8, height: 8)
                Text(statusLine)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Spacer()
                if busy || anyRunning {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.8)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(logger.logs.suffix(120).enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.72))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(idx)
                        }
                    }
                }
                .frame(height: 130)
                .onChange(of: logger.logs.count) { _ in
                    let last = logger.logs.suffix(120).count
                    if last > 0 {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last - 1, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.42))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var jailbreakButton: some View {
        Button {
            jailbreakTapped()
        } label: {
            HStack(spacing: 10) {
                if busy || anyRunning {
                    ProgressView()
                        .tint(.white)
                }
                Text(buttonTitle)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                if allReady {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.green)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(busy || anyRunning || allReady)
    }

    private func jailbreakTapped() {
        if allReady {
            expandLog = true
            return
        }
        busy = true
        expandLog = true
        if !mgr.dsready {
            stepText = "Running exploit…"
            offsets_init()
            mgr.run { ok in
                if ok {
                    self.chainAfterExploit()
                } else {
                    self.finishChain()
                }
            }
            return
        }
        chainAfterExploit()
    }

    private func chainAfterExploit() {
        stepText = "Initializing VFS…"
        mgr.vfsinit { _ in
            if self.mgr.vfsready {
                self.stepText = "Escaping sandbox…"
                self.mgr.sbxescape { _ in
                    if self.mgr.sbxready {
                        self.stepText = "Starting RemoteCall…"
                        self.mgr.rcinit(process: "SpringBoard") { _ in
                            self.finishChain()
                        }
                    } else {
                        self.finishChain()
                    }
                }
            } else {
                self.finishChain()
            }
        }
    }

    private func finishChain() {
        busy = false
        stepText = ""
    }
}

// MARK: - Log sheet

struct LogSheet: View {
    @ObservedObject var logger: Logger
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(logger.logs.indices, id: \.self) { idx in
                            Text(logger.logs[idx])
                                .font(.system(size: 10, design: .monospaced))
                                .textSelection(.enabled)
                                .id(idx)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.black)
                .onChange(of: logger.logs.count) { count in
                    if count > 0 {
                        proxy.scrollTo(count - 1, anchor: .bottom)
                    }
                }
            }
            .navigationTitle("Live log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var mgr: laramgr
    @EnvironmentObject private var server: LiveLogServer
    @Environment(\.dismiss) private var dismiss

    @AppStorage("keepAlive") private var keepAlive: Bool = false
    @State private var fetchingKC = false
    @State private var kcState = aw_kcache_present()
    @State private var kcMessage = ""

    private var machine: String { awSysctlString("hw.machine") }
    private var build: String { awSysctlString("kern.osversion") }

    var body: some View {
        NavigationStack {
            Form {
                Section("Device") {
                    row("Machine", machine)
                    row("Build", build)
                    row("Signed profile", lara_profile_ready() ? "ready" : "missing")
                    row("Profile source", String(cString: lara_profile_selected_source()))
                }

                Section("Environment") {
                    row("Kernel R/W", mgr.dsready ? "ready" : (mgr.dsrunning ? "running…" : "not ready"))
                    row("VFS overwrite", mgr.vfsready ? "ready" : "not ready")
                    row("Sandbox escape", mgr.sbxready ? "ready" : "not ready")
                    row("RemoteCall (SpringBoard)", mgr.rcready ? "ready" : "not ready")
                    Button("Restart SpringBoard") {
                        mgr.respring()
                    }
                    .disabled(!mgr.dsready && !mgr.vfsready)
                }

                Section("Live log server") {
                    row("Status", server.statusText)
                    row("Address", server.addressText)
                    Toggle("Keep awake (background audio)", isOn: $keepAlive)
                        .onChange(of: keepAlive) { on in
                            if kaenabled != on {
                                toggleka()
                            }
                        }
                }

                Section("Kernelcache / offsets") {
                    row("Kernelcache", kcState ? "present" : "missing")
                    row("Offsets", mgr.hasOffsets ? "ready" : "not ready")
                    Button {
                        fetchAndResolve()
                    } label: {
                        HStack {
                            Text(fetchingKC ? "Fetching kernelcache…" : (kcState ? "Resolve offsets from kernelcache" : "Fetch kernelcache"))
                            Spacer()
                            if fetchingKC { ProgressView() }
                        }
                    }
                    .disabled(fetchingKC || !mgr.dsready)
                    if !kcMessage.isEmpty {
                        Text(kcMessage)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func fetchAndResolve() {
        guard !fetchingKC else { return }
        fetchingKC = true
        kcMessage = ""
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = aw_kcache_present()
            if !ok {
                let fetched = fetchkcache()
                _ = fetchsptmtxm()
                if fetched {
                    ok = dlkcache()
                }
            } else {
                _ = fetchsptmtxm()
                ok = dlkcache()
            }
            DispatchQueue.main.async {
                kcState = aw_kcache_present()
                if ok { mgr.hasOffsets = true }
                kcMessage = ok ? "offsets resolved" : "failed, see log"
                fetchingKC = false
            }
        }
    }
}

// MARK: - Research (SPTM / AMFI / TrustCache experiments)

struct ResearchView: View {
    @EnvironmentObject private var mgr: laramgr
    @ObservedObject private var logger = globallogger
    @Environment(\.dismiss) private var dismiss

    @State private var addressText = ""
    @State private var valueText = ""
    @State private var resultText = ""
    @State private var kcState = aw_kcache_present()
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Kernel R/W console") {
                    TextField("Address (hex, 0x...)", text: $addressText)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Value (hex, 0x...)", text: $valueText)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Button("Read64") { readConsole(width: 64) }
                        Button("Write64") { writeConsole(width: 64) }
                    }
                    HStack {
                        Button("Read32") { readConsole(width: 32) }
                        Button("Write32") { writeConsole(width: 32) }
                    }
                    if !resultText.isEmpty {
                        Text(resultText)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .disabled(!mgr.dsready)

                Section("Kernelcache / XPF") {
                    HStack {
                        Text("Kernelcache")
                        Spacer()
                        Text(kcState ? "present" : "missing")
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        fetchKC()
                    } label: {
                        HStack {
                            Text("Fetch kernelcache")
                            Spacer()
                            if working { ProgressView() }
                        }
                    }
                    .disabled(working || !mgr.dsready)
                    Button("Dump XPF items to log") {
                        working = true
                        DispatchQueue.global(qos: .userInitiated).async {
                            _ = aw_xpf_dump_items()
                            DispatchQueue.main.async {
                                kcState = aw_kcache_present()
                                working = false
                            }
                        }
                    }
                    .disabled(working || !kcState)
                    Text("Dump prints all XPF items: trust cache / pmap / code-signing symbols and their kernel addresses. See log.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Log tail") {
                    let tail = Array(logger.logs.suffix(40))
                    ForEach(Array(tail.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Research")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func readConsole(width: Int) {
        guard let addr = awParseHex(addressText) else {
            resultText = "bad address"
            return
        }
        if width == 64 {
            let v = mgr.kread64(address: addr)
            resultText = "kread64(\(awHex(addr))) = \(awHex(v))"
        } else {
            let v = mgr.kread32(address: addr)
            resultText = "kread32(\(awHex(addr))) = 0x\(String(v, radix: 16))"
        }
    }

    private func writeConsole(width: Int) {
        guard let addr = awParseHex(addressText), let val = awParseHex(valueText) else {
            resultText = "bad address/value"
            return
        }
        if width == 64 {
            mgr.kwrite64(address: addr, value: val)
            let chk = mgr.kread64(address: addr)
            resultText = "kwrite64(\(awHex(addr)), \(awHex(val))) -> \(awHex(chk))"
        } else {
            let v32 = UInt32(truncatingIfNeeded: val)
            mgr.kwrite32(address: addr, value: v32)
            let chk = mgr.kread32(address: addr)
            resultText = "kwrite32(\(awHex(addr)), 0x\(String(v32, radix: 16))) -> 0x\(String(chk, radix: 16))"
        }
    }

    private func fetchKC() {
        guard !working else { return }
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = aw_kcache_present()
            if !ok {
                let fetched = fetchkcache()
                _ = fetchsptmtxm()
                if fetched {
                    ok = dlkcache()
                }
            } else {
                _ = fetchsptmtxm()
                ok = dlkcache()
            }
            DispatchQueue.main.async {
                kcState = aw_kcache_present()
                if ok { mgr.hasOffsets = true }
                working = false
            }
        }
    }
}

extension UIDocumentPickerViewController {
    @objc func fix_init(forOpeningContentTypes contentTypes: [UTType], asCopy: Bool) -> UIDocumentPickerViewController {
        return fix_init(forOpeningContentTypes: contentTypes, asCopy: true)
    }
}
