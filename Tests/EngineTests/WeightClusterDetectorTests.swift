import XCTest
@testable import KurtsTracker

@MainActor
final class WeightClusterDetectorTests: EngineTestCase {
    private var active: Term!
    private var stats: Course!
    private var now: Date!

    override func setUp() async throws {
        try await super.setUp()
        active = Term(year: 1, number: 1, status: .active)
        context.insert(active)
        stats = course(in: active, "STT101A")
        now = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 11, hour: 15)))
    }

    private func course(in term: Term, _ code: String) -> Course {
        let course = Course(code: code)
        context.insert(course)
        course.term = term
        return course
    }
    private func component(_ weight: Double, items: Int?, in course: Course? = nil) -> GradeComponent {
        let component = GradeComponent(name: "Part", weight: weight, expectedItems: items)
        context.insert(component)
        component.course = course ?? stats
        return component
    }
    /// `day` 1 is today.
    @discardableResult
    private func task(_ type: TaskType, day: Int, hour: Int = 12, _ component: GradeComponent? = nil) throws -> TaskItem {
        let task = addTask(type.rawValue, to: component?.course ?? stats, component: component)
        task.type = type
        task.dueDate = try due(day, hour)
        return task
    }
    private func due(_ day: Int, _ hour: Int) throws -> Date {
        let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: day - 1, to: now))
        return try XCTUnwrap(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: date))
    }
    private func peak() -> WeightCluster? { WeightClusterDetector.peak(in: active.tasks, now: now) }

    func testNormalWeekIsHidden() throws {
        XCTAssertNil(peak())
        try task(.quiz, day: 2, component(0.10, items: 1))
        try task(.assignment, day: 3, component(0.09, items: 1))
        XCTAssertNil(peak()) // 19%, one major
    }

    func testHeavyWeek() throws {
        // 0.60 ÷ 5 = 12% plus 8% = exactly 20%.
        try task(.quiz, day: 2, component(0.60, items: 5))
        try task(.assignment, day: 4, component(0.08, items: 1))
        let peak = try XCTUnwrap(peak())
        XCTAssertEqual(peak.level, .heavyWeek)
        XCTAssertEqual(peak.summary, "Heavy Week: 20% total weight across 2 tasks due in the next 4 days")
    }

    func testHellWeek() throws {
        // 0.60 ÷ 5 = 12%, 0.20 ÷ 2 = 10% and 16% make 38%.
        let project = try task(.project, day: 5, component(0.16, items: 1))
        let quiz = try task(.quiz, day: 1, hour: 9, component(0.60, items: 5)) // earlier today still counts
        let paper = try task(.assignment, day: 3, component(0.20, items: 2, in: course(in: active, "GEUSELF")))
        let peak = try XCTUnwrap(peak())
        XCTAssertEqual(peak.level, .hellWeek)
        XCTAssertEqual(peak.totalWeight, 0.38, accuracy: 1e-9)
        XCTAssertEqual(peak.taskIDs, [quiz.id, paper.id, project.id])
        XCTAssertEqual(peak.days, 5)
        XCTAssertEqual(peak.summary, "Hell Week: 38% total weight across 3 tasks due in the next 5 days")
        XCTAssertEqual(peak.window.lowerBound, Calendar.current.startOfDay(for: now))
        XCTAssertTrue(peak.window.contains(try due(5, 23)))
        XCTAssertFalse(peak.window.contains(try due(6, 0)))
    }

    func testExactlyThirtyPercentIsHellWeek() throws {
        // 0.1 + 0.2 and 0.7 + 0.1 style sums miss the limit by a rounding error.
        for weight in [0.1, 0.1, 0.1] { try task(.assignment, day: 2, component(weight, items: 1)) }
        XCTAssertEqual(peak()?.level, .hellWeek)
        XCTAssertEqual(peak()?.summary, "Hell Week: 30% total weight across 3 tasks due in the next 2 days")
    }

    func testDaySevenCountsAndDayEightDoesNot() throws {
        let exam = try task(.finalExam, day: 7, hour: 23, component(0.40, items: 1))
        XCTAssertEqual(peak()?.summary, "Hell Week: 40% total weight across 1 task due in the next 7 days")
        exam.dueDate = try due(8, 0)
        XCTAssertNil(peak())
        exam.dueDate = try due(0, 23)
        XCTAssertNil(peak()) // overdue from yesterday
        exam.dueDate = nil
        XCTAssertNil(peak())
    }

    func testDoneTasksAndOtherTermsDoNotCount() throws {
        let exam = try task(.finalExam, day: 1, component(0.40, items: 1))
        XCTAssertEqual(peak()?.summary, "Hell Week: 40% total weight across 1 task due today")
        exam.isDone = true
        XCTAssertNil(peak())
        exam.isDone = false
        active.status = .planned
        XCTAssertNil(peak())
    }

    func testQuizWithoutItemCountHasNoKnownShare() throws {
        try task(.quiz, day: 2, component(0.60, items: nil))
        XCTAssertNil(peak()) // not 60%
        try task(.midterm, day: 3, component(0.25, items: nil)) // an exam is normally the only item
        XCTAssertEqual(peak()?.level, .heavyWeek)
        XCTAssertEqual(peak()?.summary, "Heavy Week: at least 25% total weight across 2 tasks due in the next 3 days")
    }

    func testMajorTasksWithoutAnyKnownShare() throws {
        try task(.quiz, day: 1)
        try task(.longQuiz, day: 1)
        XCTAssertEqual(peak()?.level, .heavyWeek)
        XCTAssertEqual(peak()?.summary, "Heavy Week: 2 major tasks due today")
        try task(.project, day: 5)
        try task(.assignment, day: 7) // nothing known about it, so it doesn't stretch the window
        XCTAssertEqual(peak()?.level, .hellWeek)
        XCTAssertEqual(peak()?.summary, "Hell Week: 3 major tasks due in the next 5 days")
        XCTAssertEqual(peak()?.totalWeight, 0)
    }

    func testCourseWorkLeftOutMakesTheTotalAMinimum() throws {
        try task(.midterm, day: 4, component(0.30, items: 1))
        let errand = TaskItem(title: "Buy a notebook", term: active)
        context.insert(errand)
        errand.type = .other
        errand.dueDate = try due(2, 12)
        XCTAssertEqual(peak()?.summary, "Hell Week: 30% total weight across 1 task due in the next 4 days")
        try task(.assignment, day: 2)
        XCTAssertEqual(peak()?.summary, "Hell Week: at least 30% total weight across 1 task due in the next 4 days")
    }
}
