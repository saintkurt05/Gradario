import XCTest
@testable import KurtsTracker

@MainActor
final class CourseEngineTests: EngineTestCase {
    func testCutoffBoundaries() throws {
        try seed()
        let stt = try course("STT101A").cutoffs
        let sttTable: [(Double, GradeValue)] = [(0.95, .g40), (0.89, .g35), (0.83, .g30), (0.78, .g25), (0.72, .g20), (0.66, .g15), (0.6, .g10)]
        let standard: [(Double, GradeValue)] = [(0.97, .g40), (0.94, .g35), (0.91, .g30), (0.87, .g25), (0.83, .g20), (0.79, .g15), (0.75, .g10)]
        for (cutoffs, table) in [(stt, sttTable), ([], standard), (try course("SCPROG1").cutoffs, standard)] {
            for (index, (minimum, grade)) in table.enumerated() {
                let below = index + 1 < table.count ? table[index + 1].1 : .g00
                XCTAssertEqual(CourseEngine.grade(forPercentage: minimum, cutoffs: cutoffs), grade)
                XCTAssertEqual(CourseEngine.grade(forPercentage: minimum - 1e-12, cutoffs: cutoffs), grade)
                XCTAssertEqual(CourseEngine.grade(forPercentage: minimum - 0.0001, cutoffs: cutoffs), below)
            }
            XCTAssertEqual(CourseEngine.grade(forPercentage: 0, cutoffs: cutoffs), .g00)
            XCTAssertEqual(CourseEngine.grade(forPercentage: 1.1, cutoffs: cutoffs), .g40)
        }
        XCTAssertEqual(CourseEngine.grade(forPercentage: 0.949, cutoffs: stt), .g35)
    }

    func testStandingFromScores() throws {
        try seed()
        let stt = try course("STT101A")
        let parts = stt.sortedComponents
        XCTAssertNil(CourseEngine.standing(for: stt).percentage)
        XCTAssertNil(CourseEngine.standing(for: stt).grade)

        let quiz = addTask(to: stt, component: parts[0], raw: 18, total: 20)
        addTask(to: stt, component: parts[0], raw: 8, total: 10)
        addTask(to: stt, component: parts[0])
        addTask(to: stt, component: parts[1], raw: 10, total: 10)
        addTask(to: stt, raw: 0, total: 10) // no component, so it can't count
        let standing = CourseEngine.standing(for: stt)
        XCTAssertEqual(try XCTUnwrap(standing.percentage), (0.85 * 0.6 + 0.2) / 0.8, accuracy: 1e-12)
        XCTAssertEqual(standing.grade, .g30)
        XCTAssertEqual(standing.pointsEarned, 0.34 + 0.2, accuracy: 1e-12)
        XCTAssertEqual(standing.components.map(\.itemsScored), [2, 1, 0])
        XCTAssertEqual(standing.components.map(\.itemsEntered), [3, 1, 0])
        XCTAssertNil(standing.components[2].average)
        XCTAssertEqual(standing.weightStatus, .ready)
        // Three items entered, so each quiz is worth 20% of the course.
        XCTAssertEqual(try XCTUnwrap(CourseEngine.weightedScore(for: quiz)), 0.18, accuracy: 1e-12)
        XCTAssertEqual(CourseEngine.itemWeight(for: parts[0], includingNewItem: true), 0.15, accuracy: 1e-12)
    }

    func testItemWeightAndBonus() throws {
        try seed()
        let stt = try course("STT101A")
        let part = stt.sortedComponents[0]
        XCTAssertEqual(CourseEngine.itemWeight(for: part), 0.6)
        part.expectedItems = 4
        let bonus = addTask(to: stt, component: part, raw: 12, total: 10)
        XCTAssertEqual(try XCTUnwrap(CourseEngine.weightedScore(for: bonus)), 0.18, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(CourseEngine.standing(for: stt).percentage), 1.2, accuracy: 1e-12)
        for _ in 0..<5 { addTask(to: stt, component: part) }
        XCTAssertEqual(CourseEngine.itemWeight(for: part), 0.1, accuracy: 1e-12) // more items than promised
        XCTAssertNil(CourseEngine.weightedScore(for: addTask(to: stt, component: part, raw: 1, total: 0)))
        XCTAssertNil(CourseEngine.weightedScore(for: addTask(to: stt, raw: 1, total: 2)))
    }

    func testWeightStatus() throws {
        try seed()
        let empty = CourseEngine.weightStatus(for: try course("SCPROG1"))
        XCTAssertEqual(empty, .notSetUp)
        XCTAssertEqual(empty.label, "Setup needed")
        let stt = try course("STT101A")
        let part = stt.sortedComponents[0]
        for (weight, ready) in [(0.6005, true), (0.5995, true), (0.601, false), (0.599, false)] {
            part.weight = weight
            XCTAssertEqual(CourseEngine.weightStatus(for: stt).label, ready ? "100% set up" : "Setup needed", "\(weight)")
        }
    }

    func testSuggestedFinalGrade() throws {
        try seed()
        let stt = try course("STT101A")
        let parts = stt.sortedComponents
        // One low participation score must not replace the recorded 3.5.
        addTask(to: stt, component: parts[1], raw: 5, total: 10)
        XCTAssertFalse(CourseEngine.scoresCoverWholeCourse(stt))
        XCTAssertEqual(CourseEngine.suggestedFinalGrade(for: stt), .g35)
        let quiz = addTask(to: stt, component: parts[0], raw: 80, total: 100)
        let project = addTask(to: stt, component: parts[2])
        XCTAssertEqual(CourseEngine.suggestedFinalGrade(for: stt), .g35)
        project.rawScore = 9
        project.totalScore = 10
        XCTAssertTrue(CourseEngine.scoresCoverWholeCourse(stt))
        XCTAssertEqual(CourseEngine.suggestedFinalGrade(for: stt), .g20) // 0.48 + 0.10 + 0.18 = 76%
        // All scored, but the weights no longer add up.
        parts[0].weight = 0.5
        XCTAssertFalse(CourseEngine.scoresCoverWholeCourse(stt))
        XCTAssertEqual(CourseEngine.suggestedFinalGrade(for: stt), .g35)
        parts[0].weight = 0.6

        stt.inGPA = false
        XCTAssertEqual(CourseEngine.suggestedFinalGrade(for: stt), .pass)
        quiz.rawScore = 53 // 59.8%
        XCTAssertEqual(CourseEngine.suggestedFinalGrade(for: stt), .fail)
    }

    func testComponentWithoutWeightNeedsNoScore() throws {
        try seed()
        let stt = try course("STT101A")
        let parts = stt.sortedComponents
        parts[0].weight = 0.8
        parts[2].weight = 0
        addTask(to: stt, component: parts[0], raw: 1, total: 1)
        addTask(to: stt, component: parts[1], raw: 1, total: 1)
        XCTAssertTrue(CourseEngine.scoresCoverWholeCourse(stt))
    }

    func testRecordedGradeIsSuggestedOnlyWhenItFits() throws {
        try seed()
        XCTAssertNil(CourseEngine.suggestedFinalGrade(for: try course("SCDATAM")))
        XCTAssertEqual(CourseEngine.suggestedFinalGrade(for: try course("LASARE1")), .pass)
        try course("LASARE1").inGPA = true
        XCTAssertNil(CourseEngine.suggestedFinalGrade(for: try course("LASARE1")))
        try course("SCPROG1").inGPA = false
        XCTAssertNil(CourseEngine.suggestedFinalGrade(for: try course("SCPROG1")))
    }
}
