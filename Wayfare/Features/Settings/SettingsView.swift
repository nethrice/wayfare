import SwiftUI
import WayfareCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = model.settings
        NavigationStack {
            Form {
                Section("Units") {
                    Picker("Speed and distance", selection: $settings.units) {
                        Text("Kilometres").tag(UnitSystem.metric)
                        Text("Miles").tag(UnitSystem.imperial)
                    }
                }
                Section {
                    Toggle("Idle drift", isOn: $settings.idleDrift)
                    Toggle("Natural stops", isOn: $settings.naturalStops)
                    Picker("Default speed style", selection: $settings.speedStyle) {
                        ForEach(SpeedStyle.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Motion")
                } footer: {
                    Text("Idle drift moves a held position by 1 to 4 m, like real GPS. Natural stops add short pauses at turns and junctions.")
                }
                Section {
                    Toggle("Extra keep-alive", isOn: $settings.extraKeepAlive)
                        .onChange(of: settings.extraKeepAlive) { model.connection.updateKeeperSettings() }
                    Toggle("Show in Dynamic Island", isOn: $settings.showLocationIndicator)
                        .onChange(of: settings.showLocationIndicator) { model.connection.updateKeeperSettings() }
                } header: {
                    Text("Background")
                } footer: {
                    Text("Extra keep-alive plays silence while simulating so iOS is less likely to suspend wayfare. Uses a little more battery. Background location stays on either way while a simulation runs.\n\nTurn off Show in Dynamic Island to hide the location indicator while wayfare is in the background. iOS only allows this if location access is set to Always in Settings › Apps › wayfare › Location.")
                }
                Section {
                    TextField("Automatic", text: $settings.portOverrideText)
                        .keyboardType(.numberPad)
                } header: {
                    Text("Remote pairing port")
                } footer: {
                    Text("Leave empty to discover it automatically (falls back to 49152).")
                }
                Section("Help") {
                    Button("Show setup checklist") {
                        dismiss()
                        Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            model.activeSheet = .onboarding
                        }
                    }
                    NavigationLink("Logs") { LogsView() }
                    NavigationLink("Licenses") { LicensesView() }
                    Button("Delete downloaded disk images", role: .destructive) { DDIManager.clearCache() }
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                    Link("Source code (AGPL-3.0)", destination: URL(string: "https://github.com/nethrice/wayfare") ?? URL(fileURLWithPath: "/"))
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct LogsView: View {
    @State private var lines: [String] = LogStore.shared.snapshot()

    var body: some View {
        List {
            if lines.isEmpty {
                MessageView(systemImage: "text.alignleft", title: "No log lines yet", message: "Logs appear here as wayfare connects and simulates.")
            }
            ForEach(Array(lines.enumerated().reversed()), id: \.offset) { _, line in
                Text(line)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Logs (\(lines.count))")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: LogStore.shared.text) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share logs")
                Button { lines = LogStore.shared.snapshot() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh logs")
            }
        }
    }
}

struct LicensesView: View {
    private let entries: [(String, String, String)] = [
        ("wayfare", "AGPL-3.0", "Copyright the wayfare contributors. Source: github.com/nethrice/wayfare. You may redistribute and modify it under the GNU Affero General Public License v3."),
        ("em_proxy (SideStore)", "AGPL-3.0", "Userspace WireGuard loopback proxy by Jackson Coxson and SideStore contributors. github.com/SideStore/em_proxy"),
        ("boringtun (Cloudflare)", "BSD-3-Clause", "Userspace WireGuard implementation used inside em_proxy. Copyright (c) 2019 Cloudflare, Inc."),
        ("idevice", "MIT", "Copyright 2026 Jackson Coxson. Rust library for Apple device services. github.com/jkcoxson/idevice"),
        ("StikDebug", "AGPL-3.0", "wayfare's connection sequence, DDI source and pairing handling follow StikDebug by Stephen and contributors. The prebuilt idevice library is taken from StikDebug's repository. github.com/StephenDev0/StikDebug"),
        ("Developer Disk Images", "Apple", "Downloaded at runtime from github.com/doronz88/DeveloperDiskImage; not bundled."),
    ]

    var body: some View {
        List {
            ForEach(entries, id: \.0) { name, license, text in
                Section {
                    Text(text).font(.footnote)
                } header: {
                    HStack { Text(name); Spacer(); Text(license) }
                }
            }
            Section("Full texts") {
                Text("The complete license texts are in LICENSE and THIRD_PARTY_NOTICES.md in the source repository.")
                    .font(.footnote)
            }
        }
        .navigationTitle("Licenses")
    }
}
