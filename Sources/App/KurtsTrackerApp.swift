import SwiftData
import SwiftUI

@main
struct KurtsTrackerApp: App {
    @State private var router = AppRouter()
    @State private var store: Result<ModelContainer, Error> = Self.openStore()

    init() { ReminderCenter.shared.start() }

    var body: some Scene {
        WindowGroup {
            // Unit tests bring their own in-memory store, so the host app stays empty for them.
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
                Color.clear
            } else {
                switch store {
                case .success(let container):
                    RootView().environment(router).modelContainer(container)
                case .failure(let error):
                    // Never wipe the store here: it may hold years of grades.
                    ContentUnavailableView {
                        Label("Couldn't open your data", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text("Nothing was deleted. Close the app and open it again.\n\n\(error.localizedDescription)")
                    } actions: {
                        Button { store = Self.openStore() } label: { Text("Try again").onAccent() }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    @MainActor
    private static func openStore() -> Result<ModelContainer, Error> {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return Result { try AppStore.makeContainer(inMemory: true) }
        }
        return Result {
            let container = try AppStore.makeContainer()
            try SeedImporter.seedIfNeeded(container.mainContext)
            return container
        }
    }
}

struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    /// Changes after a restore, so no pushed screen keeps showing a course that was replaced.
    @State private var restoreCount = 0

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            Tab("Home", systemImage: "house", value: AppTab.home) { HomeView() }
            Tab("Tasks", systemImage: "checklist", value: AppTab.tasks) { TasksView().id(restoreCount) }
            Tab("Courses", systemImage: "calendar", value: AppTab.courses) { CoursesScheduleView().id(restoreCount) }
            Tab("Grades", systemImage: "graduationcap", value: AppTab.grades) { GradesView().id(restoreCount) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .trackerDataRestored)) { _ in restoreCount += 1 }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in
            ReminderCenter.shared.syncSoon(context)
        }
        .onChange(of: scenePhase, initial: true) { old, phase in
            if phase == .background || old == phase { SnapshotBackupService.shared.run(context) }
            if phase != .inactive { ReminderCenter.shared.syncSoon(context) }
        }
        .onChange(of: ReminderCenter.shared.requestedTab, initial: true) { _, tab in
            guard let tab else { return }
            if tab == .courses { router.openCurrentSchedule() } else { router.openCurrentTasks() }
            ReminderCenter.shared.requestedTab = nil
        }
    }
}
