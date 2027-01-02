//
//  Tsush1maApp.swift
//  Tsush1ma
//
//  Exact Dopamine 3.0.13-style SwiftUI shell (Blood Sky default) around
//  the Tsush1ma data-only exploit toolkit.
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
enum Tsush1maLauncher {
    static func main() {
        let args = CommandLine.arguments
        if args.count >= 4 && args[1] == "--rootcmd" {
            let rc = args[2].withCString { outP in
                args[3].withCString { cmdP in
                    lara_rootcmd_run(outP, cmdP)
                }
            }
            _exit(rc)
        }
        Tsush1maApp.main()
    }
}

struct Tsush1maApp: App {
    @StateObject private var mgr = laramgr.shared
    @StateObject private var server = LiveLogServer()
    @StateObject private var themeStore = DOThemeStore.shared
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
            DOMainView()
                .environmentObject(mgr)
                .environmentObject(server)
                .environmentObject(themeStore)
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

// MARK: - Lyrics Log Model (matches DOLyricsLogView / DOLyricsLogItemView)

enum DOLyricsItemState: Equatable {
    case active
    case completed
    case failed
}

struct DOLyricsItem: Identifiable, Equatable {
    let id = UUID()
    let title: String
    var state: DOLyricsItemState
}

// MARK: - Main View (DOMainViewController replica)

struct DOMainView: View {
    @EnvironmentObject private var mgr: laramgr
    @EnvironmentObject private var server: LiveLogServer
    @EnvironmentObject private var themeStore: DOThemeStore
    @ObservedObject private var logger = globallogger

    @State private var showSettings = false
    @State private var showResearch = false
    @State private var showLogs = false
    @State private var busy = false
    @State private var expandLog = false
    @State private var stepText = ""
    @State private var lyricsItems: [DOLyricsItem] = []
    @State private var showRawConsoleInLog = false

    private var allReady: Bool { mgr.dsready && mgr.vfsready && mgr.sbxready && mgr.rcready }
    private var anyRunning: Bool { mgr.dsrunning || mgr.vfsrunning || mgr.sbxrunning || mgr.rcrunning }
    private var isWorking: Bool { busy || anyRunning }
    private var logVisible: Bool { expandLog || isWorking }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    private var buttonTitle: String {
        if isWorking { return "Jailbreaking…" }
        if allReady { return "Jailbroken" }
        if mgr.dsready { return "Initialize" }
        return "Jailbreak"
    }

    private var statusLine: String {
        if isWorking {
            if !stepText.isEmpty { return stepText }
            if mgr.dsrunning { return mgr.dsstatus.isEmpty ? "Exploiting Kernel…" : mgr.dsstatus }
            if mgr.vfsrunning { return "Initializing VFS…" }
            if mgr.sbxrunning { return "Escaping Sandbox…" }
            if mgr.rcrunning { return "Starting RemoteCall…" }
            return "Working…"
        }
        if allReady { return "Jailbroken · R/W · VFS · SBX · RemoteCall" }
        if mgr.dsready { return "Kernel R/W ready" }
        return "Ready to jailbreak"
    }

    private var statusColor: Color {
        if isWorking { return DOTheme.working }
        if allReady { return DOTheme.ready }
        return Color.white.opacity(0.45)
    }

    var body: some View {
        ZStack {
            DOBackgroundView(themeStore: themeStore)

            VStack(alignment: .leading, spacing: 0) {
                headerView
                    .padding(.top, DOGlobalAppearance.isSmallDevice ? 14 : 26)

                if !logVisible {
                    actionMenuView
                        .padding(.top, DOGlobalAppearance.isSmallDevice ? 22 : 30)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: -12)),
                            removal: .opacity.combined(with: .offset(y: -18))
                        ))
                }

                if logVisible {
                    expandedLogView
                        .padding(.top, 20)
                        .frame(maxHeight: .infinity)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)),
                            removal: .opacity
                        ))
                } else {
                    Spacer(minLength: 16)
                }

                jailbreakButton
                    .padding(.top, 16)
                    .padding(.bottom, DOGlobalAppearance.isSmallDevice ? 12 : 10)
            }
            .padding(.horizontal, DOGlobalAppearance.horizontalMargin)
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: logVisible)
        }
        .sheet(isPresented: $showSettings) {
            DOSettingsSheet()
                .environmentObject(mgr)
                .environmentObject(server)
                .environmentObject(themeStore)
        }
        .sheet(isPresented: $showResearch) {
            DOResearchSheet()
                .environmentObject(mgr)
                .environmentObject(themeStore)
        }
        .sheet(isPresented: $showLogs) {
            DOLogSheet(logger: logger)
                .environmentObject(themeStore)
        }
    }

    // MARK: DOHeaderView

    private var headerView: some View {
        let theme = themeStore.current
        return VStack(alignment: .leading, spacing: 3) {
            Text("Tsush1ma")
                .font(.system(size: DOGlobalAppearance.isSmallDevice ? 30 : 34, weight: .bold, design: .rounded))
                .tracking(-0.4)
                .foregroundStyle(DOTheme.text)
                .shadow(color: theme.titleShadow ? .black.opacity(0.45) : .clear, radius: theme.titleShadow ? 10 : 0, y: 2)
                .padding(.bottom, 2)

            Text("iOS \(UIDevice.current.systemVersion) · \(awSysctlString("hw.machine")) · v\(appVersion)")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(DOTheme.text.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6.5, height: 6.5)
                Text(statusLine)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(DOTheme.textDim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.top, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: DOActionMenuView

    private var actionMenuView: some View {
        VStack(spacing: 0) {
            DOActionMenuRow(title: "Settings", icon: "gearshape", showsChevron: true, enabled: true) {
                showSettings = true
            }
            menuSeparator
            DOActionMenuRow(title: "Research", icon: "waveform.path.ecg", showsChevron: true, enabled: true) {
                showResearch = true
            }
            menuSeparator
            DOActionMenuRow(title: "Live Logs", icon: "terminal", showsChevron: true, enabled: true) {
                showLogs = true
            }
            menuSeparator
            DOActionMenuRow(title: "Restart SpringBoard", icon: "arrow.clockwise", showsChevron: false, enabled: mgr.dsready || mgr.vfsready) {
                mgr.respring()
            }
            menuSeparator
            DOActionMenuRow(title: "Safe Unload", icon: "power", showsChevron: false, enabled: mgr.dsready || mgr.vfsready || mgr.sbxready || mgr.rcready) {
                mgr.safeUnload()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .doMenuCard(cornerRadius: 14)
        .frame(maxWidth: .infinity)
    }

    private var menuSeparator: some View {
        Rectangle()
            .fill(DOTheme.separator)
            .frame(height: 1.0 / UIScreen.main.scale)
            .padding(.horizontal, 6)
    }

    // MARK: DOLyricsLogView + DODebugLogView

    private var expandedLogView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    modeChip("Lyrics", active: !showRawConsoleInLog) {
                        withAnimation(.easeInOut(duration: 0.18)) { showRawConsoleInLog = false }
                    }
                    modeChip("Console", active: showRawConsoleInLog) {
                        withAnimation(.easeInOut(duration: 0.18)) { showRawConsoleInLog = true }
                    }
                }
                .padding(3)
                .background(Color.white.opacity(0.08), in: Capsule())

                Spacer()

                Button {
                    DOGlobalAppearance.haptic(.light)
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                        expandLog = false
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DOTheme.textDim)
                        .frame(width: 30, height: 26)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            if showRawConsoleInLog {
                rawConsoleList
            } else {
                lyricsLogList
            }
        }
        .padding(14)
        .doMenuCard(cornerRadius: 14)
        .frame(maxWidth: .infinity)
    }

    private func modeChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : DOTheme.textDim)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(active ? Color.white.opacity(0.18) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var lyricsLogList: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if lyricsItems.isEmpty {
                        DOLyricsRow(
                            item: DOLyricsItem(
                                title: allReady ? "Jailbroken" : "Ready to start",
                                state: allReady ? .completed : .active
                            )
                        )
                    } else {
                        ForEach(lyricsItems) { item in
                            DOLyricsRow(item: item)
                                .id(item.id)
                                .transition(.opacity.combined(with: .offset(y: 8)))
                        }
                    }
                }
                .padding(.vertical, 18)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.08),
                        .init(color: .black, location: 0.90),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .onChange(of: lyricsItems.count) { _ in
                if let last = lyricsItems.last {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private var rawConsoleList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2.5) {
                    ForEach(Array(logger.logs.suffix(250).enumerated()), id: \.offset) { idx, line in
                        Text(line)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(DOTheme.text.opacity(0.80))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(idx)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
            }
            .onChange(of: logger.logs.count) { _ in
                let last = logger.logs.suffix(250).count
                if last > 0 {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last - 1, anchor: .bottom)
                    }
                }
            }
        }
    }

    // MARK: DOJailbreakButton

    private var jailbreakButton: some View {
        Button {
            jailbreakTapped()
        } label: {
            HStack(spacing: 10) {
                if isWorking {
                    ProgressView()
                        .tint(DOTheme.text)
                    Text(buttonTitle)
                        .font(.system(size: 16, weight: .medium))
                } else {
                    Image(systemName: allReady ? "lock.open.fill" : "lock.open")
                        .font(.system(size: 15, weight: .medium))
                    Text(buttonTitle)
                        .font(.system(size: 16, weight: .medium))
                }
            }
            .foregroundStyle(DOTheme.text)
            .frame(maxWidth: .infinity, minHeight: DOGlobalAppearance.jailbreakButtonHeight)
            .doMenuCard(cornerRadius: 14)
        }
        .buttonStyle(DOPressableButtonStyle())
        .disabled(isWorking)
        .opacity(isWorking ? 0.88 : 1.0)
    }

    // MARK: Jailbreak Chain & Lyrics Step Helpers

    private func pushStep(_ title: String) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            for idx in lyricsItems.indices where lyricsItems[idx].state == .active {
                lyricsItems[idx].state = .completed
            }
            lyricsItems.append(DOLyricsItem(title: title, state: .active))
            stepText = title
        }
    }

    private func completeLastStep(failed: Bool = false) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            if let last = lyricsItems.indices.last {
                lyricsItems[last].state = failed ? .failed : .completed
            }
        }
    }

    private func jailbreakTapped() {
        DOGlobalAppearance.haptic(.medium)
        if allReady {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                expandLog.toggle()
            }
            return
        }
        busy = true
        expandLog = true
        showRawConsoleInLog = false
        lyricsItems.removeAll()

        if !mgr.dsready {
            pushStep("Exploiting Kernel")
            offsets_init()
            mgr.run { ok in
                if ok {
                    self.completeLastStep(failed: false)
                    self.chainAfterExploit()
                } else {
                    self.completeLastStep(failed: true)
                    self.finishChain()
                }
            }
            return
        }
        chainAfterExploit()
    }

    private func chainAfterExploit() {
        pushStep("Initializing Environment")
        mgr.vfsinit { _ in
            if self.mgr.vfsready {
                self.completeLastStep(failed: false)
                self.pushStep("Elevating Privileges")
                self.mgr.sbxescape { _ in
                    if self.mgr.sbxready {
                        self.completeLastStep(failed: false)
                        self.pushStep("Starting RemoteCall")
                        self.mgr.rcinit(process: "SpringBoard") { _ in
                            self.completeLastStep(failed: !self.mgr.rcready)
                            if self.allReady {
                                self.pushStep("Jailbroken")
                                self.completeLastStep(failed: false)
                            }
                            self.finishChain()
                        }
                    } else {
                        self.completeLastStep(failed: true)
                        self.finishChain()
                    }
                }
            } else {
                self.completeLastStep(failed: true)
                self.finishChain()
            }
        }
    }

    private func finishChain() {
        busy = false
        stepText = ""
    }
}

// MARK: - Dopamine Reusable Components

private struct DOActionMenuRow: View {
    let title: String
    let icon: String
    let showsChevron: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button {
            DOGlobalAppearance.haptic(.light)
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22, alignment: .center)
                Text(title)
                    .font(.system(size: 16, weight: .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if showsChevron {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DOTheme.textDim)
                }
            }
            .foregroundStyle(DOTheme.text)
            .frame(height: DOGlobalAppearance.menuRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(DOPressableButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1.0 : 0.38)
    }
}

private struct DOLyricsRow: View {
    let item: DOLyricsItem

    var body: some View {
        HStack(spacing: 10) {
            Group {
                switch item.state {
                case .active:
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.85)
                case .completed:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(DOTheme.ready.opacity(0.85))
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(DOTheme.failed)
                }
            }
            .frame(width: 22, height: 22, alignment: .center)

            Text(item.title)
                .font(.system(size: item.state == .active ? 19 : 15, weight: item.state == .active ? .bold : .medium, design: .rounded))
                .foregroundStyle(
                    item.state == .failed
                    ? DOTheme.failed
                    : Color.white.opacity(item.state == .active ? 1.0 : 0.45)
                )
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DOPressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Log Sheet (DODebugLogView modal)

struct DOLogSheet: View {
    @ObservedObject var logger: Logger
    @EnvironmentObject private var themeStore: DOThemeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                DOBackgroundView(themeStore: themeStore)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2.5) {
                            ForEach(logger.logs.indices, id: \.self) { idx in
                                Text(logger.logs[idx])
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(DOTheme.text.opacity(0.86))
                                    .textSelection(.enabled)
                                    .id(idx)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .doMenuCard(cornerRadius: 14)
                    .padding(16)
                    .onChange(of: logger.logs.count) { count in
                        if count > 0 {
                            proxy.scrollTo(count - 1, anchor: .bottom)
                        }
                    }
                }
            }
            .navigationTitle("Live Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        UIPasteboard.general.string = logger.logs.joined(separator: "\n")
                        DOGlobalAppearance.haptic(.light)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .foregroundStyle(DOTheme.text)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(DOTheme.text)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Settings Sheet (DOSettingsController replica)

struct DOSettingsSheet: View {
    @EnvironmentObject private var mgr: laramgr
    @EnvironmentObject private var server: LiveLogServer
    @EnvironmentObject private var themeStore: DOThemeStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("keepAlive") private var keepAlive: Bool = false
    @State private var fetchingKC = false
    @State private var kcState = aw_kcache_present()
    @State private var kcMessage = ""

    private var machine: String { awSysctlString("hw.machine") }
    private var build: String { awSysctlString("kern.osversion") }

    var body: some View {
        let theme = themeStore.current
        NavigationStack {
            ZStack {
                DOBackgroundView(themeStore: themeStore)

                ScrollView {
                    VStack(spacing: 18) {
                        settingsSection("CUSTOMIZATION") {
                            VStack(spacing: 0) {
                                ForEach(Array(DOTheme.allThemes.enumerated()), id: \.element.id) { idx, t in
                                    Button {
                                        DOGlobalAppearance.haptic(.light)
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            themeStore.selectedKey = t.key
                                        }
                                    } label: {
                                        HStack(spacing: 12) {
                                            Circle()
                                                .fill(t.accentColor)
                                                .frame(width: 14, height: 14)
                                                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                                            Text(t.name)
                                                .font(.system(size: 15, weight: .regular))
                                                .foregroundStyle(DOTheme.text)
                                            Spacer()
                                            if theme.key == t.key {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(theme.accentColor)
                                            }
                                        }
                                        .padding(.horizontal, 16)
                                        .frame(height: 46)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if idx < DOTheme.allThemes.count - 1 {
                                        cardDivider
                                    }
                                }
                            }
                        }

                        settingsSection("DEVICE") {
                            VStack(spacing: 0) {
                                settingsRow("Machine", machine)
                                cardDivider
                                settingsRow("Build", build)
                                cardDivider
                                settingsRow("Signed profile", lara_profile_ready() ? "ready" : "missing")
                                cardDivider
                                settingsRow("Profile source", String(cString: lara_profile_selected_source()))
                            }
                        }

                        settingsSection("ENVIRONMENT") {
                            VStack(spacing: 0) {
                                settingsRow("Kernel R/W", mgr.dsready ? "ready" : (mgr.dsrunning ? "running…" : "not ready"))
                                cardDivider
                                settingsRow("VFS overwrite", mgr.vfsready ? "ready" : "not ready")
                                cardDivider
                                settingsRow("Sandbox escape", mgr.sbxready ? "ready" : "not ready")
                                cardDivider
                                settingsRow("RemoteCall (SpringBoard)", mgr.rcready ? "ready" : "not ready")
                                cardDivider
                                Button {
                                    DOGlobalAppearance.haptic(.light)
                                    mgr.respring()
                                } label: {
                                    HStack {
                                        Text("Restart SpringBoard")
                                            .foregroundStyle(theme.accentColor)
                                        Spacer()
                                        Image(systemName: "arrow.clockwise")
                                            .foregroundStyle(theme.accentColor)
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(height: 46)
                                }
                                .buttonStyle(.plain)
                                .disabled(!mgr.dsready && !mgr.vfsready)
                                .opacity((mgr.dsready || mgr.vfsready) ? 1.0 : 0.4)
                            }
                        }

                        settingsSection("LIVE LOG SERVER") {
                            VStack(spacing: 0) {
                                settingsRow("Status", server.statusText)
                                cardDivider
                                settingsRow("Address", server.addressText)
                                cardDivider
                                Toggle("Keep awake (background audio)", isOn: $keepAlive)
                                    .tint(theme.accentColor)
                                    .padding(.horizontal, 16)
                                    .frame(height: 48)
                                    .onChange(of: keepAlive) { on in
                                        if kaenabled != on {
                                            toggleka()
                                        }
                                    }
                            }
                        }

                        settingsSection("KERNELCACHE / OFFSETS") {
                            VStack(spacing: 0) {
                                settingsRow("Kernelcache", kcState ? "present" : "missing")
                                cardDivider
                                settingsRow("Offsets", mgr.hasOffsets ? "ready" : "not ready")
                                cardDivider
                                Button {
                                    fetchAndResolve()
                                } label: {
                                    HStack {
                                        Text(fetchingKC ? "Fetching kernelcache…" : (kcState ? "Resolve offsets from kernelcache" : "Fetch kernelcache"))
                                            .foregroundStyle(theme.accentColor)
                                        Spacer()
                                        if fetchingKC {
                                            ProgressView().tint(.white)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(height: 46)
                                }
                                .buttonStyle(.plain)
                                .disabled(fetchingKC || !mgr.dsready)
                                .opacity((!fetchingKC && mgr.dsready) ? 1.0 : 0.4)
                                if !kcMessage.isEmpty {
                                    cardDivider
                                    Text(kcMessage)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DOTheme.textDim)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(DOTheme.text)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func settingsSection<Content: View>(_ header: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(header)
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(DOTheme.textDim)
                .padding(.horizontal, 12)
            content()
                .doMenuCard(cornerRadius: 14)
        }
    }

    private func settingsRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(DOTheme.text)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(DOTheme.textDim)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(DOTheme.separator)
            .frame(height: 1.0 / UIScreen.main.scale)
            .padding(.leading, 16)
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

// MARK: - Research Sheet (Kernel R/W & XPF)

struct DOResearchSheet: View {
    @EnvironmentObject private var mgr: laramgr
    @EnvironmentObject private var themeStore: DOThemeStore
    @ObservedObject private var logger = globallogger
    @Environment(\.dismiss) private var dismiss

    @State private var addressText = ""
    @State private var valueText = ""
    @State private var resultText = ""
    @State private var kcState = aw_kcache_present()
    @State private var working = false

    var body: some View {
        let theme = themeStore.current
        NavigationStack {
            ZStack {
                DOBackgroundView(themeStore: themeStore)

                ScrollView {
                    VStack(spacing: 18) {
                        researchSection("KERNEL R/W CONSOLE") {
                            VStack(spacing: 10) {
                                TextField("Address (hex, 0x...)", text: $addressText)
                                    .font(.system(size: 13, design: .monospaced))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(11)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                TextField("Value (hex, 0x...)", text: $valueText)
                                    .font(.system(size: 13, design: .monospaced))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(11)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                HStack(spacing: 10) {
                                    rwButton("Read64", color: theme.accentColor) { readConsole(width: 64) }
                                    rwButton("Write64", color: theme.accentColor) { writeConsole(width: 64) }
                                }
                                HStack(spacing: 10) {
                                    rwButton("Read32", color: .white.opacity(0.85)) { readConsole(width: 32) }
                                    rwButton("Write32", color: .white.opacity(0.85)) { writeConsole(width: 32) }
                                }

                                if !resultText.isEmpty {
                                    Text(resultText)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DOTheme.text)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(10)
                                        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                            .padding(14)
                            .disabled(!mgr.dsready)
                            .opacity(mgr.dsready ? 1.0 : 0.45)
                        }

                        researchSection("KERNELCACHE / XPF") {
                            VStack(spacing: 0) {
                                HStack {
                                    Text("Kernelcache")
                                    Spacer()
                                    Text(kcState ? "present" : "missing")
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(DOTheme.textDim)
                                }
                                .padding(.horizontal, 16)
                                .frame(height: 46)

                                Rectangle().fill(DOTheme.separator).frame(height: 1.0 / UIScreen.main.scale).padding(.leading, 16)

                                Button {
                                    fetchKC()
                                } label: {
                                    HStack {
                                        Text("Fetch kernelcache")
                                            .foregroundStyle(theme.accentColor)
                                        Spacer()
                                        if working { ProgressView().tint(.white) }
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(height: 46)
                                }
                                .buttonStyle(.plain)
                                .disabled(working || !mgr.dsready)
                                .opacity((!working && mgr.dsready) ? 1.0 : 0.4)

                                Rectangle().fill(DOTheme.separator).frame(height: 1.0 / UIScreen.main.scale).padding(.leading, 16)

                                Button {
                                    working = true
                                    DispatchQueue.global(qos: .userInitiated).async {
                                        _ = aw_xpf_dump_items()
                                        DispatchQueue.main.async {
                                            kcState = aw_kcache_present()
                                            working = false
                                        }
                                    }
                                } label: {
                                    HStack {
                                        Text("Dump XPF items to log")
                                            .foregroundStyle(theme.accentColor)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(height: 46)
                                }
                                .buttonStyle(.plain)
                                .disabled(working || !kcState)
                                .opacity((!working && kcState) ? 1.0 : 0.4)
                            }
                        }

                        researchSection("LOG TAIL") {
                            let tail = Array(logger.logs.suffix(40))
                            LazyVStack(alignment: .leading, spacing: 2.5) {
                                ForEach(Array(tail.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(DOTheme.text.opacity(0.82))
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle("Research")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(DOTheme.text)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func researchSection<Content: View>(_ header: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(header)
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(DOTheme.textDim)
                .padding(.horizontal, 12)
            content()
                .doMenuCard(cornerRadius: 14)
        }
    }

    private func rwButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button {
            DOGlobalAppearance.haptic(.light)
            action()
        } label: {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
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
