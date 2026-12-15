import SwiftData
import SwiftUI
import WayfareCore

struct RoutePlannerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context

    var body: some View {
        @Bindable var planner = model.planner
        let units = model.settings.units
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Plan a trip").font(.title2.bold())
                    Spacer()
                    Button("Cancel") {
                        model.isPlanning = false
                        model.planner.reset()
                        model.sheetDetent = .height(120)
                    }
                    .buttonStyle(.glass)
                }

                stopsList

                Picker("Mode", selection: $planner.mode) {
                    ForEach(TravelMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbolName)
                            .labelStyle(.iconOnly)
                            .tag(mode)
                            .accessibilityLabel(mode.title)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: planner.mode) { _, _ in recalc() }

                speedControl(units: units)

                Picker("Speed style", selection: Bindable(model.settings).speedStyle) {
                    ForEach(SpeedStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)

                Toggle("Loop (keep going there and back)", isOn: $planner.loop)

                routeOptions(units: units)

                HStack(spacing: 10) {
                    Button {
                        model.startTrip()
                    } label: {
                        Label("Start", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(planner.selectedOption == nil)

                    Button {
                        guard let option = planner.selectedOption else { return }
                        context.insert(SavedRoute(name: planner.destination?.name ?? "Route", mode: planner.mode, stops: planner.allStops, distance: option.distance))
                        try? context.save()
                    } label: {
                        Label("Save", systemImage: "square.and.arrow.down")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.glass)
                    .disabled(planner.selectedOption == nil)
                }
            }
            .padding(20)
        }
    }

    private func recalc() {
        if model.planner.canRoute { Task { await model.planner.calculate() } }
    }

    private var stopsList: some View {
        let planner = model.planner
        return VStack(alignment: .leading, spacing: 6) {
            stopRow(symbol: "figure.stand", tint: .green, title: planner.start?.name ?? "Touch and hold the map to set a start") {
                planner.start = nil
                planner.invalidate()
            }
            ForEach(Array(planner.waypoints.enumerated()), id: \.element.id) { index, wp in
                stopRow(symbol: "\(index + 1).circle", tint: .orange, title: wp.name) {
                    planner.waypoints.remove(at: index)
                    planner.invalidate()
                    recalc()
                }
            }
            stopRow(symbol: "flag.checkered", tint: .red, title: planner.destination?.name ?? "Touch and hold the map to set a destination") {
                planner.destination = nil
                planner.invalidate()
            }
            if planner.start != nil && planner.destination != nil && planner.waypoints.count < TripPlanner.maxWaypoints {
                Text("Touch and hold the map to add a stop (up to \(TripPlanner.maxWaypoints)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func stopRow(symbol: String, tint: Color, title: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 26)
            Text(title).lineLimit(1)
            Spacer()
            Button(action: remove) {
                Image(systemName: "minus.circle")
                    .frame(width: 44, height: 36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Remove \(title)")
        }
    }

    private func speedControl(units: UnitSystem) -> some View {
        @Bindable var planner = model.planner
        let range = planner.mode.speedRangeKmh
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Speed")
                Spacer()
                Text("\(Int(units.displaySpeed(fromKmh: planner.speedKmh).rounded())) \(units.speedUnit)")
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $planner.speedKmh, in: range, step: range.upperBound - range.lowerBound > 50 ? 1 : 0.5) {
                Text("Speed")
            } onEditingChanged: { editing in
                if !editing { planner.invalidate(); recalc() }
            }
            .accessibilityValue("\(Int(units.displaySpeed(fromKmh: planner.speedKmh).rounded())) \(units.speedUnit)")
        }
    }

    @ViewBuilder
    private func routeOptions(units: UnitSystem) -> some View {
        let planner = model.planner
        if planner.isRouting {
            HStack { ProgressView(); Text("Finding routes…").foregroundStyle(.secondary) }
        } else if !planner.canRoute {
            MessageView(systemImage: "point.topleft.down.to.point.bottomright.curvepath", title: "Add a start and a destination",
                        message: "Touch and hold the map. The first point is the start, the next one the destination.")
        } else if planner.options.isEmpty {
            Button("Find routes") { recalc() }.buttonStyle(.glass)
        } else {
            if let error = planner.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
            VStack(spacing: 8) {
                ForEach(planner.options) { option in
                    let selected = option.id == planner.selectedOption?.id
                    Button {
                        planner.selectedOptionID = option.id
                    } label: {
                        HStack {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).font(.headline)
                                Text(details(option, units: units))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .contentShape(.rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .glassEffect(selected ? .regular.tint(.accentColor.opacity(0.25)).interactive() : .regular.interactive(), in: .rect(cornerRadius: 16))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func details(_ option: RouteOption, units: UnitSystem) -> String {
        var parts = [units.formatDistance(option.distance)]
        if let apple = option.appleETA { parts.append("Apple \(DurationText.short(apple))") }
        parts.append("Simulated \(DurationText.short(model.planner.simulatedETA(for: option, style: model.settings.speedStyle)))")
        return parts.joined(separator: " · ")
    }
}
