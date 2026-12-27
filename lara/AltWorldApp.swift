//
//  AltWorldApp.swift
//  AltWorld
//
//  Minimal SwiftUI shell around the vendored lara-f2 data-only exploit.
//

import SwiftUI
import UIKit
import Darwin

// Referenced by laramgr's ds log callback.
var gAutorunMode: Bool = false

func isdebugged() -> Bool {
    var info = kinfo_proc()
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    var size = MemoryLayout<kinfo_proc>.stride
    let rc = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
    if rc != 0 { return false }
    let P_TRACED: Int32 = 0x00000800
    return (info.kp_proc.p_flag & P_TRACED) != 0
}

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
    @StateObject private var server = LiveLogServer()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        globallogger.capture()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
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
                    startup()
                }
                .onChange(of: scenePhase) { phase in
                    handleScenePhase(phase)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    globallogger.log("[lifecycle] willTerminate")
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
            globallogger.log("[lifecycle] scene inactive (state preserved)")

        case .background:
            globallogger.log("[lifecycle] scene background")
            globallogger.stopcapture()
            handlebg("background")

        case .active:
            globallogger.capture()
            globallogger.log("[lifecycle] scene active")
            mgr.handleSceneBecameActive()

        @unknown default:
            break
        }
    }

    private func handlebg(_ reason: String) {
        globallogger.log("[lifecycle] handlebg start reason=\(reason) dsrunning=\(mgr.dsrunning) dsready=\(mgr.dsready) rcready=\(mgr.rcready) inFlight=\(mgr.lifecycleTeardownInFlight)")
        mgr.sceneIsActive = false

        // Give cleanupQueue time to destroy RemoteCall and restore the socket
        // carrier before iOS suspends the app.
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "altworld-lifecycle-teardown") {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }
        mgr.teardownForLifecycle(reason: reason, completion: {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }, reinitAfter: true, waitSeconds: 8.0)
        globallogger.log("[lifecycle] handlebg returned")
    }
}
