import SwiftData
import SwiftUI
import UIKit
import WayfareCore

/// The persistent bottom sheet. Its content follows context: idle, search, pin, planning, trip.
struct BottomSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass

    var body: some View {
        @Bindable var model = model
        GlassEffectContainer(spacing: 12) {
            Group {
                switch model.sheetContext {
                case .idle: IdleSheetView()
                case .searching: SearchResultsView()
                case .pin: PlaceCard(namespace: glass)
                case .planning: RoutePlannerView()
                case .trip: TripHUDView(namespace: glass)
                }
            }
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: model.sheetContext)
        .sheet(item: $model.activeSheet) { sheet in
            Group {
                switch sheet {
                case .connection: ConnectionSheet()
                case .library: LibraryView()
                case .settings: SettingsView()
                case .onboarding: OnboardingView().interactiveDismissDisabled()
                }
            }
            .modelAlerts(enabled: true)
            .environment(model)
        }
        .modelAlerts(enabled: model.activeSheet == nil)
    }
}

// MARK: Alerts

/// Shows the model's pending alerts. A view that already presents a sheet can't show an alert, so this
/// is attached to both the bottom sheet and whatever sheet is on top of it; only the top one is enabled.
private struct ModelAlerts: ViewModifier {
    @Environment(AppModel.self) private var model
    let enabled: Bool

    func body(content: Content) -> some View {
        content
            .alert("Import pairing file?", isPresented: Binding(get: { enabled && model.pendingPairingData != nil }, set: { if !$0 { model.pendingPairingData = nil } })) {
                Button("Import") { model.confirmPendingPairing() }
                Button("Cancel", role: .cancel) { model.pendingPairingData = nil }
            } message: {
                Text("Another app sent wayfare a pairing file. It lets wayfare control developer services on this iPhone. Import it only if you asked for it.")
            }
            .alert("Something went wrong", isPresented: Binding(get: { enabled && model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })) {
                Button("OK", role: .cancel) { model.alertMessage = nil }
            } message: {
                Text(model.alertMessage ?? "")
            }
    }
}

private extension View {
    func modelAlerts(enabled: Bool) -> some View { modifier(ModelAlerts(enabled: enabled)) }
}

// MARK: Idle

struct IdleSheetView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \RecentLocation.usedAt, order: .reverse) private var recents: [RecentLocation]
    @Query(sort: \SavedPlace.createdAt, order: .reverse) private var saved: [SavedPlace]
    @Environment(\.modelContext) private var context
    @State private var renaming: SavedPlace?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if !model.connection.isReady && !model.isDemo {
                    connectionHint
                    if !model.connection.status(.tunnel).isOK {
                        tunnelCard
                    }
                }
                section("Saved", items: saved.prefix(8).map { ($0.name, $0.coordinate, "star.fill", $0) })
                section("Recent", items: recents.prefix(10).map { ($0.name, $0.coordinate, "clock", nil) })
                if saved.isEmpty && recents.isEmpty {
                    MessageView(systemImage: "hand.tap", title: "Drop a pin to begin",
                                message: "Touch and hold anywhere on the map, or search for a place. Then tap Teleport or Start trip.")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .placeRenamer($renaming)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("wayfare").font(.title2.bold())
                Text(model.isSimulating ? "Holding a simulated location" : "Long-press the map to pick a place")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.activeSheet = .settings
            } label: {
                Image(systemName: "gearshape")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Settings")
        }
    }

    private var tunnelCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("WireGuard tunnel", systemImage: "network.badge.shield.half.filled")
                .font(.headline)
            Text("Add the wayfare tunnel to WireGuard once, then turn it on. If WireGuard isn't in the share sheet, save the file and import it in WireGuard with + › Create from file or archive.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            WireGuardCardButtons()
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private var connectionHint: some View {
        Button {
            model.activeSheet = .connection
        } label: {
            HStack(spacing: 12) {
                Image(systemName: model.connection.summary.symbol)
                    .foregroundStyle(model.connection.summary.color)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.connection.summary.title).font(.headline)
                    Text(model.connection.lastError ?? "Connecting to this iPhone's developer services…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        .accessibilityHint("Opens connection details")
    }

    @ViewBuilder
    private func section(_ title: String, items: [(String, Coordinate, String, SavedPlace?)]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    Button {
                        model.select(item.1, name: item.0)
                        model.focus(item.1)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.2)
                                .foregroundStyle(.tint)
                                .frame(width: 28)
                            VStack(alignment: .leading) {
                                Text(item.0).lineLimit(1)
                                Text(formatCoordinate((item.1.latitude, item.1.longitude)))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if let place = item.3 {
                            Button("Rename", systemImage: "pencil") { renaming = place }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                context.delete(place)
                                try? context.save()
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Search

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let search = model.search
        List {
            if let parsed = search.parsed {
                Button {
                    pick(parsed.coordinate, parsed.label)
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(parsed.label ?? "Go to coordinates")
                            Text(formatCoordinate((parsed.coordinate.latitude, parsed.coordinate.longitude)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "scope")
                    }
                }
            } else if let error = search.errorMessage {
                MessageView(systemImage: "wifi.exclamationmark", title: "Search unavailable", message: error)
                    .listRowBackground(Color.clear)
            } else if search.isSearching && search.completions.isEmpty {
                HStack {
                    ProgressView()
                    Text("Searching…").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
            } else if search.completions.isEmpty {
                MessageView(systemImage: "magnifyingglass", title: "No results",
                            message: "Try another name, paste coordinates like 37.3349, -122.0090, or paste an Apple Maps or Google Maps link.")
                    .listRowBackground(Color.clear)
            } else {
                ForEach(search.completions) { item in
                    Button {
                        Task {
                            if let result = await search.resolve(item) { pick(result.0, result.1) }
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.title)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 44, alignment: .leading)
                    }
                    .tint(.primary)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func pick(_ c: Coordinate, _ name: String?) {
        model.search.query = ""
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        model.select(c, name: name)
        model.focus(c)
    }
}

// MARK: Place card

struct PlaceCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    let namespace: Namespace.ID
    @State private var copied = false
    @Query private var savedPlaces: [SavedPlace]
    @State private var naming = false
    @State private var draftName = ""
    @State private var renaming: SavedPlace?
    @State private var savedCount = 0

    /// The saved place at this pin, if any (within 15 m).
    private func existing(_ pin: PinSelection) -> SavedPlace? {
        savedPlaces.first { Geodesy.distance($0.coordinate, pin.coordinate) < 15 }
    }

    var body: some View {
        if let pin = model.selectedPin {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            if pin.isResolving && pin.name == nil {
                                Text("Dropped pin").font(.title2.bold()).redacted(reason: .placeholder)
                            } else {
                                Text(pin.name ?? "Dropped pin").font(.title2.bold()).lineLimit(2)
                            }
                            if let address = pin.address {
                                Text(address).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            model.selectedPin = nil
                            model.sheetDetent = .height(120)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.headline)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Close place card")
                    }

                    Button {
                        UIPasteboard.general.string = formatCoordinate((pin.coordinate.latitude, pin.coordinate.longitude))
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : formatCoordinate((pin.coordinate.latitude, pin.coordinate.longitude)),
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.callout.monospacedDigit())
                            .contentTransition(.symbolEffect(.replace))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityHint("Copies the coordinates")
                    .sensoryFeedback(.selection, trigger: copied)

                    HStack(spacing: 10) {
                        Button {
                            model.teleport(to: pin.coordinate, name: pin.name ?? "Dropped pin")
                            model.selectedPin = nil
                        } label: {
                            Label("Teleport", systemImage: "location.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.glassProminent)
                        .glassEffectID("primary", in: namespace)
                        .accessibilityHint("Sets this iPhone's location here")

                        Button {
                            model.beginPlanning(to: RouteStop(name: pin.name ?? "Dropped pin", coordinate: pin.coordinate))
                        } label: {
                            Label("Start trip", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.glass)
                    }

                    let saved = existing(pin)
                    Button {
                        if let saved {
                            renaming = saved
                        } else {
                            draftName = pin.name ?? "Saved place"
                            naming = true
                        }
                    } label: {
                        Label(saved.map { "Saved as \($0.name)" } ?? "Save place", systemImage: saved == nil ? "star" : "star.fill")
                            .lineLimit(1)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glass)
                    .tint(saved == nil ? nil : .yellow)
                    .accessibilityHint(saved == nil ? "Saves this place with a name you choose" : "Already saved. Tap to rename.")
                    .placeRenamer($renaming)
                }
                .padding(20)
            }
            .namePrompt("Save place", message: "Choose a name for this place.", isPresented: $naming, name: $draftName) { name in
                context.insert(SavedPlace(name: name, coordinate: pin.coordinate))
                try? context.save()
                savedCount += 1
            }
            .sensoryFeedback(.success, trigger: savedCount)
            .onChange(of: pin.id) { copied = false }
        }
    }
}
