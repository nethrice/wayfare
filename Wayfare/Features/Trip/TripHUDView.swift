import SwiftUI
import WayfareCore

struct TripHUDView: View {
    @Environment(AppModel.self) private var model
    let namespace: Namespace.ID

    var body: some View {
        let runner = model.runner
        let units = model.settings.units
        let state = runner.state
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Int(units.speed(fromMetersPerSecond: state?.speed ?? 0).rounded()))")
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                        Text(units.speedUnit).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Speed \(Int(units.speed(fromMetersPerSecond: state?.speed ?? 0).rounded())) \(units.speedUnit)")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(state.map { DurationText.short($0.eta) } ?? "–")
                            .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                        Text(state.map { "\(units.formatDistance($0.remainingDistance)) left" } ?? "Preparing")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .animation(.default, value: state?.elapsed)

                ProgressView(value: state?.progress ?? 0)
                    .tint(.accentColor)
                    .accessibilityLabel("Trip progress")

                if let state, let instruction = state.instruction {
                    HStack(spacing: 12) {
                        Image(systemName: instruction.symbolName)
                            .font(.title2.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.tint(.accentColor.opacity(0.3)), in: .rect(cornerRadius: 12))
                        VStack(alignment: .leading) {
                            Text(instruction.text).font(.headline).lineLimit(2)
                            if let d = state.distanceToInstruction {
                                Text("In \(units.formatDistance(d))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                } else if state?.isReturning == true {
                    Label("Heading back to the start", systemImage: "arrow.uturn.backward")
                        .font(.headline)
                } else if state?.phase == .finished {
                    Label("Arrived. Holding position.", systemImage: "mappin.circle.fill")
                        .font(.headline)
                }

                if state?.phase == .stoppedAtStop {
                    Label("Stopped for a moment", systemImage: "hand.raised.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if runner.isRunning {
                    HStack(spacing: 10) {
                        Button {
                            runner.togglePause()
                        } label: {
                            Image(systemName: runner.isPaused ? "play.fill" : "pause.fill")
                                .font(.headline)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.glass)
                        .glassEffectID("primary", in: namespace)
                        .accessibilityLabel(runner.isPaused ? "Resume" : "Pause")

                        Menu {
                            ForEach([0.5, 1, 1.5, 2, 3, 4], id: \.self) { m in
                                Button("\(m.formatted())×") { model.runner.multiplier = m }
                            }
                        } label: {
                            Text("\(runner.multiplier.formatted())×")
                                .font(.headline.monospacedDigit())
                                .frame(minWidth: 56, minHeight: 44)
                        }
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .accessibilityLabel("Speed multiplier \(runner.multiplier.formatted()) times")

                        Button(role: .destructive) {
                            model.endTrip()
                        } label: {
                            Label("End trip", systemImage: "stop.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.red)
                    }
                } else {
                    Button {
                        model.endTrip()
                        model.runner.stop()
                    } label: {
                        Label("Done", systemImage: "checkmark")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glassProminent)
                    .glassEffectID("primary", in: namespace)
                }
            }
            .padding(20)
        }
    }
}
