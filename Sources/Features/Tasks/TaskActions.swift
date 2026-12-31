import SwiftData
import SwiftUI

enum TaskSheet: Identifiable {
    case new(term: Term?, course: Course?)
    case edit(TaskItem)
    case score(TaskItem)

    var id: String {
        switch self {
        case .new: "new"
        // persistentModelID stays readable after the task is deleted; stored properties may not.
        case .edit(let task): "edit-\(task.persistentModelID.hashValue)"
        case .score(let task): "score-\(task.persistentModelID.hashValue)"
        }
    }
}

/// A delete waiting for confirmation. The text is captured so it never reads a deleted task.
struct TaskDeletion {
    var task: TaskItem
    var message: String

    @MainActor init(_ task: TaskItem) {
        self.task = task
        message = TaskDeletionText.message(title: task.title, hasScore: task.percentage != nil, hasEvent: task.calendarEventID != nil)
    }
}

/// What a task row can do. Home and Tasks each own one and attach `.taskActions(_:)`.
@MainActor @Observable
final class TaskActionCenter {
    var sheet: TaskSheet?
    private(set) var deletion: TaskDeletion?
    var saveProblem: String?
    var calendarProblem: String?
    /// Tasks ticked in the last two seconds. They stay in open lists so a second tap can undo it.
    private var lingering: [UUID: UUID] = [:]
    fileprivate(set) var completions = 0

    func askToDelete(_ task: TaskItem) { deletion = TaskDeletion(task) }
    func cancelDeletion() { deletion = nil }

    func isLingering(_ task: TaskItem) -> Bool { lingering[task.id] != nil }

    /// Saves at once. Only the row's departure from open lists waits.
    func toggleDone(_ task: TaskItem, context: ModelContext, animation: Animation?) {
        do {
            try withAnimation(animation) {
                task.isDone.toggle()
                task.completedAt = task.isDone ? .now : nil
                try context.homeTasksSave()
                if task.isDone { linger(task.id, animation: animation) } else { lingering[task.id] = nil }
            }
            if task.isDone { completions += 1 }
        } catch {
            saveProblem = "The task wasn't changed. Try again. \(error.localizedDescription)"
        }
    }

    private func linger(_ id: UUID, animation: Animation?) {
        let token = UUID()
        lingering[id] = token
        Task {
            try? await Task.sleep(for: .seconds(2))
            // Undone, or ticked again since: that tap has its own timer.
            guard lingering[id] == token else { return }
            withAnimation(animation) { lingering[id] = nil }
        }
    }

    func delete(_ task: TaskItem, context: ModelContext, animation: Animation?) {
        let eventID = task.calendarEventID
        do {
            try withAnimation(animation) {
                context.delete(task)
                try context.homeTasksSave()
            }
        } catch {
            saveProblem = "The task wasn't deleted. Try again. \(error.localizedDescription)"
            return
        }
        guard let eventID else { return }
        Task { calendarProblem = await Self.removeEvent(eventID) }
    }

    /// Returns a message when the event of a deleted task had to stay in the calendar.
    static func removeEvent(_ eventID: String) async -> String? {
        do {
            try await CalendarSync.remove(eventID: eventID)
            return nil
        } catch {
            return "The task was deleted, but its event is still in your calendar. Delete it in the Calendar app. \(error.localizedDescription)"
        }
    }
}

private struct TaskActionsModifier: ViewModifier {
    @Bindable var actions: TaskActionCenter
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.sheet) { sheet in
                switch sheet {
                case .new(let term, let course): TaskEditorView(term: term, course: course)
                case .edit(let task): TaskEditorView(task: task)
                case .score(let task): TaskScoreSheet(task: task)
                }
            }
            .confirmationDialog(
                "Delete this task?",
                isPresented: Binding(get: { actions.deletion != nil }, set: { if !$0 { actions.cancelDeletion() } }),
                titleVisibility: .visible,
                presenting: actions.deletion
            ) { deletion in
                Button("Delete task", role: .destructive) {
                    actions.delete(deletion.task, context: context, animation: reduceMotion ? nil : .snappy)
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.message) }
            .homeTasksAlert(Wording.saveFailed, message: $actions.saveProblem)
            .homeTasksAlert("Event not removed", message: $actions.calendarProblem)
            .sensoryFeedback(.success, trigger: actions.completions)
    }
}

enum TaskDeletionText {
    static func message(title: String, hasScore: Bool, hasEvent: Bool) -> String {
        let extras = [hasScore ? "its score" : nil, hasEvent ? "its calendar event" : nil].compactMap { $0 }
        let what = extras.isEmpty ? "“\(title)”" : "“\(title)”, with \(extras.joined(separator: " and ")),"
        return "\(what) will be deleted. This can't be undone."
    }
}

extension View {
    func taskActions(_ actions: TaskActionCenter) -> some View { modifier(TaskActionsModifier(actions: actions)) }
}

enum TaskOrder {
    /// Due date first to last, undated at the end. On one day, "any time" comes before set times.
    static func byDueDate(_ a: TaskItem, _ b: TaskItem) -> Bool {
        switch (key(a), key(b)) {
        case let (x?, y?): x == y ? a.createdAt < b.createdAt : x < y
        case (_?, nil): true
        case (nil, _?): false
        case (nil, nil): a.createdAt < b.createdAt
        }
    }
    private static func key(_ task: TaskItem) -> Date? {
        task.dueDate.map { task.hasDueTime ? $0 : Calendar.current.startOfDay(for: $0) }
    }
}
