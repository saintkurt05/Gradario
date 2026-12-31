import XCTest
@testable import KurtsTracker

@MainActor
final class ReminderPlannerTests: EngineTestCase {
    private let calendar = Calendar.current
    /// Monday, January 11, 2027.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }
    private var settings: ReminderSettings {
        var settings = ReminderSettings()
        settings.tasks = true
        return settings
    }
    private func task(_ title: String, _ due: Date?, timed: Bool = true) throws -> TaskItem {
        let task = addTask(title, to: try course("STT101A"))
        task.dueDate = due
        task.hasDueTime = timed
        return task
    }
    private func plan(_ tasks: [TaskItem], now: Date) -> [PlannedReminder] {
        ReminderPlanner.plan(tasks: tasks, slots: [], settings: settings, now: now)
    }
    private func times(_ reminders: [PlannedReminder]) -> [String] {
        reminders.map { String(format: "%d %02d:%02d", $0.when.day ?? 0, $0.when.hour ?? 0, $0.when.minute ?? 0) }
    }

    func testTimedAndAnytimeTasks() throws {
        try seed()
        let quiz = try task("Quiz", at(13, 14)), essay = try task("Essay", at(13, 0), timed: false)
        let planned = plan([quiz, essay], now: at(11, 12))
        XCTAssertEqual(times(planned), ["12 19:00", "13 08:00", "13 11:00"])
        XCTAssertEqual(planned[0].title, "2 tasks due tomorrow")
        XCTAssertTrue(planned[0].body.contains("STT101A: Quiz, "))
        XCTAssertEqual(planned[1].body, "STT101A: Essay")
        XCTAssertEqual(planned[2].body, "STT101A: Quiz")
        XCTAssertFalse(planned.contains(where: \.repeats))
    }

    func testSkipsDonePastUndatedAndArchived() throws {
        try seed()
        let done = try task("Done", at(13, 14)), past = try task("Past", at(10, 14)), undated = try task("Undated", nil)
        done.isDone = true
        let old = TaskItem(title: "Old", term: try term("Y1 T1"))
        context.insert(old)
        old.dueDate = at(13, 14)
        XCTAssertEqual(plan([done, past, undated, old], now: at(11, 12)), [])
        // The evening has passed, but the reminder on the day still comes.
        XCTAssertEqual(times(plan([try task("Late", at(13, 14))], now: at(12, 21))), ["13 11:00"])
    }

    func testNothingInTheSmallHours() throws {
        try seed()
        func onTheDay(_ due: Date) throws -> [String] { times(plan([try task("T", due)], now: at(11, 12))).filter { !$0.hasSuffix("19:00") } }
        XCTAssertEqual(try onTheDay(at(13, 9)), ["13 07:00"])
        XCTAssertEqual(try onTheDay(at(13, 7, 15)), [])
        XCTAssertEqual(try onTheDay(at(13, 5)), [])
        XCTAssertEqual(try onTheDay(at(13, 1)), ["12 22:00"])
        XCTAssertEqual(try onTheDay(at(13, 23, 59)), ["13 20:59"])
    }

    func testClassesRepeatWeeklyBeforeTheStart() throws {
        try seed()
        var settings = ReminderSettings()
        let slots = try terms().flatMap(\.slots)
        XCTAssertEqual(ReminderPlanner.plan(tasks: [], slots: slots, settings: settings), [])
        settings.classes = true
        let planned = ReminderPlanner.plan(tasks: [], slots: slots, settings: settings)
        XCTAssertEqual(planned.count, 12)
        XCTAssertTrue(planned.allSatisfy(\.repeats))
        let slot = try XCTUnwrap(slots.first { $0.course?.code == "GEUSELF" && $0.weekday == 6 })
        let reminder = try XCTUnwrap(planned.first { $0.id.hasSuffix(slot.id.uuidString) })
        XCTAssertEqual(reminder.when, DateComponents(hour: 9, minute: 0, weekday: 6))
        XCTAssertTrue(reminder.body.contains("D412"))
        // Just after midnight on Sunday: the reminder belongs to Saturday night.
        slot.weekday = 1
        slot.startMinutes = 5
        let moved = ReminderPlanner.plan(tasks: [], slots: [slot], settings: settings)
        XCTAssertEqual(moved.first?.when, DateComponents(hour: 23, minute: 50, weekday: 7))
        try term("Y1 T2").status = .archived
        XCTAssertEqual(ReminderPlanner.plan(tasks: [], slots: slots, settings: settings), [])
    }

    func testStaysUnderTheSystemLimitAndKeepsTheSoonest() throws {
        try seed()
        var settings = settings
        settings.classes = true
        let tasks = try (1...60).map { try task("T\($0)", calendar.date(byAdding: .day, value: $0, to: at(11, 14))) }
        let planned = ReminderPlanner.plan(tasks: tasks.reversed(), slots: try term("Y1 T2").slots, settings: settings, now: at(11, 12))
        XCTAssertEqual(planned.count, ReminderPlanner.limit)
        XCTAssertEqual(Set(planned.map(\.id)).count, planned.count)
        XCTAssertEqual(planned.filter(\.repeats).count, 12)
        XCTAssertEqual(times(planned.filter { !$0.repeats }).first, "11 19:00")
    }
}
