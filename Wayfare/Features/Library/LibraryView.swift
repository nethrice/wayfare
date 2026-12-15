import SwiftData
import SwiftUI
import WayfareCore

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \SavedPlace.createdAt, order: .reverse) private var places: [SavedPlace]
    @Query(sort: \SavedRoute.createdAt, order: .reverse) private var routes: [SavedRoute]
    @Query(sort: \RecentLocation.usedAt, order: .reverse) private var recents: [RecentLocation]
    @State private var tab = 0
    @State private var renamingPlace: SavedPlace?
    @State private var renamingRoute: SavedRoute?
    @State private var routeName = ""

    var body: some View {
        NavigationStack {
            List {
                switch tab {
                case 0:
                    if places.isEmpty {
                        empty("star", "No saved places", "Drop a pin and tap Save place.")
                    }
                    ForEach(places) { place in
                        row(place.name, place.coordinate, "star.fill")
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { renamingPlace = place }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    context.delete(place)
                                    try? context.save()
                                }
                            }
                    }
                    .onDelete { offsets in
                        offsets.map { places[$0] }.forEach(context.delete)
                        try? context.save()
                    }
                case 1:
                    if routes.isEmpty {
                        empty("point.topleft.down.to.point.bottomright.curvepath", "No saved routes", "Plan a trip and tap Save.")
                    }
                    ForEach(routes) { route in
                        Button {
                            open(route)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: route.mode.symbolName).frame(width: 28).foregroundStyle(.tint)
                                VStack(alignment: .leading) {
                                    Text(route.name)
                                    Text("\(route.stops.count) stops · \(model.settings.units.formatDistance(route.distance))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(minHeight: 44)
                        }
                        .tint(.primary)
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") {
                                routeName = route.name
                                renamingRoute = route
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                context.delete(route)
                                try? context.save()
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { routes[$0] }.forEach(context.delete)
                        try? context.save()
                    }
                default:
                    if recents.isEmpty {
                        empty("clock", "No recent locations", "Places you teleport to or travel to show up here.")
                    }
                    ForEach(recents) { recent in
                        row(recent.name, recent.coordinate, "clock")
                    }
                    .onDelete { offsets in
                        offsets.map { recents[$0] }.forEach(context.delete)
                        try? context.save()
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("Section", selection: $tab) {
                    Text("Places").tag(0)
                    Text("Routes").tag(1)
                    Text("Recents").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 6)
            }
            .placeRenamer($renamingPlace)
            .namePrompt("Rename route", message: "Choose a name for this saved route.",
                        isPresented: Binding(get: { renamingRoute != nil }, set: { if !$0 { renamingRoute = nil } }),
                        name: $routeName) { name in
                renamingRoute?.name = name
                try? context.save()
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { EditButton() }
            }
        }
    }

    private func empty(_ symbol: String, _ title: String, _ message: String) -> some View {
        MessageView(systemImage: symbol, title: title, message: message)
            .listRowBackground(Color.clear)
    }

    private func row(_ name: String, _ c: Coordinate, _ symbol: String) -> some View {
        Button {
            dismiss()
            model.select(c, name: name)
            model.focus(c)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 28).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text(name).lineLimit(1)
                    Text(formatCoordinate((c.latitude, c.longitude))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
        }
        .tint(.primary)
        .swipeActions(edge: .leading) {
            Button("Teleport") {
                dismiss()
                model.teleport(to: c, name: name)
                model.focus(c)
            }
            .tint(.blue)
        }
    }

    private func open(_ route: SavedRoute) {
        let stops = route.stops
        guard stops.count >= 2 else { return }
        dismiss()
        let planner = model.planner
        planner.reset()
        planner.mode = route.mode
        planner.start = stops.first
        planner.destination = stops.last
        planner.waypoints = Array(stops.dropFirst().dropLast())
        model.selectedPin = nil
        model.isPlanning = true
        model.sheetDetent = .medium
        if let first = stops.first { model.focus(first.coordinate, span: 0.05) }
        Task { await planner.calculate() }
    }
}
