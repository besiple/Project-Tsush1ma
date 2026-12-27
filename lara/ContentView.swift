//
//  ContentView.swift
//  AltWorld
//

import SwiftUI
import UIKit

struct InfoRow: View {
    let title: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(size: 12, design: .monospaced) : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

struct LogsSheet: View {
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
                    .padding(8)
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
    }
}

struct ContentView: View {
    @EnvironmentObject private var mgr: laramgr
    @EnvironmentObject private var server: LiveLogServer
    @ObservedObject private var logger = globallogger

    @State private var showLogs = false
    @State private var dlingkcache = false

    private var machine: String { awSysctlString("hw.machine") }
    private var build: String { awSysctlString("kern.osversion") }
    private var profileSource: String { String(cString: lara_profile_selected_source()) }

    var body: some View {
        NavigationStack {
            List {
                Section("Device") {
                    InfoRow(title: "Machine", value: machine, mono: true)
                    InfoRow(title: "Build", value: build, mono: true)
                    InfoRow(title: "Signed profile", value: lara_profile_ready() ? "ready" : "missing")
                    InfoRow(title: "Profile source", value: profileSource, mono: true)
                    InfoRow(title: "Offsets", value: mgr.hasOffsets ? "ready" : "not ready")
                }

                Section("Exploit (kernel R/W)") {
                    if mgr.dsrunning || mgr.dsattempted {
                        ProgressView(value: min(max(mgr.dsprogress, 0), 1))
                    }
                    if !mgr.dsstatus.isEmpty {
                        Text(mgr.dsstatus)
                            .foregroundColor(mgr.dsfailed ? .red : (mgr.dsready ? .green : .secondary))
                    }
                    if mgr.dsready {
                        InfoRow(title: "Kernel base", value: String(format: "0x%llx", mgr.kernbase), mono: true)
                        InfoRow(title: "Kernel slide", value: String(format: "0x%llx", mgr.kernslide), mono: true)
                    }

                    if mgr.dsrunning {
                        Button(role: .destructive) {
                            mgr.cancelRun()
                        } label: {
                            Label("Cancel", systemImage: "xmark.circle")
                        }
                    } else {
                        Button {
                            offsets_init()
                            mgr.run()
                        } label: {
                            Label(mgr.dsattempted && mgr.dsfailed ? "Retry Exploit" : "Run Exploit",
                                  systemImage: "bolt.fill")
                        }
                        .disabled(mgr.dsready || mgr.dsrunning || isdebugged())
                    }

                    if !mgr.hasOffsets {
                        Button {
                            guard !dlingkcache else { return }
                            dlingkcache = true
                            DispatchQueue.global(qos: .userInitiated).async {
                                let fetched = fetchkcache()
                                if fetched {
                                    let dlkc = dlkcache()
                                    DispatchQueue.main.async {
                                        mgr.hasOffsets = dlkc
                                        dlingkcache = false
                                    }
                                    return
                                }
                                DispatchQueue.main.async {
                                    mgr.hasOffsets = false
                                    dlingkcache = false
                                }
                            }
                        } label: {
                            if dlingkcache {
                                HStack {
                                    Text("Fetching Kernelcache...")
                                    Spacer()
                                    ProgressView()
                                }
                            } else {
                                Label("Fetch Kernelcache", systemImage: "arrow.down.circle")
                            }
                        }
                        .disabled(dlingkcache || !mgr.dsready)
                    }
                }

                Section("Data-only primitives") {
                    Button {
                        mgr.vfsinit()
                    } label: {
                        Label(mgr.vfsready ? "Init VFS (ready)" : (mgr.vfsrunning ? "Init VFS..." : "Init VFS"),
                              systemImage: "folder.badge.gearshape")
                    }
                    .disabled(!mgr.hasOffsets || !mgr.dsready || mgr.vfsrunning)
                    if mgr.vfsrunning {
                        ProgressView(value: min(max(mgr.vfsprogress, 0), 1))
                    }

                    Button {
                        mgr.sbxescape()
                    } label: {
                        Label(mgr.sbxready ? "SBX Escape (ready)" : (mgr.sbxrunning ? "SBX Escape..." : "SBX Escape"),
                              systemImage: "lock.open")
                    }
                    .disabled(!mgr.hasOffsets || !mgr.dsready || mgr.sbxrunning)

                    Button {
                        mgr.rcinit(process: "SpringBoard")
                    } label: {
                        Label(mgr.rcready ? "RemoteCall (ready)" : (mgr.rcrunning ? "RemoteCall..." : "RemoteCall SpringBoard"),
                              systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(!mgr.hasOffsets || !mgr.dsready || mgr.rcready || mgr.rcrunning || mgr.lifecycleTeardownInFlight)
                    if let err = mgr.rcLastError, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.red)
                    }

                    Button {
                        mgr.respring()
                    } label: {
                        Label("Respring", systemImage: "arrow.clockwise")
                    }
                    .disabled(mgr.respringInProgress)
                }

                Section("Live log server") {
                    InfoRow(title: "Status", value: server.statusText)
                    InfoRow(title: "Address", value: server.addressText, mono: true)
                    InfoRow(title: "Log file", value: globallogger.logPath, mono: true)
                    InfoRow(title: "Lines in memory", value: "\(logger.logs.count)")
                    Button {
                        showLogs = true
                    } label: {
                        Label("Show Logs", systemImage: "terminal")
                    }
                }
            }
            .navigationTitle("AltWorld")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showLogs = true
                    } label: {
                        Image(systemName: "terminal")
                    }
                }
            }
            .sheet(isPresented: $showLogs) {
                LogsSheet(logger: logger)
            }
        }
    }
}
