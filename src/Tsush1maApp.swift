//
//  Tsush1maApp.swift
//  Tsush1ma
//
//  Dopamine-style shell (red theme) around the lara-f2 data-only exploit toolkit.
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

// MARK: - Red theme (Dopamine "Blood Sky" style)

enum RedTheme {
    /// Translucent dark red used for cards and the main button.
    static let menuFill = Color(red: 0.34, green: 0.03, blue: 0.03).opacity(0.58)
    static let separator = Color.white.opacity(0.18)
    static let text = Color.white
    static let textDim = Color.white.opacity(0.6)
    static let accent = Color(red: 0.96, green: 0.26, blue: 0.20)
    static let ready = Color(red: 0.45, green: 0.88, blue: 0.55)
}

struct AppBackground: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                Image("Background")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                Color(red: 0.05, green: 0.01, blue: 0.01).opacity(0.28)
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.55)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
    }
}

struct MenuCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(RedTheme.menuFill)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension View {
    func menuCard() -> some View {
        modifier(MenuCard())
    }
}

@main
struct Tsush1maApp: App {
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
        globallogger.log("[boot] Tsush1ma \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") machine=\(machine) build=\(build)")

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
            withName: "tsush1ma-lifecycle-teardown", expirationHandler: {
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

// MARK: - Main view (Dopamine layout, red theme)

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
    private var isWorking: Bool { busy || anyRunning }
    private var logVisible: Bool { expandLog || isWorking }

    private var buttonTitle: String {
        if isWorking { return "Jailbreaking…" }
        if allReady { return "Jailbroken" }
        if mgr.dsready { return "Initialize" }
        return "Jailbreak"
    }

    private var statusLine: String {
        if isWorking {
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

    private var statusColor: Color {
        if isWorking { return Color.yellow }
        if allReady { return RedTheme.ready }
        return Color.white.opacity(0.45)
    }

    var body: some View {
        ZStack {
            AppBackground()

            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.top, 8)

                if !logVisible {
                    actionMenu
                        .padding(.top, 26)
                }

                if logVisible {
                    logCard
                        .padding(.top, 20)
                        .frame(maxHeight: .infinity)
                } else {
                    Spacer(minLength: 16)
                }

                jailbreakButton
                    .padding(.top, 16)
                    .padding(.bottom, 6)
            }
            .padding(.horizontal, 30)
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
        VStack(alignment: .leading, spacing: 2) {
            Text("Tsush1ma")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(RedTheme.text)
                .padding(.bottom, 4)

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text(statusLine)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RedTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Text("iOS \(UIDevice.current.systemVersion) · \(awSysctlString("hw.machine")) · data-only toolkit")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(RedTheme.textDim)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionMenu: some View {
        VStack(spacing: 0) {
            menuRow("Settings", icon: "gearshape", chevron: true, enabled: true) {
                showSettings = true
            }
            menuSeparator
            menuRow("Research", icon: "waveform.path.ecg", chevron: true, enabled: true) {
                showResearch = true
            }
            menuSeparator
            menuRow("Live Logs", icon: "terminal", chevron: true, enabled: true) {
                showLogs = true
            }
            menuSeparator
            menuRow("Restart SpringBoard", icon: "arrow.clockwise", chevron: false, enabled: mgr.dsready || mgr.vfsready) {
                mgr.respring()
            }
            menuSeparator
            menuRow("Safe Unload", icon: "power", chevron: false, enabled: mgr.dsready || mgr.vfsready || mgr.sbxready || mgr.rcready) {
                mgr.safeUnload()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 5)
        .menuCard()
        .frame(maxWidth: .infinity)
    }

    private var menuSeparator: some View {
        Rectangle()
            .fill(RedTheme.separator)
            .frame(height: 1)
            .padding(.horizontal, 10)
    }

    private func menuRow(_ title: String, icon: String, chevron: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22, alignment: .center)
                Text(title)
                    .font(.system(size: 16, weight: .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if chevron {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RedTheme.textDim)
                }
            }
            .foregroundStyle(RedTheme.text)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RedTheme.textDim)
                Text("LOG")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(RedTheme.textDim)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expandLog.toggle() }
                } label: {
                    Image(systemName: expandLog ? "chevron.down" : "chevron.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(RedTheme.textDim)
                        .frame(width: 30, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(logger.logs.suffix(200).enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(RedTheme.text.opacity(0.78))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(idx)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                }
                .onChange(of: logger.logs.count) { _ in
                    let last = logger.logs.suffix(200).count
                    if last > 0 {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last - 1, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(12)
        .menuCard()
        .frame(maxWidth: .infinity)
    }

    private var jailbreakButton: some View {
        Button {
            jailbreakTapped()
        } label: {
            HStack(spacing: 10) {
                if isWorking {
                    ProgressView()
                        .tint(RedTheme.text)
                } else {
                    Image(systemName: allReady ? "lock.open.fill" : "lock.open")
                        .font(.system(size: 14, weight: .medium))
                    Text(buttonTitle)
                        .font(.system(size: 16, weight: .regular))
                }
            }
            .foregroundStyle(RedTheme.text)
            .frame(maxWidth: .infinity, minHeight: 62)
            .menuCard()
        }
        .buttonStyle(.plain)
        .disabled(isWorking || allReady)
        .opacity(isWorking ? 0.85 : 1)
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
            ZStack {
                AppBackground()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(logger.logs.indices, id: \.self) { idx in
                                Text(logger.logs[idx])
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(RedTheme.text.opacity(0.82))
                                    .textSelection(.enabled)
                                    .id(idx)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: logger.logs.count) { count in
                        if count > 0 {
                            proxy.scrollTo(count - 1, anchor: .bottom)
                        }
                    }
                }
            }
            .navigationTitle("Live log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(RedTheme.text)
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
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .tint(RedTheme.accent)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(RedTheme.text)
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
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .tint(RedTheme.accent)
            .navigationTitle("Research")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(RedTheme.text)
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
