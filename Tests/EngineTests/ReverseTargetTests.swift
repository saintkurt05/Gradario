import XCTest
@testable import KurtsTracker

/// STT101A: Participation 20, Quizzes 60, Project 20; cutoffs 95, 89, 83, 78, 72, 66, 60.
@MainActor
final class ReverseTargetTests: EngineTestCase {
    private func part(_ name: String, of course: Course) throws -> GradeComponent {
        try XCTUnwrap(course.components.first { $0.name.contains(name) }, name)
    }
    private func needed(_ course: Course) throws -> [String: ReverseTarget.Requirement] {
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: course))
        return Dictionary(uniqueKeysWithValues: target.brackets.map { ($0.grade.rawValue, $0.requirement) })
    }

    func testBriefExample() throws {
        try seed()
        let stt = try course("STT101A")
        let quizzes = try part("Quizzes", of: stt)
        XCTAssertEqual(quizzes.weight, 0.6)
        addTask(to: stt, component: quizzes, raw: 92, total: 100)
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: stt))
        XCTAssertEqual(target.bankedPoints, 0.552, accuracy: 1e-12)
        XCTAssertEqual(target.gradedWeight, 0.6, accuracy: 1e-12)
        XCTAssertEqual(target.remainingWeight, 0.4, accuracy: 1e-12)
        XCTAssertEqual(target.pointsLost, 0.048, accuracy: 1e-12)
        XCTAssertEqual(target.maxPossible, 0.952, accuracy: 1e-12)
        let all = try needed(stt)
        XCTAssertEqual(all["4.0"], .needed(0.995))
        XCTAssertEqual(all["3.5"], .needed(0.845))
        XCTAssertEqual(Fmt.exactPercent(0.995), "99.50%")
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(target.bestGrade, .g40)
        XCTAssertEqual(target.worstGrade, .g00)
        XCTAssertEqual(target.next?.grade, .g40)
        XCTAssertEqual(target.assumedFinished, [quizzes.name])
    }

    func testLockedAndImpossible() throws {
        try seed()
        let stt = try course("STT101A")
        addTask(to: stt, component: try part("Quizzes", of: stt), raw: 85, total: 100)
        addTask(to: stt, component: try part("Participation", of: stt), raw: 1, total: 1)
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: stt)) // 71 banked, 91 at most
        let all = try needed(stt)
        XCTAssertEqual(all["4.0"], .impossible)
        XCTAssertEqual(all["3.5"], .needed(0.9))
        XCTAssertEqual(all["2.0"], .needed(0.05))
        XCTAssertEqual(all["1.5"], .locked)
        XCTAssertEqual(target.onlyRemaining, try part("Project", of: stt).name)
        XCTAssertEqual(target.next?.grade, .g35) // standing 88.75%, cutoff 89%
    }

    /// "Out of reach", "locked in" and "settled" can't be stated while more items may come.
    func testMissingItemCountIsAskedForInsteadOfAVerdict() throws {
        try seed()
        let stt = try course("STT101A")
        let quizzes = try part("Quizzes", of: stt)
        func target() throws -> ReverseTarget { try XCTUnwrap(ReverseTargetCalculator.target(for: stt)) }
        XCTAssertFalse(try target().needsItemCount, "No scores yet")

        let quiz = addTask(to: stt, component: quizzes, raw: 30, total: 100) // 18 banked, 58 at most, 60 to pass
        XCTAssertNil(try target().goal)
        XCTAssertTrue(try target().needsItemCount)
        quizzes.expectedItems = 1
        XCTAssertNil(try target().goal)
        XCTAssertFalse(try target().needsItemCount, "Now it's a fact")

        quizzes.expectedItems = nil
        quiz.rawScore = 92 // still a grade to aim for
        XCTAssertFalse(try target().needsItemCount)
        quiz.rawScore = 160 // 96 banked: 4.0 looks locked
        XCTAssertEqual(try target().goal?.requirement, .locked)
        XCTAssertTrue(try target().needsItemCount)

        quiz.rawScore = 90
        for name in ["Participation", "Project"] { addTask(to: stt, component: try part(name, of: stt), raw: 90, total: 100) }
        XCTAssertTrue(try target().isFinalized)
        XCTAssertTrue(try target().needsItemCount)
        for component in stt.components { component.expectedItems = 1 }
        XCTAssertFalse(try target().needsItemCount)
    }

    func testNothingScoredShowsTheCutoffs() throws {
        try seed()
        let stt = try course("STT101A")
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: stt))
        XCTAssertFalse(target.hasScores)
        XCTAssertEqual(target.maxPossible, 1, accuracy: 1e-12)
        for bracket in target.brackets { XCTAssertEqual(bracket.requirement, .needed(bracket.cutoff)) }
        XCTAssertNil(ReverseTargetCalculator.target(for: try course("SCPROG1")), "No weights yet")
        stt.sortedComponents[0].weight = 0.1
        XCTAssertNil(ReverseTargetCalculator.target(for: stt), "Weights don't add up")
    }

    func testFinalizedCourse() throws {
        try seed()
        let stt = try course("STT101A")
        for component in stt.components { addTask(to: stt, component: component, raw: 90, total: 100) }
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: stt))
        XCTAssertTrue(target.isFinalized)
        XCTAssertEqual(target.maxPossible, 0.9, accuracy: 1e-12)
        XCTAssertEqual(target.brackets.map(\.requirement), [.impossible] + Array(repeating: .locked, count: 6))
        XCTAssertEqual(target.bestGrade, .g35)
        XCTAssertEqual(target.worstGrade, .g35)
        XCTAssertNil(target.next)
    }

    func testCustomCutoffsBonusAndPassFail() throws {
        try seed()
        let stt = try course("STT101A")
        try XCTUnwrap(stt.cutoffs.first { $0.grade == 4 }).minimum = 0.9
        addTask(to: stt, component: try part("Quizzes", of: stt), raw: 110, total: 100)
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: stt))
        XCTAssertEqual(target.pointsLost, 0)
        XCTAssertEqual(try needed(stt)["4.0"], .needed(0.6))
        stt.inGPA = false
        XCTAssertEqual(try needed(stt), ["P": .locked])
    }

    /// Scoring exactly what the app shows must always earn the grade.
    func testShownNumberIsEnough() throws {
        try seed()
        let stt = try course("STT101A")
        let quizzes = try part("Quizzes", of: stt)
        quizzes.expectedItems = 3
        addTask(to: stt, component: quizzes, raw: 77, total: 90)
        let rest = [addTask(to: stt, component: quizzes), addTask(to: stt, component: quizzes),
                    addTask(to: stt, component: try part("Participation", of: stt)), addTask(to: stt, component: try part("Project", of: stt))]
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: stt))
        XCTAssertEqual(target.remainingWeight, 0.8, accuracy: 1e-12)
        XCTAssertEqual(target.assumedFinished, [])
        var checked = 0
        for bracket in target.brackets {
            guard case .needed(let average) = bracket.requirement else { continue }
            for task in rest { task.rawScore = average; task.totalScore = 1 }
            XCTAssertEqual(CourseEngine.standing(for: stt).grade, bracket.grade)
            for task in rest { task.rawScore = average - 0.00011 }
            XCTAssertNotEqual(CourseEngine.standing(for: stt).grade, bracket.grade)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 3)
    }

    /// Thirds typed as 33.33% count as set up, so the 0.01% that's missing must not cost a grade.
    func testWeightsOfAThirdAgreeWithTheStanding() throws {
        try seed()
        let course = try course("SCPROG1") // standard cutoffs, 4.0 at 97%
        for index in 0..<3 {
            let part = GradeComponent(name: "Part \(index)", weight: 0.3333, sortOrder: index)
            context.insert(part)
            part.course = course
            addTask(to: course, component: part, raw: 97, total: 100)
        }
        let target = try XCTUnwrap(ReverseTargetCalculator.target(for: course))
        XCTAssertTrue(target.isFinalized)
        XCTAssertEqual(CourseEngine.standing(for: course).grade, .g40)
        XCTAssertEqual([target.worstGrade, target.bestGrade], [.g40, .g40])
        XCTAssertEqual(target.brackets.first?.requirement, .locked)
        XCTAssertEqual(target.pointsLost, 0.03, accuracy: 1e-12)
    }
}
