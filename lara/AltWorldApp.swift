//
//  AltWorldApp.swift
//  AltWorld
//
//  lara-f2 data-only exploit toolkit + live log server + original AltWorld shell.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Darwin

enum taboptions {
    case applying, tweaks, files, logs
}

var weonadebugbuild_pjbweouttahereexclamationmark: Bool = false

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

@main
struct AltWorldApp: App {
    @StateObject private var mgr = laramgr.shared
    @StateObject private var iconthememgr = IconThemeManager.shared
    @StateObject private var server = LiveLogServer()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("selectedMethod") private var selectedMethod: method = .hybrid
    @AppStorage("keepAlive") private var keepalive: Bool = false
    @AppStorage("showFMInTabs") private var showfmintabs: Bool = true
    @AppStorage("logsdisplaymode") private var logsdisplaymode: logsdisplaymode = .toolbar
    @State private var selectedtab: taboptions = .applying

    init() {
        // fix file picker
        let fixMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.fix_init(forOpeningContentTypes:asCopy:)))!
        let origMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:)))!
        method_exchangeImplementations(origMethod, fixMethod)

        if keepalive {
            toggleka()
        }
        globallogger.capture()
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedtab) {
                ContentView()
                    .tabItem {
                        Image(systemName: "wrench.and.screwdriver.fill")
                    }
                    .tag(taboptions.applying)

                TweaksView(mgr: mgr)
                    .tabItem {
                        Image(systemName: "ant.fill")
                    }
                    .tag(taboptions.tweaks)

                if showfmintabs {
                    SantanderView(startPath: "/")
                        .tabItem {
                            Image(systemName: "folder.fill")
                        }
                        .tag(taboptions.files)
                }

                if logsdisplaymode == .tabs {
                    LogsView(logger: globallogger)
                        .tabItem {
                            Image(systemName: "terminal")
                        }
                        .tag(taboptions.logs)
                }
            }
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
            .sheet(isPresented: Binding(
                get: { logsdisplaymode == .toolbar && mgr.showLogs },
                set: { mgr.showLogs = $0 }
            )) {
                LogsView(logger: globallogger)
            }
            .sheet(isPresented: $iconthememgr.showFixupSheet) {
                IconThemeFixupView()
            }
            .onAppear {
                startup()
            }
            .onChange(of: scenePhase) { phase in
                handleScenePhase(phase)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                print("[lifecycle] willTerminate")
                fflush(stdout)
                mgr.terminateForLifecycle()
            }
            .onChange(of: mgr.sbxready) { ready in
                if ready {
                    iconthememgr.startPendingFixupIfPossible()
                }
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
        iconthememgr.startPendingFixupIfPossible()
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
            iconthememgr.startPendingFixupIfPossible()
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

// file picker fixes
extension UIDocumentPickerViewController {
    @objc func fix_init(forOpeningContentTypes contentTypes: [UTType], asCopy: Bool) -> UIDocumentPickerViewController {
        return fix_init(forOpeningContentTypes: contentTypes, asCopy: true)
    }
}

// make strings compatible with errors
extension String: @retroactive Error {}
