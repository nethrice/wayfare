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
                    Text("Wayfare sets this iPhone's location through Apple's developer location service, over a private WireGuard tunnel that never leaves the phone. Work through the list once.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                step(1, "Developer Mode", deviceReached ? .pass : (c.status(.device).isFailed || c.status(.ddi).isFailed ? .fail : .unknown),
                     "Settings › Privacy & Security › Developer Mode, turn it on and restart. Wayfare confirms it once it reaches the device.")
                step(2, "WireGuard installed", wireGuardInstalled ? .pass : .fail,
                     "Install the free WireGuard app from the App Store.") {
                    if let store = WireGuardConfig.appStoreURL { Link("Open App Store", destination: store) }
                }
                step(3, "Tunnel added", model.settings.tunnelAdded || c.status(.tunnel).isOK ? .pass : .unknown,
                     "Share the Wayfare tunnel to WireGuard and allow the VPN configuration.") {
                    if let url = try? WireGuardConfig.writeFile() {
                        ShareLink(item: url) { Label("Add tunnel to WireGuard", systemImage: "plus.circle.fill") }
                            .simultaneousGesture(TapGesture().onEnded { model.settings.tunnelAdded = true })
                    }
                }
                step(4, "Tunnel on", c.status(.tunnel).isOK ? .pass : (c.status(.tunnel).isFailed ? .fail : .unknown),
                     c.status(.tunnel).isFailed ? c.status(.tunnel).detail : "Turn on the Wayfare tunnel in WireGuard or Settings › VPN, then come back.") {
                    if let url = WireGuardConfig.openAppURL { Link("Open WireGuard", destination: url) }
                }
                step(5, "Paired", c.pairing != nil && deviceReached ? .pass : (c.pairing == nil || c.status(.device).isFailed ? .fail : .unknown),
                     c.status(.device).isFailed ? c.status(.device).detail : "Import a pairing file, or get it from SideStore if you installed Wayfare with SideStore.") {
                    Button("Import pairing file") { showImporter = true }
                    Button("Get from SideStore") { c.requestPairingFromSideStore() }
                }
                step(6, "Developer Disk Image mounted", c.status(.ddi).isOK ? .pass : (c.status(.ddi).isFailed ? .fail : .unknown),
                     c.status(.ddi).detail == "Waiting" ? "Downloaded and mounted automatically once paired." : c.status(.ddi).detail)
                step(7, "Test teleport", testPassed ? .pass : .unknown,
                     "Moves your location to Apple Park for a moment, then back.") {
                    Button(testing ? "Testing…" : "Run test") { runTest() }
                        .disabled(!c.isReady || testing)
                }
                Section {
                    Button("Retry checks") { c.retry() }
                    Button(testPassed ? "Start using Wayfare" : "Skip for now") {
                        model.settings.hasCompletedOnboarding = true
                        dismiss()
                    }
                    .bold()
                }
            }
            .navigationTitle("Set up Wayfare")
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.propertyList, .data, .item]) { result in
                if case .success(let url) = result {
                    do { try c.importPairing(from: url) } catch { model.alertMessage = error.localizedDescription }
                }
            }
        }
    }

    private var deviceReached: Bool { model.connection.status(.device).isOK }
    private var wireGuardInstalled: Bool {
        WireGuardConfig.openAppURL.map { UIApplication.shared.canOpenURL($0) } ?? false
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
