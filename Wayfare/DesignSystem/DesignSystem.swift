import SwiftUI

extension Color {
    static let wayfareAccent = Color.accentColor
}

/// A 44 pt circular Liquid Glass icon button used in floating clusters.
struct GlassIconButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }
}

/// Empty / error / loading message block in plain language.
struct MessageView: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.glass)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
    }
}

extension StageStatus {
    var color: Color {
        switch self {
        case .pending: .secondary
        case .working, .progress: .orange
        case .ok: .green
        case .failed: .red
        }
    }

    var symbol: String {
        switch self {
        case .pending: "circle.dotted"
        case .working, .progress: "arrow.triangle.2.circlepath"
        case .ok: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}

extension ConnectionSummary {
    var color: Color {
        switch self {
        case .ready: .green
        case .simulating: .blue
        case .starting, .connecting: .orange
        case .wireGuardOff, .notPaired, .error: .red
        }
    }

    var symbol: String {
        switch self {
        case .ready: "checkmark.circle.fill"
        case .simulating: "location.fill"
        case .starting, .connecting: "arrow.triangle.2.circlepath"
        case .wireGuardOff: "network.slash"
        case .notPaired: "key.slash"
        case .error: "exclamationmark.triangle.fill"
        }
    }
}

func formatCoordinate(_ c: (latitude: Double, longitude: Double)) -> String {
    String(format: "%.6f, %.6f", c.latitude, c.longitude)
}
