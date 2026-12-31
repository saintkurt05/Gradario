import SwiftData
import XCTest
@testable import KurtsTracker

/// Settings of its own for every test. The tests run inside the installed app, so `UserDefaults.standard` is the app's.
@MainActor
class IsolatedTestCase: XCTestCase {
    private(set) var defaults: UserDefaults!
    private let suite = "GradarioTests"
    private var appSettings: NSDictionary = [:]

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        appSettings = Self.appSettings()
    }
    override func tearDown() async throws {
        XCTAssertEqual(Self.appSettings(), appSettings, "This test changed the installed app's settings. Pass `defaults: defaults`.")
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
    }

    /// Without the keys iOS writes by itself.
    private static func appSettings() -> NSDictionary {
        let all = Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain(forName:)) ?? [:]
        return all.filter { key, _ in !["com.apple.", "Apple", "NS"].contains(where: key.hasPrefix) } as NSDictionary
    }
}

extension SeedImporter {
    /// Always the sample data, so the tests give the same results on a Mac that also has seed.personal.json.
    static func seedSample(_ context: ModelContext, defaults: UserDefaults) throws {
        try seedIfNeeded(context, defaults: defaults, from: sampleOnly)
    }
}

/// A fresh in-memory store per test. The container is a property so it outlives every model.
@MainActor
class EngineTestCase: IsolatedTestCase {
    var container: ModelContainer!
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        try await super.setUp()
        container = try AppStore.makeContainer(inMemory: true)
    }
    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    func seed() throws { try SeedImporter.seedSample(context, defaults: defaults) }
    func terms() throws -> [Term] { try TermService.allTerms(context) }
    func term(_ code: String) throws -> Term { try XCTUnwrap(terms().first { $0.code == code }, code) }
    func course(_ code: String) throws -> Course {
        try XCTUnwrap(context.fetch(FetchDescriptor<Course>()).first { $0.code == code }, code)
    }
    func count<M: PersistentModel>(_: M.Type) throws -> Int { try context.fetchCount(FetchDescriptor<M>()) }

    /// A term built from (units, grade, inGPA, status), outside the seed.
    func makeTerm(_ year: Int = 1, _ number: Int = 1,
                  _ courses: [(units: Double, grade: GradeValue?, inGPA: Bool, status: GradeStatus)]) -> Term {
        let term = Term(year: year, number: number)
        context.insert(term)
        for (index, item) in courses.enumerated() {
            let course = Course(code: "C\(index)", units: item.units, inGPA: item.inGPA)
            course.grade = item.grade
            course.gradeStatus = item.status
            context.insert(course)
            course.term = term
        }
        return term
    }

    @discardableResult
    func addTask(_ title: String = "Task", to course: Course, component: GradeComponent? = nil,
                 raw: Double? = nil, total: Double? = nil) -> TaskItem {
        let task = TaskItem(title: title)
        context.insert(task)
        task.term = course.term
        task.course = course
        task.component = component
        task.rawScore = raw
        task.totalScore = total
        return task
    }

    func assertOneActive(_ code: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try terms().filter { $0.status == .active }.map(\.code), [code], file: file, line: line)
    }
}
