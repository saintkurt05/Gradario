import SwiftData
import SwiftUI

private enum TaskStatusFilter: String, CaseIterable, Identifiable {
    case open = "Open", done = "Done", all = "All"
    var id: String { rawValue }
}

private enum TaskCourseFilter: Hashable { case all, noCourse, course(UUID) }

/// "Only what is due in these days", asked for by the workload banner. Belongs to one term and lasts until
/// the student leaves the tab. Overdue tasks stay in sight.
private struct TaskDueFilter: Equatable {
    var window: ClosedRange<Date>
    var termID: UUID?
}

private struct TaskGroup: Identifiable {
    var title: String
    var tasks: [TaskItem]
    var id: String { title }
}

/// Root of the Tasks tab. Owns its NavigationStack.
struct TasksView: View {
    @Environment(AppRouter.self) private var router
    @Query private var terms: [Term]
    @Query private var allTasks: [TaskItem]
    @State private var termID: UUID?
    @State private var status = TaskStatusFilter.open
    @State private var courseFilter = TaskCourseFilter.all
    @State private var dueFilter: TaskDueFilter?
    /// A new value makes a new list, which starts at the top.
    @State private var listID = 0
    @State private var now = Date.now
    @State private var actions = TaskActionCenter()
    private var weightDismissal = WeightBannerDismissal()
    /// The last router request acted on. Outlives this view, which is made anew after a restore and must
    /// not bring back an old filter then.
    @MainActor private static var handledRequest = 0

    private var term: Term? { terms.first { $0.id == termID } ?? terms.first { $0.status == .active } }
    private var courses: [Course] { term?.sortedCourses ?? [] }

    var body: some View {
        RestoreGated {
            NavigationStack {
                let groups = groups
                List {
                    bannerSection
                    filterSection
                    if groups.isEmpty {
                        emptyState.listRowBackground(Color.clear)
                    }
                    ForEach(groups) { group in
                        Section(group.title) {
                            ForEach(group.tasks) { row($0) }
                        }
                    }
                    if !groups.isEmpty, hiddenCount > 0 { hiddenRow }
                }
                .id(listID)
                .navigationTitle("Tasks")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { TermSwitcher(terms: terms, selection: $termID) }
                    ToolbarItem(placement: .topBarTrailing) { courseMenu }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add task", systemImage: "plus", action: addTask).disabled(term == nil)
                    }
                }
                // Initial too: the request that opens this tab for the first time comes before the view exists.
                .onChange(of: router.tasksRequest, initial: true) {
                    guard router.tasksRequest != Self.handledRequest else { return }
                    Self.handledRequest = router.tasksRequest
                    listID = router.tasksRequest
                    termID = nil
                    status = .open
                    courseFilter = .all
                    let active = terms.first { $0.status == .active }?.id
                    dueFilter = router.tasksWindow.map { TaskDueFilter(window: $0, termID: active) }
                }
                .onChange(of: term?.id) {
                    courseFilter = .all
                    // A request may switch the term and set the filter together. That filter stays.
                    if dueFilter?.termID != term?.id { dueFilter = nil }
                }
                .onChange(of: Set(allTasks.filter(\.isLive).map(\.id))) { old, new in
                    // A task that was just added must not vanish.
                    let added = new.subtracting(old)
                    if allTasks.contains(where: { added.contains($0.id) && $0.term?.id == term?.id && !isInDueFilter($0) }) { dueFilter = nil }
                }
                .sensoryFeedback(.selection, trigger: status)
                .sensoryFeedback(.selection, trigger: courseFilter)
                .sensoryFeedback(.selection, trigger: dueFilter) { _, _ in router.tab == .tasks }
                .homeTasksClock($now)
                .taskActions(actions)
            }
        }
        // Another tab was chosen. Coming back shows the whole list.
        .onDisappear { dueFilter = nil }
    }

    /// The current term's warning. While the list is filtered by date, the filter takes its place.
    @ViewBuilder private var bannerSection: some View {
        if term?.status == .active, dueWindow == nil,
           let cluster = WeightClusterDetector.peak(in: allTasks.filter(\.isLive), now: now), weightDismissal.shows(cluster) {
            Section {
                WeightBanner(cluster: cluster) { weightDismissal.dismiss(cluster) }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
        }
    }

    private var filterSection: some View {
        Section {
            Picker("Show", selection: $status) {
                ForEach(TaskStatusFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let duePhrase {
                Button { dueFilter = nil } label: {
                    HStack(spacing: 8) {
                        Text(dueFilterTitle(duePhrase)).multilineTextAlignment(.leading)
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18, style: .continuous))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Filter: \(dueFilterTitle(duePhrase))")
                .accessibilityHint("Removes the filter")
                .padding(.top, 4)
            }
            if let courseFilterName {
                HStack {
                    Text("Only \(courseFilterName)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Show all courses") { courseFilter = .all }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                }
                .font(.subheadline)
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func dueFilterTitle(_ phrase: String) -> String {
        courseFilterName == nil ? "All tasks due \(phrase)" : "Due \(phrase)"
    }

    /// Ends a list that is filtered by date.
    private var hiddenRow: some View {
        let text = Text(hiddenCount == 1 ? "1 more task not shown" : "\(hiddenCount) more tasks not shown").foregroundStyle(.secondary)
        let button = Button("Show all") { dueFilter = nil }.buttonStyle(.borderless).frame(minHeight: 44)
        return Section {
            ViewThatFits(in: .horizontal) {
                HStack { text; Spacer(); button }
                VStack(alignment: .leading, spacing: 0) { text; button }
            }
            .font(.subheadline)
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private var courseMenu: some View {
        Menu {
            if dueWindow != nil {
                Button("Remove date filter", systemImage: "xmark") { dueFilter = nil }
            }
            Picker("Course", selection: $courseFilter) {
                Text("All courses").tag(TaskCourseFilter.all)
                ForEach(courses) { Text($0.code).tag(TaskCourseFilter.course($0.id)) }
                Text("No course").tag(TaskCourseFilter.noCourse)
            }
        } label: {
            Label("Filter", systemImage: courseFilterName == nil && dueWindow == nil
                  ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityValue([courseFilterName ?? "All courses", duePhrase.map { "due \($0)" }].compactMap { $0 }.joined(separator: ", "))
    }

    private func row(_ task: TaskItem) -> some View {
        TrackerTaskRow(task: task, now: now, actions: actions)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 16))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // No destructive role: the row would slide away before the confirmation is answered.
                Button("Delete", systemImage: "trash") { actions.askToDelete(task) }.tint(.red)
                Button("Score", systemImage: "percent") { actions.sheet = .score(task) }.tint(.blue)
                Button("Edit", systemImage: "pencil") { actions.sheet = .edit(task) }.tint(.gray)
            }
    }

    @ViewBuilder private var emptyState: some View {
        if term == nil {
            ContentUnavailableView("No active term", systemImage: "calendar",
                                   description: Text("Set the current term in the Grades tab."))
        } else if let duePhrase {
            ContentUnavailableView {
                Label(status == .done ? "Nothing done here" : "Nothing due \(duePhrase)", systemImage: "line.3.horizontal.decrease")
            } description: {
                Text(courseFilterName.map { "This list shows only \($0), due \(duePhrase)." } ?? "This list shows only tasks due \(duePhrase).")
            } actions: {
                Button("Show all tasks") {
                    dueFilter = nil
                    courseFilter = .all
                }
            }
        } else if courseFilterName != nil {
            ContentUnavailableView("No tasks here", systemImage: "line.3.horizontal.decrease",
                                   description: Text("Nothing matches this filter. Show all courses to see the rest."))
        } else if status == .done {
            ContentUnavailableView("Nothing done yet", systemImage: "checkmark.circle",
                                   description: Text("Tap a task's circle to complete it."))
        } else {
            ContentUnavailableView {
                Label(status == .open ? "No open tasks" : "No tasks yet", systemImage: "checklist")
            } description: {
                Text("Add assignments, quizzes and exams to see what is due next.")
            } actions: {
                Button("Add task", action: addTask)
            }
        }
    }

    // MARK: Data

    private var courseFilterName: String? {
        switch courseFilter {
        case .all: nil
        case .noCourse: "tasks without a course"
        case .course(let id): courses.first { $0.id == id }?.code
        }
    }

    /// First and last day of the filter, from today on. Nil without a filter or once its last day has passed.
    private var dueWindow: ClosedRange<Date>? {
        guard let window = dueFilter?.window else { return nil }
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: max(window.lowerBound, now))
        // A second less, in case the window ends exactly at midnight.
        let last = calendar.startOfDay(for: window.upperBound.addingTimeInterval(-1))
        return first <= last ? first...last : nil
    }

    /// "in the next 5 days", counting today
    private var duePhrase: String? {
        guard let dueWindow else { return nil }
        let days = (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: dueWindow.upperBound).day ?? 0) + 1
        return days <= 1 ? "today" : "in the next \(days) days"
    }

    private func isInDueFilter(_ task: TaskItem) -> Bool {
        guard let dueWindow else { return true }
        guard let due = task.dueDate else { return false }
        let day = Calendar.current.startOfDay(for: due)
        let isOpen = !task.isDone || actions.isLingering(task)
        return dueWindow.contains(day) || (isOpen && day < dueWindow.lowerBound)
    }

    /// The term's tasks of the chosen course or courses, whatever their date.
    private var courseTasks: [TaskItem] {
        guard let term else { return [] }
        return allTasks.filter { task in
            guard task.term?.id == term.id else { return false }
            switch courseFilter {
            case .noCourse: return task.course == nil
            case .course(let id) where courseFilterName != nil: return task.course?.id == id
            default: return true
            }
        }
    }

    /// Tasks that only the date filter keeps off the list.
    private var hiddenCount: Int {
        guard dueWindow != nil else { return 0 }
        return courseTasks.filter { task in
            let isOpen = !task.isDone || actions.isLingering(task)
            return (status == .all || isOpen == (status == .open)) && !isInDueFilter(task)
        }.count
    }

    private var groups: [TaskGroup] {
        let matching = courseTasks.filter(isInDueFilter)
        var result: [TaskGroup] = []
        if status != .done {
            let open = matching.filter { !$0.isDone || actions.isLingering($0) }.sorted(by: TaskOrder.byDueDate)
            let byTitle = Dictionary(grouping: open) { task -> String in
                let urgency = DueUrgency(task.dueDate, hasTime: task.hasDueTime, now: now)
                switch urgency {
                case .overdue: return "Overdue"
                case .today: return "Today"
                case .none: return "No due date"
                case .inDays: return urgency.isWithinWeek ? "Next 7 days" : "Later"
                }
            }
            result = ["Overdue", "Today", "Next 7 days", "Later", "No due date"].compactMap { title in
                byTitle[title].map { TaskGroup(title: title, tasks: $0) }
            }
        }
        if status != .open {
            let done = matching.filter { $0.isDone && (status == .done || !actions.isLingering($0)) }.sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
            if !done.isEmpty { result.append(TaskGroup(title: "Done", tasks: done)) }
        }
        return result
    }

    private func addTask() {
        var course: Course?
        if case .course(let id) = courseFilter { course = courses.first { $0.id == id } }
        actions.sheet = .new(term: term, course: course)
    }
}
