import XCTest
@testable import KurtsTracker

@MainActor
final class HonorsStrategyTests: EngineTestCase {
    // MARK: Study ROI

    func testHalfStepGains() throws {
        try seed()
        XCTAssertEqual(try XCTUnwrap(GradeEngine.summary(terms: try terms()).gradedUnits), 31)
        let five = StudyROIRanker.gpaGain(units: 5, over: 31), three = StudyROIRanker.gpaGain(units: 3, over: 31)
        XCTAssertEqual(five, 0.081, accuracy: 0.0005)
        XCTAssertEqual(three, 0.048, accuracy: 0.0005)
        XCTAssertEqual(five / three, 1.67, accuracy: 0.005)
        XCTAssertEqual(StudyROIRanker.gpaGain(units: 3, over: 0), 0)
    }

    /// One component worth 100%, half of it scored at `score`.
    private func track(_ code: String, _ score: Double, units: Double = 3) throws -> Course {
        let course = try course(code)
        course.units = units
        for old in course.components { context.delete(old) }
        let part = GradeComponent(name: "All", weight: 1, expectedItems: 2)
        context.insert(part)
        course.components = [part]
        addTask(to: course, component: part, raw: score, total: 100)
        return course
    }

    func testRanksBigCoursesWithSmallGapsFirst() throws {
        try seed()
        XCTAssertTrue(StudyROIRanker.rank(terms: try terms()).isEmpty, "No scores yet")
        _ = try track("SCPROG1", 93)            // 1% to 3.5
        _ = try track("SCORARC", 93, units: 5)  // the same gap, more units
        _ = try track("GEUSELF", 88)            // 3% to 3.0
        let ranked = StudyROIRanker.rank(terms: try terms())
        XCTAssertEqual(ranked.map(\.course.code), ["SCORARC", "SCPROG1", "GEUSELF"])
        XCTAssertEqual(ranked[0].target, .g35)
        XCTAssertEqual(ranked[0].distance, 0.01, accuracy: 1e-9)
        let total = try terms().flatMap(\.courses).filter { $0.honorPoints != nil }.reduce(0) { $0 + $1.units }
        XCTAssertEqual(ranked[0].cgpaGain, 2.5 / total, accuracy: 1e-12)
        XCTAssertEqual(ranked[0].score, ranked[0].cgpaGain / 0.01, accuracy: 1e-6)
    }

    func testSkipsCoursesWithNoRoomToJump() throws {
        try seed()
        _ = try track("SCPROG1", 98)                       // already 4.0
        try track("SCORARC", 93).gradeStatus = .final      // settled
        let done = try track("GEUSELF", 93)
        done.components[0].expectedItems = 1               // everything is scored
        try track("GEMATMW", 93).inGPA = false
        XCTAssertTrue(StudyROIRanker.rank(terms: try terms()).isEmpty)
    }

    func testStepFromZeroIsAWholePoint() throws {
        try seed()
        let course = try track("SCPROG1", 70)
        course.grade = nil
        let jump = try XCTUnwrap(StudyROIRanker.rank(terms: try terms()).first)
        XCTAssertEqual(jump.target, .g10)
        XCTAssertEqual(jump.cgpaGain, 3.0 / 31, accuracy: 1e-12) // 28 graded + its own 3
    }

    // MARK: Fragility

    func testHealthySeedHasAnEmptyWatchlist() throws {
        try seed()
        XCTAssertEqual(FragilityAuditor.watchlist(terms: try terms()), [])
        // 3 units in the last term: noted there, but nothing to act on for years.
        let last = FragilityAuditor.risks(in: try term("Y4 T3"))
        XCTAssertEqual(last.map(\.kind), [.underload])
        XCTAssertEqual(last.map(\.isUpcoming), [true])
    }

    func testBelowTwoLosesDeansListDespiteAHighGPA() throws {
        try seed()
        let pe = try course("PE1CRDO")
        pe.grade = .g15
        let term = try term("Y1 T2")
        XCTAssertEqual(GradeEngine.termGPA(term), 3.265) // (58.5 − 2×1.5) ÷ 17 = 3.26471
        XCTAssertEqual(GradeEngine.deansList(for: term), .notQualified(reason: "A grade below 2.0", provisional: true))
        let risk = try XCTUnwrap(FragilityAuditor.watchlist(terms: try terms()).first)
        XCTAssertEqual(risk.kind, .lowGrade)
        XCTAssertEqual(risk.severity, .critical)
        XCTAssertEqual(risk.threatens, [.deansList])
        XCTAssertEqual(risk.courseID, pe.id)
        XCTAssertTrue(risk.message.contains("3.265"))
        pe.grade = .g20
        XCTAssertEqual(FragilityAuditor.watchlist(terms: try terms()).map(\.severity), [.warning])
        pe.grade = .g25
        XCTAssertEqual(FragilityAuditor.watchlist(terms: try terms()), [])
    }

    func testFailures() throws {
        try seed()
        try course("LASARE1").grade = .fail
        var risks = FragilityAuditor.watchlist(terms: try terms())
        XCTAssertEqual(risks.map(\.kind), [.nonGPAFailure])
        XCTAssertTrue(risks[0].threatens.contains(.latin))
        XCTAssertEqual(GradeEngine.summary(terms: try terms()).tierLabel, "Not eligible (failing grade)")
        XCTAssertEqual(GradeEngine.summary(terms: try terms()).cgpa, 3.258)
        try course("CCPROG1").grade = .g00 // a finished term still counts for Latin honors
        risks = FragilityAuditor.watchlist(terms: try terms())
        XCTAssertEqual(risks.map(\.kind), [.nonGPAFailure, .academicFailure])
        XCTAssertEqual(risks[1].threatens, [.deansList, .latin])
    }

    func testUnderloadInTheActiveTerm() throws {
        try seed()
        for course in try term("Y1 T2").courses.filter(\.inGPA).prefix(3) { course.inGPA = false; course.grade = nil }
        let risks = FragilityAuditor.watchlist(terms: try terms())
        XCTAssertEqual(risks.map(\.kind), [.underload])
        XCTAssertEqual(risks.first?.severity, .critical)
    }

    func testScoresCountUntilTheGradeIsFinal() throws {
        try seed()
        let course = try track("SCPROG1", 80) // on track for 1.5, recorded as higher
        XCTAssertEqual(FragilityAuditor.watchlist(terms: try terms()).first?.title, "SCPROG1 is on track for 1.5")
        course.gradeStatus = .final
        XCTAssertEqual(FragilityAuditor.watchlist(terms: try terms()), [])
    }

    func testFinalTwoIsNotSaidToBeAtRiskOfDropping() throws {
        let term = makeTerm(1, 1, [(12, .g40, true, .final), (3, .g20, true, .final)])
        term.status = .active
        let risk = try XCTUnwrap(FragilityAuditor.risks(in: term).first)
        XCTAssertEqual(risk.severity, .warning)
        XCTAssertFalse(risk.message.contains("lower would"))
    }

    // MARK: Uncertainty band

    /// Four 3-unit courses, all waiting for grades.
    private func bandTerm() -> Term { makeTerm(1, 1, Array(repeating: (3, nil, true, .none), count: 4)) }
    private func simulate(_ term: Term, best: [GradeValue], worst: [GradeValue]) -> GradeBand {
        let courses = zip(term.sortedCourses, zip(best, worst)).map {
            SimulatedCourse(id: $0.id, code: $0.code, units: $0.units, best: $1.0, expected: $1.0, worst: $1.1)
        }
        return GradeBandSimulator.band(for: term, simulated: courses, terms: [term])
    }

    func testVerdicts() throws {
        let term = bandTerm()
        let high: [GradeValue] = [.g40, .g40, .g40, .g40]
        func verdict(_ best: [GradeValue], _ worst: [GradeValue]) -> GradeBand.Verdict { simulate(term, best: best, worst: worst).verdict }
        XCTAssertEqual(verdict(high, [.g35, .g35, .g35, .g35]), .firstHonorsLocked)
        XCTAssertEqual(verdict(high, [.g40, .g40, .g40, .g20]), .firstHonorsLocked)      // 3.5, lowest is exactly 2.0
        XCTAssertEqual(verdict(high, [.g30, .g30, .g30, .g30]), .secondHonorsLocked)
        XCTAssertEqual(verdict(high, [.g40, .g40, .g40, .g15]), .onTheBubble(reason: "Worst case: C3 is below 2.0.")) // 3.375
        XCTAssertEqual(verdict(high, [.g30, .g30, .g30, .g25]), .onTheBubble(reason: "Worst case: the term GPA is below 3.000.")) // 2.875
        XCTAssertEqual(verdict([.g30, .g30, .g30, .g25], [.g20, .g20, .g20, .g20]).label, "Not Qualified")
        XCTAssertEqual(verdict([.g40, .g40, .g40, .g15], [.g40, .g40, .g40, .g15]), .notQualified(reason: "C3 is below 2.0."))
    }

    func testFailedOrLightTermsNeverQualify() throws {
        let failed = makeTerm(1, 1, Array(repeating: (3, nil, true, .none), count: 4) + [(0, .fail, false, .final)])
        XCTAssertEqual(simulate(failed, best: Array(repeating: .g40, count: 4), worst: Array(repeating: .g40, count: 4)).verdict,
                       .notQualified(reason: "C4 is failing."))
        let light = makeTerm(1, 2, Array(repeating: (3, nil, true, .none), count: 3))
        XCTAssertEqual(simulate(light, best: [.g40, .g40, .g40], worst: [.g40, .g40, .g40]).verdict.label, "Not Qualified")
    }

    func testRangesFromTrackedDataLeaveGradesAlone() throws {
        try seed()
        let term = try term("Y1 T2"), stt = try course("STT101A")
        try XCTUnwrap(stt.components.first { $0.name.contains("Quizzes") }).tasks = [addTask(to: stt, raw: 92, total: 100)]
        try course("PE1CRDO").gradeStatus = .final
        var simulated = GradeBandSimulator.tracked(term)
        XCTAssertFalse(simulated.contains { $0.code == "PE1CRDO" || $0.code == "LASARE1" })
        let tracked = try XCTUnwrap(simulated.first { $0.code == "STT101A" })
        XCTAssertEqual([tracked.best, tracked.expected, tracked.worst], [.g40, .g35, .g00])
        XCTAssertEqual(simulated.filter { $0.code != "STT101A" }.count { $0.best == $0.worst }, simulated.count - 1)

        let before = try terms().flatMap(\.courses).map(\.gradeRaw)
        let band = GradeBandSimulator.band(for: term, simulated: simulated, terms: try terms())
        // 58.5 honor points with STT101A at 3.5: 48 without it, 60 with a 4.0.
        XCTAssertEqual(band.term, .init(worst: GradeEngine.gpa(points: 48, units: 17), expected: GradeEngine.gpa(points: 58.5, units: 17), best: 3.529))
        XCTAssertEqual(band.cumulative.best, 3.306) // (42.5 + 60) ÷ 31 = 3.30645
        XCTAssertEqual(band.verdict, .onTheBubble(reason: "Worst case: STT101A is below 2.0."))

        let index = try XCTUnwrap(simulated.firstIndex { $0.code == "STT101A" })
        simulated[index].set(.worst, to: .g35)
        XCTAssertEqual(simulated[index].expected, .g35)
        XCTAssertEqual(GradeBandSimulator.band(for: term, simulated: simulated, terms: try terms()).verdict, .firstHonorsLocked)
        XCTAssertEqual(try terms().flatMap(\.courses).map(\.gradeRaw), before)
        XCTAssertEqual(GradeBandSimulator.tracked(term)[index], tracked, "Reset goes back to the tracked grades")
    }

    /// One 50% quiz can't cap the course while more quizzes may come.
    func testNoItemCountLeavesTheRangeOpen() throws {
        try seed()
        let term = try term("Y1 T2"), stt = try course("STT101A") // cutoffs 95, 89, 83, 78, 72, 66, 60
        let quizzes = try XCTUnwrap(stt.components.first { $0.name.contains("Quizzes") }) // 60%
        addTask(to: stt, component: quizzes, raw: 50, total: 100)
        func grades() throws -> [GradeValue?] {
            let course = try XCTUnwrap(GradeBandSimulator.tracked(term).first { $0.code == "STT101A" })
            return [course.best, course.expected, course.worst]
        }
        XCTAssertNil(quizzes.expectedItems)
        XCTAssertEqual(try grades(), [.g40, .g00, .g00])
        quizzes.expectedItems = 2 // 15 banked, 85 at most
        XCTAssertEqual(try grades(), [.g30, .g00, .g00])
        quizzes.expectedItems = 1 // 30 banked, 70 at most
        XCTAssertEqual(try grades(), [.g15, .g00, .g00])
    }

    func testUnknownCourseSpansEverythingAndOrderHolds() throws {
        let term = bandTerm()
        let simulated = GradeBandSimulator.tracked(term)
        XCTAssertEqual(simulated.map(\.expected), [nil, nil, nil, nil])
        let band = GradeBandSimulator.band(for: term, simulated: simulated, terms: [term])
        XCTAssertEqual(band.term, .init(worst: 0, expected: nil, best: 4))
        var course = simulated[0]
        course.set(.expected, to: .g30)
        course.set(.best, to: .g25)
        XCTAssertEqual([course.best, course.expected, course.worst], [.g25, .g25, .g00])
        course.set(.worst, to: .g35)
        XCTAssertEqual([course.best, course.expected, course.worst], [.g35, .g35, .g35])
    }

    /// With every grade recorded, the auditor, the simulator and the Dean's List line must tell the same story.
    func testVerdictsAgreeWithDeansList() {
        for lastUnits in [2.0, 3.0] { // 11 and 12 units
            let term = makeTerm(1, 1, [(6, .g40, true, .provisional), (3, .g40, true, .provisional), (lastUnits, .g40, true, .provisional)])
            term.status = .active
            let courses = term.sortedCourses
            for a in GradeValue.numeric { for b in GradeValue.numeric { for c in GradeValue.numeric {
                for (course, grade) in zip(courses, [a, b, c]) { course.grade = grade }
                let band = GradeBandSimulator.band(for: term, simulated: GradeBandSimulator.tracked(term), terms: [term])
                let note = "\(lastUnits): \(a) \(b) \(c)"
                switch GradeEngine.deansList(for: term) {
                case .firstHonors: XCTAssertEqual(band.verdict, .firstHonorsLocked, note)
                case .secondHonors: XCTAssertEqual(band.verdict, .secondHonorsLocked, note)
                default: XCTAssertEqual(band.verdict.label, "Not Qualified", note)
                }
                XCTAssertEqual(band.term.expected, GradeEngine.termGPA(term), note)
                XCTAssertEqual(FragilityAuditor.severity(of: term) == .critical,
                               lastUnits < 3 || [a, b, c].contains { ($0.points ?? 0) < 2 }, note)
            } } }
        }
    }

    /// A P on an academic course isn't a GPA grade, so the course still waits for one; an F there is a failure.
    func testWrongKindOfGradeOnAnAcademicCourse() throws {
        for status in [GradeStatus.provisional, .final] {
            let passed = makeTerm(1, 1, [(12, .g40, true, .final), (3, .pass, true, status)])
            XCTAssertEqual(GradeEngine.deansList(for: passed), .waitingForGrades(provisional: status == .provisional))
            let simulated = GradeBandSimulator.tracked(passed)
            XCTAssertEqual(simulated.map(\.code), ["C1"])
            XCTAssertEqual(GradeBandSimulator.band(for: passed, simulated: simulated, terms: [passed]).verdict,
                           .onTheBubble(reason: "Worst case: C1 is below 2.0."))

            let failed = makeTerm(1, 2, [(12, .g40, true, .final), (3, .fail, true, status)])
            XCTAssertEqual(GradeEngine.deansList(for: failed).label.prefix(13), "Not qualified")
            XCTAssertEqual(GradeBandSimulator.band(for: failed, simulated: GradeBandSimulator.tracked(failed), terms: [failed]).verdict.label, "Not Qualified")
            XCTAssertEqual(FragilityAuditor.watchlist(terms: [failed]).first?.kind, .academicFailure)
        }
    }

    func testReasonWhenEveryGradeIsFinal() {
        let term = makeTerm(1, 1, [(12, .g25, true, .final)])
        XCTAssertEqual(GradeBandSimulator.band(for: term, simulated: GradeBandSimulator.tracked(term), terms: [term]).verdict,
                       .notQualified(reason: "The term GPA is below 3.000."))
    }
}
