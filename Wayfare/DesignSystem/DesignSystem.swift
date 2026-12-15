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

/// An alert with a text field for naming or renaming a saved item.
struct NamePromptModifier: ViewModifier {
    let title: String
    let message: String
    @Binding var isPresented: Bool
    @Binding var name: String
    let confirmTitle: String
    let onConfirm: (String) -> Void

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $isPresented) {
            TextField("Name", text: $name)
                .textInputAutocapitalization(.words)
            Button(confirmTitle) {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { onConfirm(trimmed) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(message)
        }
    }
}

extension View {
    func namePrompt(_ title: String, message: String, isPresented: Binding<Bool>, name: Binding<String>,
                    confirmTitle: String = "Save", onConfirm: @escaping (String) -> Void) -> some View {
        modifier(NamePromptModifier(title: title, message: message, isPresented: isPresented, name: name,
                                    confirmTitle: confirmTitle, onConfirm: onConfirm))
    }
}

/// State for renaming a saved place from a long-press menu.
struct PlaceRenamer: ViewModifier {
    @Binding var place: SavedPlace?
    @State private var name = ""
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content
            .namePrompt("Rename place", message: "Choose a name for this saved place.",
                        isPresented: Binding(get: { place != nil }, set: { if !$0 { place = nil } }),
                        name: $name) { newName in
                place?.name = newName
                try? context.save()
            }
            .onChange(of: place?.id) { name = place?.name ?? "" }
    }
}

extension View {
    func placeRenamer(_ place: Binding<SavedPlace?>) -> some View { modifier(PlaceRenamer(place: place)) }
}
