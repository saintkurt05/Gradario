import Foundation

struct ReminderSettings: Equatable {
    var tasks = false
    var classes = false
    /// Minutes after midnight for "Due tomorrow".
    var eveningMinutes = 19 * 60
    var leadHours = 3
    var classLeadMinutes = 15

    enum Key {
        static let tasks = "reminders.tasks", classes = "reminders.classes"
        static let evening = "reminders.eveningMinutes", lead = "reminders.leadHours", classLead = "reminders.classLeadMinutes"
    }
    static let leadChoices = [1, 2, 3, 6, 12]
    static let classLeadChoices = [5, 10, 15, 30, 60]

    init() {}
    init(_ defaults: UserDefaults) {
        tasks = defaults.bool(forKey: Key.tasks)
        classes = defaults.bool(forKey: Key.classes)
        eveningMinutes = defaults.object(forKey: Key.evening) as? Int ?? eveningMinutes
        leadHours = defaults.object(forKey: Key.lead) as? Int ?? leadHours
        classLeadMinutes = defaults.object(forKey: Key.classLead) as? Int ?? classLeadMinutes
    }
}

struct PlannedReminder: Identifiable, Equatable {
    /// Stable, so planning again replaces a reminder instead of doubling it.
    var id: String
    var title: String
    var body: String
    /// Full date for a task; weekday, hour and minute for a weekly class.
    var when: DateComponents
    var repeats: Bool
}

/// Decides which notifications should exist right now. Pure, so it can be tested without iOS.
enum ReminderPlanner {
    /// iOS keeps 64 pending notifications per app and silently drops the rest.
    static let limit = 60
    static let taskPrefix = "task.", classPrefix = "class."
    private static let morning = 8 * 60, earliest = 7 * 60

    static func plan(tasks: [TaskItem], slots: [ScheduleSlot], settings: ReminderSettings, now: Date = .now,
                     calendar: Calendar = .current) -> [PlannedReminder] {
        let classes = settings.classes ? classReminders(slots, lead: settings.classLeadMinutes) : []
        let due = settings.tasks ? taskReminders(tasks, settings: settings, now: now, calendar: calendar) : []
        // Soonest first: later ones get their place when the app plans again.
        return Array(classes.prefix(limit / 2)) + due.prefix(limit - min(classes.count, limit / 2))
    }

    // MARK: Tasks

    private static func taskReminders(_ tasks: [TaskItem], settings: ReminderSettings, now: Date, calendar: Calendar) -> [PlannedReminder] {
        let open = tasks.filter { !$0.isDone && $0.dueDate != nil && $0.term?.status != .archived }
            .sorted { ($0.dueDate ?? now, $0.title) < ($1.dueDate ?? now, $1.title) }
        var found: [(date: Date, reminder: PlannedReminder)] = []
        func add(_ id: String, _ title: String, _ body: String, at date: Date?) {
            guard let date, date > now else { return }
            let when = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            found.append((date, PlannedReminder(id: taskPrefix + id, title: title, body: body, when: when, repeats: false)))
        }
        func time(_ minutes: Int, on day: Date) -> Date? {
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
        }

        for (day, group) in Dictionary(grouping: open, by: { calendar.startOfDay(for: $0.dueDate ?? now) }) {
            let key = Fmt.dayKey(day)
            // One notification for the whole day, so a busy week doesn't become a pile of them.
            add("evening.\(key)", group.count == 1 ? "Due tomorrow" : "\(group.count) tasks due tomorrow", list(group, showsTime: true),
                at: calendar.date(byAdding: .day, value: -1, to: day).flatMap { time(settings.eveningMinutes, on: $0) })
            let anytime = group.filter { !$0.hasDueTime }
            if !anytime.isEmpty {
                add("today.\(key)", anytime.count == 1 ? "Due today" : "\(anytime.count) tasks due today", list(anytime, showsTime: false),
                    at: time(morning, on: day))
            }
            for task in group where task.hasDueTime {
                guard let due = task.dueDate else { continue }
                add("due.\(task.id.uuidString)", "Due at \(Fmt.time(minutes(due, calendar)))", name(task),
                    at: leadDate(due, hours: settings.leadHours, wake: time(earliest, on: day)))
            }
        }
        return found.sorted { ($0.date, $0.reminder.id) < ($1.date, $1.reminder.id) }.map(\.reminder)
    }

    /// Never in the small hours of the due day: waits until 7:00, or stays silent when that is too
    /// late to help. The evening reminder has covered it by then.
    private static func leadDate(_ due: Date, hours: Int, wake: Date?) -> Date? {
        let date = due.addingTimeInterval(-Double(hours) * 3600)
        guard let wake, date < wake, date >= wake.addingTimeInterval(-7 * 3600) else { return date }
        return due.timeIntervalSince(wake) >= 30 * 60 ? wake : nil
    }

    private static func minutes(_ date: Date, _ calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    private static func name(_ task: TaskItem) -> String {
        [task.course?.code, task.title].compactMap { $0 }.joined(separator: ": ")
    }

    private static func list(_ tasks: [TaskItem], showsTime: Bool) -> String {
        let lines = tasks.prefix(4).map { task in
            guard showsTime, task.hasDueTime, let due = task.dueDate else { return name(task) }
            return "\(name(task)), \(due.formatted(date: .omitted, time: .shortened))"
        }
        return (lines + (tasks.count > 4 ? ["and \(tasks.count - 4) more"] : [])).joined(separator: "\n")
    }

    // MARK: Classes

    private static func classReminders(_ slots: [ScheduleSlot], lead: Int) -> [PlannedReminder] {
        slots.filter { $0.term?.status == .active }
            .sorted { ($0.weekday, $0.startMinutes, $0.id.uuidString) < ($1.weekday, $1.startMinutes, $1.id.uuidString) }
            .map { slot in
                var start = slot.startMinutes - lead
                var weekday = slot.weekday
                if start < 0 {
                    start += 24 * 60
                    weekday = weekday == 1 ? 7 : weekday - 1
                }
                let place = [slot.mode.rawValue, slot.room].filter { !$0.isEmpty }.joined(separator: Wording.separator)
                return PlannedReminder(id: classPrefix + slot.id.uuidString,
                                       title: "\(slot.course?.code ?? "Class") at \(Fmt.time(slot.startMinutes))", body: place,
                                       when: DateComponents(hour: start / 60, minute: start % 60, weekday: weekday), repeats: true)
            }
    }
}
