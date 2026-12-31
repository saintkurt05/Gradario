import SwiftData
import XCTest
@testable import KurtsTracker

@MainActor
final class SeedTests: EngineTestCase {
    func testCountsAndTermStatus() throws {
        try seed()
        XCTAssertEqual(try count(Course.self), 75)
        XCTAssertEqual(GradeEngine.summary(terms: try terms()).totalProgramUnits, 169)
        XCTAssertEqual(try terms().map(\.code), (1...4).flatMap { y in (1...3).map { "Y\(y) T\($0)" } })
        XCTAssertEqual(try terms().map(\.status), [.archived, .active] + Array(repeating: .planned, count: 10))
        XCTAssertEqual(try term("Y1 T1").sortedCourses.map(\.code), ["CCPROG1", "MTH101A", "CCICOMP", "GEARTAP", "NSTP101"])
        XCTAssertTrue(try context.fetch(FetchDescriptor<Course>()).allSatisfy { $0.cutoffs.count == 8 })
        XCTAssertEqual(try course("CCPROG1").gradeStatus, .final)
        XCTAssertEqual(try course("SCPROG1").gradeStatus, .provisional)
        XCTAssertEqual(try course("SCDATAM").gradeStatus, .none)
    }

    /// seed.json is public: only invented contact details, and no links.
    func testSampleHoldsNothingPersonal() throws {
        try seed()
        let courses = try context.fetch(FetchDescriptor<Course>())
        XCTAssertEqual(courses.filter { !$0.email.isEmpty }.count, 7)
        XCTAssertTrue(courses.allSatisfy { $0.email.isEmpty || $0.email.hasSuffix("@example.edu") })
        XCTAssertTrue(courses.allSatisfy { $0.syllabusURL.isEmpty && $0.zoomURL.isEmpty })
    }

    /// The app prefers the owner's data; the tests never use it.
    func testPersonalSeedComesFirstInTheApp() {
        XCTAssertEqual(SeedImporter.resources, ["seed.personal", "seed"])
        XCTAssertEqual(SeedImporter.sampleOnly, ["seed"])
    }

    func testNoInventedHabitsOrTasks() throws {
        try seed()
        XCTAssertEqual(try count(HabitRule.self), 0)
        XCTAssertEqual(try count(TaskItem.self), 0)
    }

    func testSingleNSTPInCurrentTerm() throws {
        try seed()
        let nstp = try term("Y1 T2").courses.filter { ($0.code + $0.aliases).contains("NSTP") }
        XCTAssertEqual(nstp.map(\.code), ["NSTPLT1"])
        XCTAssertEqual(nstp.first?.aliases, "NSTP-01")
        XCTAssertEqual(nstp.first?.inGPA, false)
    }

    func testScheduleSlots() throws {
        try seed()
        XCTAssertEqual(try count(ScheduleSlot.self), 12)
        XCTAssertEqual(try term("Y1 T2").slots.count, 12)
        func slots(_ code: String) throws -> [String] {
            try course(code).sortedSlots.map { "\($0.weekday) \($0.startMinutes)-\($0.endMinutes) \($0.mode.rawValue) \($0.room)" }
        }
        XCTAssertEqual(try slots("STT101A"), ["2 555-645 Face-to-Face A204", "5 555-645 Online "])
        XCTAssertEqual(try slots("SCORARC"), ["2 870-960 Face-to-Face C105", "5 870-960 Online "])
        XCTAssertEqual(try slots("PE1CRDO"), ["4 450-570 Face-to-Face Sample Gym"])
        XCTAssertEqual(try slots("NSTPLT1"), ["7 870-1050 Face-to-Face E118"])
        XCTAssertEqual(try course("SCORARC").instructor, "Lena Cruz")
        XCTAssertTrue(try context.fetch(FetchDescriptor<ScheduleSlot>()).allSatisfy { $0.professor.isEmpty })
    }

    func testSTT101ASetup() throws {
        try seed()
        let stt = try course("STT101A")
        XCTAssertEqual(stt.sortedComponents.map(\.weight), [0.6, 0.2, 0.2])
        XCTAssertEqual(stt.sortedComponents.first?.name, "Quizzes")
        XCTAssertEqual(stt.sortedCutoffs.map(\.minimum), [0.95, 0.89, 0.83, 0.78, 0.72, 0.66, 0.6, 0])
        XCTAssertEqual(CourseEngine.weightStatus(for: stt), .ready)
        XCTAssertFalse(stt.syllabusNote.isEmpty)
    }

    func testSeedingTwiceChangesNothing() throws {
        try seed()
        try seed()
        XCTAssertEqual(try count(Course.self), 75)
        XCTAssertEqual(try count(Term.self), 12)
    }

    /// The bad grade sits after a good term and course, so rows exist when the import fails.
    func testFailedImportLeavesNothing() throws {
        func course(_ grade: String) -> String {
            let blanks = ["aliases", "instructor", "section", "rooms", "email", "consultationTime", "syllabusURL", "zoomURL", "syllabusNote"]
                .map { "\"\($0)\": \"\"" }.joined(separator: ",")
            return "{\"code\": \"A\", \"units\": 3, \"inGPA\": true, \"grade\": \"\(grade)\", \"status\": \"Final\", \(blanks), \"components\": [], \"cutoffs\": [], \"slots\": []}"
        }
        let json = "{\"activeTerm\": \"Y1 T2\", \"terms\": [{\"code\": \"Y1 T1\", \"courses\": [\(course("4.0"))]}, {\"code\": \"Y1 T2\", \"courses\": [\(course("9.9"))]}]}"
        XCTAssertThrowsError(try SeedImporter.importSeed(Data(json.utf8), context: context)) { XCTAssertTrue($0 is SeedError) }
        XCTAssertEqual(try count(Term.self), 0)
        XCTAssertEqual(try count(Course.self), 0)
        XCTAssertEqual(try count(GradeCutoff.self), 0)
        try seed()
        XCTAssertEqual(try count(Course.self), 75)
    }
}

/// Real files on disk: the data must survive closing and reopening the app.
@MainActor
final class PersistenceTests: IsolatedTestCase {
    private var folder: URL!
    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    private func open(allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration(schema: schema, url: folder.appending(path: "test.store"), allowsSave: allowsSave, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self, configurations: config)
    }

    func testDataSurvivesReopening() throws {
        try autoreleasepool {
            let container = try open()
            let context = container.mainContext
            try SeedImporter.seedSample(context, defaults: defaults)
            let active = try XCTUnwrap(TermService.activeTerm(in: TermService.allTerms(context)))
            let task = TaskItem(title: "Kept")
            context.insert(task)
            task.term = active
            task.course = active.sortedCourses.first
            try TermService.finishTerm(active, finalGrades: [:], context: context)
        }
        let container = try open()
        let context = container.mainContext
        try SeedImporter.seedSample(context, defaults: defaults)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Course>()), 75)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Term>()), 12)
        XCTAssertEqual(TermService.activeTerm(in: try TermService.allTerms(context))?.code, "Y1 T3")
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertEqual(task.title, "Kept")
        XCTAssertEqual(task.course?.code, "STT101A")
        XCTAssertEqual(task.term?.code, "Y1 T2")
    }

    func testFinishTermRollsBackWhenSavingFails() throws {
        try autoreleasepool {
            let container = try open()
            try SeedImporter.seedSample(container.mainContext, defaults: defaults)
        }
        let container = try open(allowsSave: false)
        let context = container.mainContext
        let term = try XCTUnwrap(TermService.activeTerm(in: TermService.allTerms(context)))
        XCTAssertThrowsError(try TermService.finishTerm(term, finalGrades: [:], context: context))
        let terms = try TermService.allTerms(context)
        XCTAssertEqual(TermService.activeTerm(in: terms)?.code, "Y1 T2")
        XCTAssertNil(terms[1].finishedAt)
        XCTAssertEqual(GradeEngine.summary(terms: terms).provisionalUnits, 17)
    }
}
