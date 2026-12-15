import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ConnectionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var copied = false

    var body: some View {
        let connection = model.connection
        NavigationStack {
            List {
                Section {
                    ForEach(ConnectionStage.allCases) { stage in
                        StageRow(stage: stage, status: connection.status(stage))
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    if model.isDemo {
                        Text("Demo mode: locations are not sent to the iPhone.")
                    }
                }

                Section {
                    Button {
                        connection.retry()
                    } label: {
                        Label(connection.isConnecting ? "Connecting…" : "Retry connection", systemImage: "arrow.clockwise")
                    }
                    .disabled(connection.isConnecting)
                }

                Section("WireGuard tunnel") {
                    WireGuardActions()
                }

                Section {
                    PairingActions(showImporter: $showImporter)
                } header: {
                    Text("Pairing")
                } footer: {
                    Text("iOS 26.4 and later need a remote pairing (RPPairing) file. iOS 17.4 to 26.3 can use a lockdown pairing file from idevice_pair, iloader or SideStore.")
                }

                Section("Diagnostics") {
                    Button {
                        UIPasteboard.general.string = connection.diagnostics
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy diagnostics", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    ShareLink(item: connection.diagnostics) {
                        Label("Share diagnostics", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.propertyList, .data, .item]) { result in
                switch result {
                case .success(let url):
                    do { try connection.importPairing(from: url) } catch { model.alertMessage = error.localizedDescription }
                case .failure(let error):
                    model.alertMessage = "The file could not be opened: \(error.localizedDescription)"
                }
            }
        }
        .presentationDetents([.large])
    }
}

struct StageRow: View {
    let stage: ConnectionStage
    let status: StageStatus

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: stage.symbol)
                .frame(width: 28)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(stage.title).font(.body.weight(.medium))
                Text(status.detail)
                    .font(.footnote)
                    .foregroundStyle(status.isFailed ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .progress(let p, _) = status {
                    ProgressView(value: p)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: status.symbol)
                .foregroundStyle(status.color)
                .symbolEffect(.rotate, isActive: isWorking)
                .contentTransition(.symbolEffect(.replace))
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(stage.title): \(status.detail)")
    }

    private var isWorking: Bool {
        switch status {
        case .working, .progress: true
        default: false
        }
    }
}

/// Rows for the connection sheet: add to WireGuard, save to Files, copy, App Store.
struct WireGuardActions: View {
    @State private var copied = false

    var body: some View {
        WireGuardShareButton { Label("Add tunnel to WireGuard", systemImage: "plus.circle.fill") }
        WireGuardSaveButton { Label("Save config to Files", systemImage: "folder") }
        Button {
            UIPasteboard.general.string = WireGuardConfig.text
            copied = true
        } label: {
            Label(copied ? "Copied" : "Copy configuration", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        if let store = WireGuardConfig.appStoreURL {
            Link(destination: store) {
                Label("Get WireGuard on the App Store", systemImage: "bag")
            }
        }
        Text(WireGuardConfig.instructions)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// Two side-by-side glass buttons for cards (main sheet and setup checklist).
struct WireGuardCardButtons: View {
    var body: some View {
        HStack(spacing: 10) {
            WireGuardShareButton {
                Label("Add to WireGuard", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.glassProminent)
            WireGuardSaveButton {
                Label("Save as file", systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.glass)
        }
        .font(.subheadline.weight(.semibold))
    }
}

/// Shares `wayfare.conf`; pick WireGuard in the share sheet to import it.
struct WireGuardShareButton<Content: View>: View {
    @ViewBuilder var label: () -> Content

    var body: some View {
        if let url = try? WireGuardConfig.writeFile() {
            ShareLink(item: url, preview: SharePreview("wayfare tunnel", image: Image(systemName: "network.badge.shield.half.filled")), label: label)
        }
    }
}

/// Saves `wayfare.conf` to Files, for importing from inside the WireGuard app (+ › Create from file).
struct WireGuardSaveButton<Content: View>: View {
    @ViewBuilder var label: () -> Content
    @State private var fileURL: URL?
    @State private var exporting = false

    var body: some View {
        Button {
            fileURL = try? WireGuardConfig.writeFile()
            exporting = fileURL != nil
        } label: {
            label()
        }
        .fileMover(isPresented: $exporting, file: fileURL) { _ in }
    }
}

struct PairingActions: View {
    @Environment(AppModel.self) private var model
    @Binding var showImporter: Bool

    var body: some View {
        if let pairing = model.connection.pairing, !model.isDemo {
            LabeledContent("Current file", value: pairing.kind.title)
            LabeledContent("Imported", value: pairing.importedAt.formatted(date: .abbreviated, time: .shortened))
        } else if !model.isDemo {
            Text("No pairing file yet.").foregroundStyle(.secondary)
        }
        Button {
            showImporter = true
        } label: {
            Label("Import pairing file", systemImage: "doc.badge.plus")
        }
        Button {
            model.connection.requestPairingFromSideStore()
        } label: {
            Label("Get from SideStore", systemImage: "arrow.down.app")
        }
        .disabled(!(PairingStore.sideStoreRequestURL.map { UIApplication.shared.canOpenURL($0) } ?? false))
        if model.connection.pairing != nil, !model.isDemo {
            Button(role: .destructive) {
                model.connection.removePairing()
            } label: {
                Label("Remove pairing file", systemImage: "trash")
            }
        }
    }
}
