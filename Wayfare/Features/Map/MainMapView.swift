@preconcurrency import MapKit
import SwiftUI
import WayfareCore

struct MainMapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        MapReader { proxy in
            Map(position: $model.cameraPosition) {
                mapContent
            }
            .mapStyle(mapStyle)
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                model.search.setRegion(center: Coordinate(context.region.center))
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                    .onEnded { value in
                        guard case .second(true, let drag?) = value,
                              let c = proxy.convert(drag.location, from: .local) else { return }
                        let coordinate = Coordinate(c)
                        if model.isPlanning {
                            model.addPlanningPoint(coordinate)
                        } else if model.sheetContext != .trip {
                            model.search.query = ""
                            model.select(coordinate)
                        }
                    }
            )
            .accessibilityLabel("Map. Touch and hold to drop a pin.")
        }
        .ignoresSafeArea()
        .safeAreaInset(edge: .top) { TopBar() }
        .overlay(alignment: .topTrailing) {
            MapControlCluster()
                .padding(.trailing, 12)
                .padding(.top, 76)
        }
        .overlay(alignment: .topLeading) {
            if model.isSimulating {
                StopButton()
                    .padding(.leading, 12)
                    .padding(.top, 76)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: model.isSimulating)
        .sheet(isPresented: .constant(true)) {
            BottomSheet()
                .environment(model)
                .presentationDetents([.height(120), .height(220), .medium, .large], selection: $model.sheetDetent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .interactiveDismissDisabled()
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.pinDropCount)
        .sensoryFeedback(.success, trigger: model.teleportCount)
        .sensoryFeedback(.start, trigger: model.tripStartCount)
        .sensoryFeedback(.stop, trigger: model.stopCount)
    }

    private var mapStyle: MapStyle {
        switch model.settings.mapStyle {
        case .standard: .standard(elevation: .realistic, pointsOfInterest: .all)
        case .hybrid: .hybrid(elevation: .realistic)
        case .imagery: .imagery(elevation: .realistic)
        }
    }

    @MapContentBuilder
    private var mapContent: some MapContent {
        // Trip: traveled part dimmed, remaining part vivid.
        if model.sheetContext == .trip, model.runner.route.count > 1 {
            let split = model.runner.traveledSplit
            let traveled = Array(model.runner.route[0...max(0, split)]).map(\.cl)
            let remaining = Array(model.runner.route[max(0, split)...]).map(\.cl)
            if traveled.count > 1 {
                MapPolyline(coordinates: traveled)
                    .stroke(.gray.opacity(0.55), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if remaining.count > 1 {
                MapPolyline(coordinates: remaining)
                    .stroke(LinearGradient(colors: [.blue, .cyan], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            }
        }

        // Planning: alternates in gray, selected route as gradient.
        if model.isPlanning {
            ForEach(model.planner.options) { option in
                if option.id != model.planner.selectedOption?.id {
                    MapPolyline(coordinates: option.coordinates.map(\.cl))
                        .stroke(.gray.opacity(0.6), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: option.isStraightLine ? [6, 8] : []))
                }
            }
            if let selected = model.planner.selectedOption {
                MapPolyline(coordinates: selected.coordinates.map(\.cl))
                    .stroke(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round, dash: selected.isStraightLine ? [8, 8] : []))
            }
            ForEach(Array(model.planner.allStops.enumerated()), id: \.element.id) { index, stop in
                let isLast = index == model.planner.allStops.count - 1 && model.planner.destination != nil
                Marker(stop.name, systemImage: index == 0 && model.planner.start != nil ? "figure.stand" : (isLast ? "flag.checkered" : "\(index).circle"), coordinate: stop.coordinate.cl)
                    .tint(isLast ? .red : (index == 0 ? .green : .orange))
            }
        }

        if let pin = model.selectedPin, !model.isPlanning {
            Marker(pin.name ?? "Dropped pin", systemImage: "mappin", coordinate: pin.coordinate.cl)
                .tint(.red)
        }

        if let pos = model.simulatedPosition {
            Annotation("Simulated location", coordinate: pos.cl, anchor: .center) {
                SimulatedPositionView(heading: model.runner.isRunning ? model.runner.state?.heading : nil)
            }
            .annotationTitles(.hidden)
        }
    }
}

/// Blue dot with a pulsing halo; shows a heading wedge while moving.
struct SimulatedPositionView: View {
    var heading: Double?
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(.blue.opacity(0.22))
                .frame(width: 64, height: 64)
                .scaleEffect(pulse ? 1 : 0.45)
                .opacity(pulse ? 0 : 1)
            if let heading {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.blue)
                    .offset(y: -20)
                    .rotationEffect(.degrees(heading))
            }
            Circle()
                .fill(.white)
                .frame(width: 24, height: 24)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            Circle()
                .fill(.blue)
                .frame(width: 17, height: 17)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulse = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Simulated location")
    }
}

struct StopButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(role: .destructive) {
            model.stopEverything()
        } label: {
            Label("Stop", systemImage: "stop.fill")
                .font(.headline)
                .padding(.horizontal, 6)
                .frame(minHeight: 36)
        }
        .buttonStyle(.glassProminent)
        .tint(.red)
        .accessibilityLabel("Stop simulating and return to your real location")
    }
}

struct MapControlCluster: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                Menu {
                    Picker("Map style", selection: Bindable(model.settings).mapStyle) {
                        ForEach(MapStyleChoice.allCases) { style in
                            Label(style.title, systemImage: style.symbol).tag(style)
                        }
                    }
                } label: {
                    Image(systemName: model.settings.mapStyle.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Map style")

                GlassIconButton(systemImage: "location.viewfinder", label: "Center on simulated location") {
                    if let pos = model.simulatedPosition ?? model.selectedPin?.coordinate {
                        model.focus(pos)
                    }
                }
                .disabled(model.simulatedPosition == nil && model.selectedPin == nil)

                GlassIconButton(systemImage: "books.vertical", label: "Library") {
                    model.activeSheet = .library
                }
            }
        }
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var search = model.search
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Search, coordinates or map link", text: $search.query)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit(submit)
                        .accessibilityLabel("Search places, coordinates or map links")
                    if !search.query.isEmpty {
                        Button {
                            search.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 32, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .glassEffect(.regular.interactive(), in: .capsule)

                StatusPill()
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
        .onChange(of: search.query) { _, q in
            if !q.isEmpty { model.sheetDetent = .medium }
        }
    }

    private func submit() {
        if let parsed = model.search.parsed {
            focused = false
            model.search.query = ""
            model.select(parsed.coordinate, name: parsed.label)
            model.focus(parsed.coordinate)
        }
    }
}

struct StatusPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.connection.summary
        Button {
            model.activeSheet = .connection
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(summary.color)
                    .frame(width: 9, height: 9)
                Image(systemName: summary.symbol)
                    .symbolEffect(.bounce, value: summary.title)
                    .foregroundStyle(summary.color)
                    .font(.footnote.weight(.semibold))
                Text(summary.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Connection status: \(summary.title)")
        .accessibilityHint("Opens connection details")
    }
}
