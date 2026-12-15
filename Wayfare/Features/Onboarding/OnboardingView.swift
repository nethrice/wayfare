import SwiftUI
import UIKit
import WayfareCore

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var testPassed = false
    @State private var testing = false

    private enum Check { case pass, fail, unknown }

    var body: some View {
        let c = model.connection
        NavigationStack {
            List {
                Section {
                    Text("wayfare sets this iPhone's location through Apple's developer location service, over a private WireGuard tunnel that never leaves the phone. Work through the list once.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                step(1, "WireGuard tunnel", tunnelCheck,
                     tunnelDetail) {
                    WireGuardCardButtons()
                        .buttonBorderShape(.capsule)
                    if let store = WireGuardConfig.appStoreURL {
                        Link("Get WireGuard on the App Store", destination: store)
                    }
                }
                step(2, "Developer Mode", deviceReached ? .pass : .unknown,
                     deviceReached ? "On. wayfare reached the device's developer services."
                        : "Turn it on in Settings › Privacy & Security › Developer Mode, then restart. iOS doesn't let apps read this setting, so wayfare confirms it through the tunnel once steps 1 and 3 are done.")
                step(3, "Paired", c.pairing != nil && deviceReached ? .pass : (c.pairing == nil || c.status(.device).isFailed ? .fail : .unknown),
                     c.status(.device).isFailed ? c.status(.device).detail : (c.pairing == nil ? "Import a pairing file, or get it from SideStore if you installed wayfare with SideStore." : "Pairing file imported. It's checked once the tunnel is on.")) {
                    Button("Import pairing file") { showImporter = true }
                    Button("Get from SideStore") { c.requestPairingFromSideStore() }
                }
                step(4, "Developer Disk Image mounted", c.status(.ddi).isOK ? .pass : (c.status(.ddi).isFailed ? .fail : .unknown),
                     c.status(.ddi).detail == "Waiting" ? "Downloaded and mounted automatically once paired." : c.status(.ddi).detail)
                step(5, "Test teleport", testPassed ? .pass : .unknown,
                     "Moves your location to Apple Park for a moment, then back.") {
                    Button(testing ? "Testing…" : "Run test") { runTest() }
                        .disabled(!c.isReady || testing)
                }
                Section {
                    Button("Retry checks") { c.retry() }
                    Button(testPassed ? "Start using wayfare" : "Skip for now") {
                        model.settings.hasCompletedOnboarding = true
                        dismiss()
                    }
                    .bold()
                }
            }
            .navigationTitle("Set up wayfare")
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.propertyList, .data, .item]) { result in
                if case .success(let url) = result {
                    do { try c.importPairing(from: url) } catch { model.alertMessage = error.localizedDescription }
                }
            }
        }
    }

    private var deviceReached: Bool { model.connection.status(.device).isOK }
    private var tunnelCheck: Check {
        let t = model.connection.status(.tunnel)
        return t.isOK ? .pass : (t.isFailed ? .fail : .unknown)
    }

    private var tunnelDetail: String {
        let t = model.connection.status(.tunnel)
        if t.isOK { return "On and answering." }
        if case .pending = t { return "Install WireGuard from the App Store, add the wayfare tunnel, then turn it on in WireGuard or Settings › VPN." }
        return t.detail
    }

    private func runTest() {
        testing = true
        Task {
            let park = Coordinate(latitude: 37.3349, longitude: -122.0090)
            await model.connection.send(park)
            let ok = model.connection.isReady
            try? await Task.sleep(for: .seconds(3))
            await model.connection.stopSimulation()
            testPassed = ok
            testing = false
        }
    }

    private func step(_ n: Int, _ title: String, _ check: Check, _ detail: String) -> some View {
        step(n, title, check, detail) { EmptyView() }
    }

    private func step<Actions: View>(_ n: Int, _ title: String, _ check: Check, _ detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol(check))
                    .font(.title3)
                    .foregroundStyle(color(check))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(n). \(title)").font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Step \(n), \(title), \(label(check)). \(detail)")
            actions()
        }
    }

    private func symbol(_ c: Check) -> String {
        switch c { case .pass: "checkmark.circle.fill"; case .fail: "xmark.circle.fill"; case .unknown: "circle.dashed" }
    }
    private func color(_ c: Check) -> Color {
        switch c { case .pass: .green; case .fail: .red; case .unknown: .secondary }
    }
    private func label(_ c: Check) -> String {
        switch c { case .pass: "done"; case .fail: "needs action"; case .unknown: "not checked yet" }
    }
}
