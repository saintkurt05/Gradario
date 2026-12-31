import SwiftData
import XCTest
@testable import KurtsTracker

@MainActor
final class PrerequisiteRippleEngineTests: EngineTestCase {
    override func setUp() async throws {
        try await super.setUp()
        try seed()
    }

    private func move(_ code: String, to termCode: String) throws -> CourseRipple? {
        PrerequisiteRippleEngine.ripple(of: .move(toTermID: try term(termCode).id), to: try course(code), in: try terms())
    }
    private func drop(_ code: String) throws -> CourseRipple? {
        PrerequisiteRippleEngine.ripple(of: .drop, to: try course(code), in: try terms())
    }
    private func fail(_ code: String) throws -> CourseRipple? {
        PrerequisiteRippleEngine.ripple(of: .fail, to: try course(code), in: try terms())
    }
    @discardableResult
    private func add(_ code: String, to termCode: String, needs: [String] = []) throws -> Course {
        let course = try TermService.addCourse(code: code, units: 3, inGPA: true, to: term(termCode), context: context)
        course.prerequisiteCodes = needs
        return course
    }
    private func rows(_ ripple: CourseRipple?) -> [String] {
        (ripple?.affected ?? []).map { "\($0.code) \($0.termCode) \($0.reason)" }
    }

    // MARK: The thesis chain

    func testMovingTheFirstThesisCourse() throws {
        let ripple = try move("THSSEC1", to: "Y4 T2")
        XCTAssertEqual(rows(ripple), ["THSSEC2 Y4 T2 prerequisite", "PRCTSEC Y4 T3 prerequisite"])
        XCTAssertEqual(ripple?.message, "Moving THSSEC1 to Y4 T2 shifts THSSEC2 (now in Y4 T2) and PRCTSEC (now in Y4 T3). You'll need to move them yourself.")
        XCTAssertEqual(try move("THSSEC2", to: "Y4 T3")?.message, "Moving THSSEC2 to Y4 T3 shifts PRCTSEC (now in Y4 T3). You'll need to move it yourself.")
        XCTAssertNil(try move("PRCTSEC", to: "Y4 T2").flatMap { $0.affected.contains { $0.reason == .prerequisite } ? $0 : nil })
    }

    func testMovingWithSlackOrEarlierAffectsNothing() throws {
        XCTAssertNil(try move("THSSEC1", to: "Y3 T3"))
        XCTAssertNil(try move("THSSEC1", to: "Y4 T1")) // where it already is
        try TermService.addTerm(year: 5, number: 1, context: context)
        try TermService.moveCourse(course("PRCTSEC"), to: term("Y5 T1"), context: context)
        // THSSEC2 now needs Y4 T3, which still leaves PRCTSEC its Y5 T1.
        XCTAssertEqual(rows(try move("THSSEC1", to: "Y4 T2")), ["THSSEC2 Y4 T2 prerequisite"])
    }

    func testFailing() throws {
        XCTAssertEqual(try fail("THSSEC1")?.message, "Failing THSSEC1 means THSSEC2 (now in Y4 T2) and PRCTSEC (now in Y4 T3) must wait for the retake. You'll need to move them yourself.")
        XCTAssertEqual(try fail("THSSEC2")?.message, "Failing THSSEC2 means PRCTSEC (now in Y4 T3) must wait for the retake. You'll need to move it yourself.")
        XCTAssertNil(try fail("PRCTSEC"))
        // One term of slack is enough for the retake.
        try TermService.moveCourse(course("THSSEC1"), to: term("Y3 T3"), context: context)
        XCTAssertNil(try fail("THSSEC1"))
        // The retake is planned later than the next term.
        try TermService.addRetake(of: course("THSSEC1"), in: term("Y4 T2"), context: context)
        let first = try XCTUnwrap(term("Y3 T3").courses.first { $0.code == "THSSEC1" })
        XCTAssertEqual(rows(PrerequisiteRippleEngine.ripple(of: .fail, to: first, in: try terms())),
                       ["THSSEC2 Y4 T2 prerequisite", "PRCTSEC Y4 T3 prerequisite"])
    }

    /// Failing an old course: the retake can't be in a term that is over.
    func testRetakeIsNeverInAFinishedTerm() throws {
        try add("NEXT", to: "Y1 T3", needs: ["CCPROG1"])
        XCTAssertNil(try fail("CCPROG1")) // retake in Y1 T2, the current term
        try TermService.finishTerm(term("Y1 T2"), finalGrades: [:], context: context)
        XCTAssertEqual(rows(try fail("CCPROG1")), ["NEXT Y1 T3 prerequisite"])
    }

    func testDropping() throws {
        XCTAssertEqual(try drop("THSSEC1")?.message, "Dropping THSSEC1 holds up THSSEC2 (now in Y4 T2) and PRCTSEC (now in Y4 T3). They stay in your plan until you change them.")
        // Every dependent, however much slack it has.
        try add("LATE", to: "Y4 T3", needs: ["SCNET01"])
        XCTAssertEqual(rows(try drop("SCNET01")), ["LATE Y4 T3 prerequisite"])
        XCTAssertNil(try drop("PRCTSEC"))
    }

    // MARK: Attempts and passed courses

    func testPassedDependentsAreNeverAffected() throws {
        try course("THSSEC2").grade = .g30
        XCTAssertNil(try move("THSSEC1", to: "Y4 T3"))
        XCTAssertNil(try drop("THSSEC1"))
        XCTAssertNil(try fail("THSSEC1"))
    }

    func testAnotherAttemptKeepsDependentsInPlace() throws {
        let first = try course("THSSEC1")
        let retake = try TermService.addRetake(of: first, in: term("Y3 T3"), context: context)
        func ripple(_ change: PrerequisiteRippleEngine.Change, _ course: Course) throws -> [String] {
            rows(PrerequisiteRippleEngine.ripple(of: change, to: course, in: try terms()))
        }
        // The attempt in Y3 T3 still comes before THSSEC2.
        XCTAssertEqual(try ripple(.drop, first), [])
        XCTAssertEqual(try ripple(.move(toTermID: term("Y4 T3").id), first), [])
        // Without it, the one in Y4 T1 is still early enough; both gone or late is not.
        XCTAssertEqual(try ripple(.drop, retake), [])
        try TermService.moveCourse(first, to: term("Y4 T2"), context: context)
        XCTAssertEqual(try ripple(.drop, retake), ["THSSEC2 Y4 T2 prerequisite", "PRCTSEC Y4 T3 prerequisite"])
        // Once one attempt is passed, the others don't matter.
        retake.grade = .g20
        XCTAssertEqual(try ripple(.drop, first), [])
        XCTAssertEqual(try ripple(.fail, first), [])
        // A failed one doesn't help.
        retake.grade = .g00
        XCTAssertEqual(try ripple(.drop, first), ["THSSEC2 Y4 T2 prerequisite", "PRCTSEC Y4 T3 prerequisite"])
        // Moving the failed one changes nothing: the other is the one that counts.
        XCTAssertEqual(try ripple(.move(toTermID: term("Y4 T3").id), retake), [])
    }

    func testDependentWithTwoAttemptsCountsAtTheEarliest() throws {
        // THSSEC2 is also planned in Y4 T1, so PRCTSEC only waits when both attempts end up too late.
        let early = try TermService.addRetake(of: course("THSSEC2"), in: term("Y4 T1"), context: context)
        try TermService.moveCourse(course("THSSEC1"), to: term("Y3 T3"), context: context)
        XCTAssertEqual(early.prerequisiteCodes, ["THSSEC1"])
        XCTAssertEqual(rows(try move("THSSEC1", to: "Y4 T1")), ["THSSEC2 Y4 T1 prerequisite"])
        XCTAssertEqual(rows(try move("THSSEC1", to: "Y4 T2")),
                       ["THSSEC2 Y4 T1 prerequisite", "THSSEC2 Y4 T2 prerequisite", "PRCTSEC Y4 T3 prerequisite"])
    }

    // MARK: Moving before a prerequisite

    func testNeedsFirst() throws {
        let ripple = try move("THSSEC2", to: "Y4 T1")
        XCTAssertEqual(rows(ripple), ["THSSEC1 Y4 T1 needsFirst"])
        XCTAssertEqual(ripple?.message, "Moving THSSEC2 to Y4 T1 is too early: it needs THSSEC1 (now in Y4 T1) first.")
        try course("THSSEC1").grade = .g10
        XCTAssertNil(try move("THSSEC2", to: "Y4 T1"))
        try course("THSSEC2").prerequisiteCodes = ["NOTINPLAN", ""]
        XCTAssertNil(try move("THSSEC2", to: "Y1 T3"))
    }

    // MARK: Graph shapes

    func testCodesMatchLooselyAndByAlias() throws {
        try add("NSTPX", to: "Y1 T3", needs: [" nstp-01 "])
        XCTAssertEqual(rows(try drop("NSTPLT1")), ["NSTPX Y1 T3 prerequisite"])
        XCTAssertNil(try move("NSTPLT1", to: "Y1 T3")) // already passed
        try course("NSTPLT1").grade = nil
        XCTAssertEqual(rows(try move("NSTPLT1", to: "Y1 T3")), ["NSTPX Y1 T3 prerequisite"])
    }

    func testCycles() throws {
        try course("THSSEC1").prerequisiteCodes = ["PRCTSEC", "THSSEC1"]
        XCTAssertEqual(rows(try drop("THSSEC1")), ["THSSEC2 Y4 T2 prerequisite", "PRCTSEC Y4 T3 prerequisite"])
        // A loop further down must not push a course with plenty of slack.
        try add("A", to: "Y2 T1", needs: ["SCNET01", "B"])
        try add("B", to: "Y2 T2", needs: ["A"])
        try add("FAR", to: "Y4 T3", needs: ["B"])
        XCTAssertEqual(rows(try move("SCNET01", to: "Y2 T1")), ["A Y2 T1 prerequisite", "B Y2 T2 prerequisite"])
    }

    /// D can be reached through B or directly; the longer way decides.
    func testDiamondUsesTheLongestWay() throws {
        try add("B", to: "Y2 T1", needs: ["SCNET01"])
        try add("D", to: "Y2 T2", needs: ["SCNET01", "B"])
        try add("E", to: "Y2 T3", needs: ["D"])
        XCTAssertEqual(rows(try move("SCNET01", to: "Y2 T1")),
                       ["B Y2 T1 prerequisite", "D Y2 T2 prerequisite", "E Y2 T3 prerequisite"])
    }

    func testLongListsAreShortened() throws {
        for code in ["A", "B", "C", "D", "E"] { try add(code, to: "Y2 T1", needs: ["SCNET01"]) }
        XCTAssertEqual(try drop("SCNET01")?.message, "Dropping SCNET01 holds up A (now in Y2 T1), B (now in Y2 T1), C (now in Y2 T1) and 2 more. They stay in your plan until you change them.")
        XCTAssertEqual(try drop("SCNET01")?.affected.count, 5)
    }

    // MARK: Pairs

    func testPairsWorkBothWays() throws {
        XCTAssertNil(try move("SCNET01", to: "Y2 T1")) // nothing pairs them yet
        try course("SCNET01").pairedLabCode = "lbysnt1"
        XCTAssertEqual(try move("SCNET01", to: "Y2 T1")?.message, "Moving SCNET01 to Y2 T1 leaves its paired lab LBYSNT1 in Y1 T3. You'll need to move it yourself.")
        XCTAssertEqual(try drop("SCNET01")?.message, "Dropping SCNET01 leaves its paired lab LBYSNT1 in Y1 T3. It stays in your plan until you change it.")
        XCTAssertEqual(try move("LBYSNT1", to: "Y2 T1")?.message, "Moving LBYSNT1 to Y2 T1 leaves its paired lecture SCNET01 in Y1 T3. You'll need to move it yourself.")
        XCTAssertEqual(rows(try drop("LBYSNT1")), ["SCNET01 Y1 T3 pairedLab"])
        XCTAssertNil(try fail("SCNET01"))

        try course("LBYSNT1").pairedLabCode = "SCNET01" // stored on both: still listed once
        XCTAssertEqual(rows(try drop("SCNET01")), ["LBYSNT1 Y1 T3 pairedLab"])
        try add("NEXT", to: "Y2 T1", needs: ["SCNET01"])
        XCTAssertEqual(try move("SCNET01", to: "Y2 T1")?.message,
                       "Moving SCNET01 to Y2 T1 shifts NEXT (now in Y2 T1), and leaves its paired lab LBYSNT1 in Y1 T3. You'll need to move them yourself.")
        try course("SCNET01").prerequisiteCodes = ["SCSTDEV"]
        XCTAssertEqual(try move("SCNET01", to: "Y2 T1")?.message,
                       "Moving SCNET01 to Y2 T1 shifts NEXT (now in Y2 T1), and leaves its paired lab LBYSNT1 in Y1 T3. SCNET01 also needs SCSTDEV (now in Y2 T1) first.")
        try course("SCNET01").prerequisiteCodes = []

        try TermService.moveCourse(course("LBYSNT1"), to: term("Y2 T2"), context: context)
        XCTAssertNil(try move("SCNET01", to: "Y2 T2").flatMap { $0.affected.contains { $0.reason == .pairedLab } ? $0 : nil }) // together again
        try course("LBYSNT1").grade = .g40
        XCTAssertEqual(rows(try move("SCNET01", to: "Y2 T1")), ["NEXT Y2 T1 prerequisite"])
    }

    func testPairWithTwoAttemptsIsListedOnce() throws {
        let lab = try course("LBYSNT1")
        lab.pairedLabCode = "SCNET01"
        let retake = try TermService.addRetake(of: lab, in: term("Y2 T2"), context: context)
        XCTAssertEqual(retake.pairedLabCode, "SCNET01")
        XCTAssertEqual(rows(try move("SCNET01", to: "Y2 T1")), ["LBYSNT1 Y1 T3 pairedLab"])
        lab.grade = .g00
        XCTAssertEqual(rows(try move("SCNET01", to: "Y2 T1")), ["LBYSNT1 Y2 T2 pairedLab"])
        XCTAssertNil(try move("SCNET01", to: "Y2 T2"))
        retake.grade = .g20
        XCTAssertNil(try move("SCNET01", to: "Y2 T1"))
    }

    // MARK: The whole plan

    func testNoFalsePositivesInTheSeed() throws {
        let terms = try terms()
        for course in terms.flatMap(\.courses) where !["THSSEC1", "THSSEC2", "PRCTSEC"].contains(course.code) {
            for change in [.drop, .fail] + terms.map({ PrerequisiteRippleEngine.Change.move(toTermID: $0.id) }) {
                XCTAssertNil(PrerequisiteRippleEngine.ripple(of: change, to: course, in: terms), course.code)
            }
        }
        // Only these moves of the chain do anything.
        for (code, expected) in [("THSSEC1", ["Y4 T2", "Y4 T3"]), ("THSSEC2", ["Y1 T1", "Y1 T2", "Y1 T3", "Y2 T1", "Y2 T2", "Y2 T3", "Y3 T1", "Y3 T2", "Y3 T3", "Y4 T1", "Y4 T3"]),
                                 ("PRCTSEC", ["Y1 T1", "Y1 T2", "Y1 T3", "Y2 T1", "Y2 T2", "Y2 T3", "Y3 T1", "Y3 T2", "Y3 T3", "Y4 T1", "Y4 T2"])] {
            XCTAssertEqual(try terms.map(\.code).filter { try move(code, to: $0) != nil }, expected, code)
        }
    }

    // MARK: Known prerequisites

    private func stored() throws -> [String: [String]] {
        let courses = try context.fetch(FetchDescriptor<Course>()).filter { !$0.prerequisiteCodes.isEmpty }
        return Dictionary(uniqueKeysWithValues: courses.map { ($0.code, $0.prerequisiteCodes) })
    }

    func testNewSeedHasTheKnownPrerequisites() throws {
        XCTAssertEqual(try stored(), ["THSSEC2": ["THSSEC1"], "PRCTSEC": ["THSSEC2"]])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Course>()).filter(\.isLab).count, 8)
        XCTAssertTrue(try context.fetch(FetchDescriptor<Course>()).allSatisfy { $0.pairedLabCode == nil })
    }

    func testOldStoreIsFilledOnceAndNeverOverwritten() throws {
        // A store from before prerequisites existed has no marker.
        defaults.removeObject(forKey: "seed.prerequisitesFilled")
        try course("THSSEC2").prerequisiteCodes = ["SCRESME"]
        try course("PRCTSEC").prerequisiteCodes = []
        try SeedImporter.seedSample(context, defaults: defaults)
        XCTAssertEqual(try stored(), ["THSSEC2": ["SCRESME"], "PRCTSEC": ["THSSEC2"]])
        XCTAssertFalse(context.hasChanges)
        try course("PRCTSEC").prerequisiteCodes = []
        try SeedImporter.seedSample(context, defaults: defaults)
        XCTAssertEqual(try stored(), ["THSSEC2": ["SCRESME"]])
    }

    func testClearedPrerequisitesStayClearedAfterANewSeed() throws {
        container = try AppStore.makeContainer(inMemory: true)
        try SeedImporter.seedSample(context, defaults: defaults)
        XCTAssertEqual(try stored().count, 2)
        try course("PRCTSEC").prerequisiteCodes = []
        try SeedImporter.seedSample(context, defaults: defaults)
        XCTAssertEqual(try stored(), ["THSSEC2": ["THSSEC1"]])
    }

    func testRetakeCopiesPrerequisitesAndPair() throws {
        let thesis = try course("THSSEC2")
        thesis.pairedLabCode = "LBYX"
        let retake = try TermService.addRetake(of: thesis, in: term("Y4 T3"), context: context)
        XCTAssertEqual(retake.prerequisiteCodes, ["THSSEC1"])
        XCTAssertEqual(retake.pairedLabCode, "LBYX")
    }
}
