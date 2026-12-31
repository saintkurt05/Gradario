import Foundation

/// Too much graded work due close together.
struct WeightCluster: Equatable {
    enum Level: Int, Comparable {
        case heavyWeek, hellWeek
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    var level: Level
    /// Combined share of the courses' grades, 0…1. Only tasks whose share is known.
    var totalWeight: Double
    /// The tasks counted, soonest first.
    var taskIDs: [UUID]
    /// "in the next N days", counting today as day 1.
    var days: Int
    /// Start of today through the end of the last counted day, for `AppRouter.openTasks(due:)`.
    var window: ClosedRange<Date>
    /// "Hell Week: 38% total weight across 3 tasks due in the next 5 days"
    var summary: String
}

enum WeightClusterDetector {
    /// Today is day 1.
    private static let horizon = 7
    private static let majorTypes: Set<TaskType> = [.quiz, .longQuiz, .project, .midterm, .finalExam]
    /// Normally one item each, so without an item count the component's whole weight is a fair share.
    private static let singleItemTypes: Set<TaskType> = [.project, .midterm, .finalExam]

    /// The peak in the next 7 days, or nil in a normal week. Pass any tasks: done ones and other terms' are ignored.
    static func peak(in tasks: [TaskItem], now: Date = .now) -> WeightCluster? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let open = tasks.compactMap { task -> (task: TaskItem, due: Date, day: Int, share: Double?)? in
            guard !task.isDone, task.term?.status == .active, let due = task.dueDate,
                  let offset = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day,
                  (0..<horizon).contains(offset) else { return nil }
            return (task, due, offset + 1, share(of: task))
        }
        let counted = open.filter { ($0.share ?? 0) > 0 || majorTypes.contains($0.task.type) }.sorted { $0.due < $1.due }
        let total = counted.reduce(0) { $0 + ($1.share ?? 0) }
        let majors = counted.filter { majorTypes.contains($0.task.type) }.count
        // The tolerance only absorbs floating-point noise: 0.1 + 0.2 must count as 30%.
        let level: WeightCluster.Level
        if total + 1e-9 >= 0.30 || majors >= 3 {
            level = .hellWeek
        } else if total + 1e-9 >= 0.20 || majors >= 2 {
            level = .heavyWeek
        } else {
            return nil
        }

        guard let days = counted.last?.day, let end = calendar.date(byAdding: .day, value: days, to: today) else { return nil }
        // Course work whose share isn't known may add to the total, so the total is then a minimum.
        let isMinimum = open.contains {
            $0.day <= days && $0.share == nil && ($0.task.course != nil || majorTypes.contains($0.task.type))
        }
        return WeightCluster(level: level, totalWeight: total, taskIDs: counted.map(\.task.id), days: days,
                             window: today...end.addingTimeInterval(-0.001),
                             summary: summary(level, total: total, isMinimum: isMinimum, count: counted.count, days: days))
    }

    /// The task's part of the course grade, or nil when the syllabus details entered so far don't say.
    private static func share(of task: TaskItem) -> Double? {
        guard let component = task.component,
              (component.expectedItems ?? 0) > 0 || singleItemTypes.contains(task.type) else { return nil }
        return CourseEngine.itemWeight(for: component)
    }

    private static func summary(_ level: WeightCluster.Level, total: Double, isMinimum: Bool, count: Int, days: Int) -> String {
        let name = level == .hellWeek ? "Hell Week" : "Heavy Week"
        let when = days == 1 ? "due today" : "due in the next \(days) days"
        let tasks = count == 1 ? "task" : "tasks"
        // Without any known share, only major tasks were counted.
        guard total > 0 else { return "\(name): \(count) major \(tasks) \(when)" }
        return "\(name): \(isMinimum ? "at least " : "")\(Fmt.percent(total)) total weight across \(count) \(tasks) \(when)"
    }
}
