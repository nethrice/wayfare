import SwiftData
import SwiftUI

@main
struct WayfareApp: App {
    @State private var model: AppModel
    private let container: ModelContainer

    init() {
        let demo = ProcessInfo.processInfo.arguments.contains("-demo")
        _model = State(initialValue: AppModel(demo: demo))
        let schema = Schema([SavedPlace.self, SavedRoute.self, RecentLocation.self])
        if let c = try? ModelContainer(for: schema) {
            container = c
        } else if let c = try? ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true)) {
            // The on-disk store could not be opened; keep the app usable with an in-memory store.
            Log.app.error("SwiftData store unavailable, using in-memory store")
            container = c
        } else {
            preconditionFailure("SwiftData could not create even an in-memory store")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.handle(url: $0) }
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        MainMapView()
            .task {
                model.modelContext = context
                await model.connection.bootstrap()
                if model.isDemo {
                    model.settings.hasCompletedOnboarding = true
                    model.runDemo()
                } else if !model.settings.hasCompletedOnboarding {
                    model.activeSheet = .onboarding
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !model.connection.isReady, !model.connection.isConnecting {
                    model.connection.retry()
                }
            }
    }
}
