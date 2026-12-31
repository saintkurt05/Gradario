import SwiftData
import SwiftUI

/// Pushed by value, so an open course stays open when today's class list changes.
struct HomeCourseRoute: Hashable {
    var courseID: PersistentIdentifier
    /// Opens the course with its grade target expanded.
    var opensTarget = false
}

/// Root of the Home tab. Owns its NavigationStack.
struct HomeView: View {
    @Environment(AppRouter.self) private var router
    @Query private var terms: [Term]
    @Query private var allTasks: [TaskItem]
    /// Queried so that schedule edits made in another tab show up here at once.
    @Query private var allSlots: [ScheduleSlot]
    @AppStorage(SettingsKey.userName) private var userName = "Kurt"
    @State private var now = Date.now
    @State private var actions = TaskActionCenter()
    @State private var showsPersonal = false
    private var weightDismissal = WeightBannerDismissal()

    private static let deadlineLimit = 5

    private var term: Term? { terms.first { $0.status == .active } }

    var body: some View {
        RestoreGated {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        header
                        if let cluster, weightDismissal.shows(cluster) {
                            Card {
                                WeightBanner(cluster: cluster) { weightDismissal.dismiss(cluster) }
                                    .padding(.vertical, -8)
                            }
                        }
                        HomeMetrics(tasks: openTasks, summary: GradeEngine.summary(terms: terms), now: now)
                        HomeClassesSection(slots: slots, now: now)
                        if let closestJump { HomeClosestJump(jump: closestJump, now: now) }
                        deadlines
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .background(Color(.systemGroupedBackground))
                .navigationTitle("Home")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: HomeCourseRoute.self) { CourseDetailView(courseID: $0.courseID, opensTarget: $0.opensTarget) }
                .toolbar {
                    // The greeting is the visible title; "Home" only names the back button.
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showsPersonal = true } label: { Image(systemName: backupNeedsAttention ? "person.crop.circle.badge.exclamationmark" : "person.crop.circle") }
                            .accessibilityLabel(backupNeedsAttention ? "Personal and data, backup needs attention" : "Personal and data")
                    }
                }
                .homeTasksClock($now)
                .taskActions(actions)
            }
        }
        // Outside the gate: a restore runs from this sheet.
        .sheet(isPresented: $showsPersonal) { PersonalView() }
    }

    private var backupNeedsAttention: Bool { SnapshotBackupService.shared.folderProblem != nil || SnapshotBackupService.shared.localProblem != nil }

    private var openTasks: [TaskItem] {
        guard let term else { return [] }
        return allTasks.filter { !$0.isDone && $0.term?.id == term.id }.sorted(by: TaskOrder.byDueDate)
    }

    private var slots: [ScheduleSlot] {
        guard let term else { return [] }
        return allSlots.filter { $0.term?.id == term.id }
    }

    /// Worked out here, not in the card, so the queries above refresh it when a score changes in another tab.
    private var closestJump: StudyJump? { StudyROIRanker.rank(terms: terms.filter(\.isLive)).first }

    /// Too much graded work due close together, or nil in a normal week.
    private var cluster: WeightCluster? { WeightClusterDetector.peak(in: allTasks.filter(\.isLive), now: now) }

    /// Open tasks plus the ones ticked a moment ago.
    private var listedTasks: [TaskItem] {
        guard let term else { return [] }
        return allTasks.filter { (!$0.isDone || actions.isLingering($0)) && $0.term?.id == term.id }.sorted(by: TaskOrder.byDueDate)
    }

    // MARK: Header

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: now)
        let words = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let name = userName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? words : "\(words), \(name)"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(greeting).font(.title.bold()).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { dateAndTerm }
                VStack(alignment: .leading, spacing: 8) { dateAndTerm }
            }
        }
    }

    @ViewBuilder private var dateAndTerm: some View {
        Text(HomeTasksFormat.longDay(now)).font(.subheadline).foregroundStyle(.secondary)
        if let term { Pill(term.code, tint: .accentColor).accessibilityLabel(term.longName) }
    }

    // MARK: Deadlines

    private var deadlines: some View {
        let tasks = listedTasks
        let openCount = openTasks.count
        let shown = tasks.prefix(Self.deadlineLimit)
        let undatedHidden = tasks.dropFirst(Self.deadlineLimit).filter { $0.dueDate == nil }.count
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Upcoming deadlines") {
                Button { actions.sheet = .new(term: term, course: nil) } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .disabled(term == nil)
                .accessibilityLabel("Add task")
            }
            Card(spacing: 4) {
                if tasks.isEmpty {
                    Text("No open tasks. Tap + to add one.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(shown) { task in
                        TrackerTaskRow(task: task, now: now, actions: actions).padding(.leading, -8)
                        if task.id != shown.last?.id { Divider().padding(.leading, 40) }
                    }
                    if tasks.count > shown.count {
                        Divider()
                        Button { router.openCurrentTasks() } label: {
                            Text(undatedHidden > 0
                                 ? "See all \(openCount) open tasks, \(undatedHidden) more without a date"
                                 : "See all \(openCount) open tasks")
                                .font(.subheadline)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(.rect)
                        }
                    }
                }
            }
        }
    }
}
