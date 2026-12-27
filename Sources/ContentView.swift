import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var store = TelemetryService()
    @StateObject private var terminus = TerminusService()
    @State private var selectedTab = 0
    @State private var dyldFilter = ""
    @State private var customTag = ""
    @State private var copiedBanner = false

    private var filteredImages: [DyldImageEntry] {
        if dyldFilter.isEmpty {
            return store.dyldImages
        }
        return store.dyldImages.filter {
            $0.name.localizedCaseInsensitiveContains(dyldFilter) ||
            $0.path.localizedCaseInsensitiveContains(dyldFilter)
        }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            overviewTab
                .tabItem { Label("Overview", systemImage: "cpu") }
                .tag(0)

            dyldTab
                .tabItem { Label("Dyld", systemImage: "shippingbox") }
                .tag(1)

            sandboxTab
                .tabItem { Label("Sandbox", systemImage: "lock.shield") }
                .tag(2)

            usbConsoleTab
                .tabItem { Label("USB Log", systemImage: "cable.connector") }
                .tag(3)

            terminusTab
                .tabItem { Label("Terminus", systemImage: "bolt.fill") }
                .tag(4)
        }
        .tint(Color("AccentColor"))
    }

    private var overviewTab: some View {
        NavigationStack {
            List {
                if let m = store.metrics {
                    Section("Live Telemetry") {
                        MetricRow(title: "Bundle ID", value: m.bundleIdentifier)
                        MetricRow(title: "iOS", value: m.osVersion)
                        MetricRow(title: "Machine", value: m.machine)
                        MetricRow(title: "Kernel", value: m.kernelRelease)
                        MetricRow(title: "Build", value: m.kernelVersion)
                    }

                    Section("Mach & Memory") {
                        MetricRow(title: "Page Size", value: "\(m.pageSizeBytes) B")
                        MetricRow(title: "Physical RAM", value: "\(m.physicalMemoryMB) MB")
                        MetricRow(title: "Jetsam Available", value: String(format: "%.1f MB", m.availableJetsamMB))
                        MetricRow(title: "App Footprint", value: String(format: "%.2f MB", m.appFootprintMB))
                        MetricRow(title: "Resident / Virtual", value: String(format: "%.1f / %.0f MB", m.appResidentMB, m.appVirtualMB))
                        MetricRow(title: "dyld Images", value: "\(m.loadedImageCount)")
                        MetricRow(title: "Thermal / Low Power", value: "\(m.thermalState) / \(m.lowPowerMode ? "on" : "off")")
                    }
                }

                Section("USB Bridge Actions") {
                    MetricRow(title: "Documents Sync", value: store.lastDocsSyncTime)

                    Button {
                        store.refreshAll(emitToUSB: true)
                    } label: {
                        Label("Refresh & Emit Snapshot to USB", systemImage: "arrow.triangle.2.circlepath")
                    }

                    Toggle(isOn: $store.heartbeatEnabled) {
                        Label("5s USB Heartbeat", systemImage: "waveform.path.ecg")
                    }

                    Toggle(isOn: $store.keepScreenAwake) {
                        Label("Keep Screen Awake", systemImage: "sun.max")
                    }

                    Button {
                        UIPasteboard.general.string = store.exportJSONString()
                        copiedBanner = true
                    } label: {
                        Label(copiedBanner ? "Copied JSON Report" : "Copy JSON Report", systemImage: "doc.on.doc")
                    }
                }
            }
            .navigationTitle("AltWorld")
        }
    }

    private var dyldTab: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        store.emitDyldSummaryToUSB(filter: dyldFilter)
                    } label: {
                        Label("Send Filtered List (\(filteredImages.count)) to USB", systemImage: "paperplane")
                    }
                }

                Section("Loaded Images (\(filteredImages.count))") {
                    ForEach(filteredImages) { img in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(img.name)
                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                Spacer()
                                Text(img.isSystem ? "SYS" : "APP")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(img.isSystem ? Color.blue.opacity(0.2) : Color.green.opacity(0.2))
                                    .clipShape(Capsule())
                            }
                            Text(img.path)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .searchable(text: $dyldFilter, prompt: "Filter e.g. AppIntents, CoreGraphics")
            .navigationTitle("dyld Cache")
        }
    }

    private var sandboxTab: some View {
        NavigationStack {
            List(store.sandboxChecks) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.label)
                        .font(.headline)
                    Text(item.path)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        FlagBadge(name: "Exists", active: item.exists)
                        FlagBadge(name: "Read", active: item.readable)
                        FlagBadge(name: "Write", active: item.writable)
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 3)
            }
            .navigationTitle("Sandbox Check")
        }
    }

    private var usbConsoleTab: some View {
        NavigationStack {
            List {
                Section("Send Marker to Linux idevicesyslog") {
                    HStack {
                        TextField("Event tag (e.g. test-1)", text: $customTag)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Send") {
                            store.emitCustomMarker(customTag)
                            customTag = ""
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Text("Linux filter: ../ios27_diff/sync_iphone_logs.sh --live --filter AltWorld")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Section("Local Stream Log") {
                    ForEach(store.logs) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("[\(entry.time)] [\(entry.category)]")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Color("AccentColor"))
                            Text(entry.message)
                                .font(.system(.caption, design: .monospaced))
                        }
                    }
                }
            }
            .navigationTitle("USB Console")
        }
    }

    private var terminusTab: some View {
        NavigationStack {
            List {
                Section("Target") {
                    MetricRow(title: "Machine", value: terminus.machine)
                    MetricRow(title: "Build", value: terminus.build)
                    MetricRow(title: "Profile", value: terminus.profileName ?? "unsupported")
                    MetricRow(title: "Status", value: terminus.statusText)
                    MetricRow(title: "Last Run", value: terminus.lastRunTime)
                }

                Section {
                    if terminus.profileName == nil {
                        Text("No exact Terminus profile for this machine/build. Initialization fails closed before touching KASLR or ANE.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        terminus.runProbe()
                    } label: {
                        Label(terminus.isRunning ? "Running Terminus Probe..." : "Initialize KRW & Run Probe",
                              systemImage: "bolt.fill")
                    }
                    .disabled(terminus.isRunning || terminus.profileName == nil)

                    if let summary = terminus.summary {
                        Text(summary)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    if let error = terminus.errorText {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Kernel Read/Write")
                } footer: {
                    Text("Exact target profiles only. First run downloads the matching kernelcache and resolves KASLR; keep the app open.")
                }

                Section("Terminus Log") {
                    if terminus.logText.isEmpty {
                        Text("No log yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            Text(terminus.logText)
                                .font(.system(.caption2, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 360)
                    }
                }
            }
            .navigationTitle("Terminus")
        }
    }
}

private struct MetricRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct FlagBadge: View {
    let name: String
    let active: Bool

    var body: some View {
        Text("\(name): \(active ? "yes" : "no")")
            .font(.system(.caption2, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(active ? Color.green.opacity(0.2) : Color.secondary.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
