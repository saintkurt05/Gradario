import XCTest
@testable import KurtsTracker

@MainActor
final class GradeEngineTests: EngineTestCase {
    func testSeedStanding() throws {
        try seed()
        let s = GradeEngine.summary(terms: try terms())
        // Y1 T1: 3×3.5 + 5×2.5 + 3×3.5 + 3×3.0 = 42.5 over 14 units.
        // Y1 T2: 3×(3.5 + 4.0 + 3.0 + 3.5 + 3.5) + 2×3.0 = 58.5 over 17 units.
        XCTAssertEqual(s.cgpa, 3.258) // 101 ÷ 31 = 3.25806
        XCTAssertEqual(s.honorPoints, 101)
        XCTAssertEqual(s.gradedUnits, 31)
        XCTAssertEqual(s.remainingUnits, 138)
        XCTAssertEqual(s.provisionalUnits, 17)
        XCTAssertEqual(s.failingCount, 0)
        XCTAssertEqual(s.tier, .honorableMention)
        XCTAssertEqual(s.tierLabel, "Honorable Mention")
    }

    func testSeedTermSummaries() throws {
        try seed()
        let rows = GradeEngine.termSummaries(try terms().reversed())
        XCTAssertEqual(rows.map(\.term.code), try terms().map(\.code))
        XCTAssertEqual(rows[0].gpa, 3.036) // 42.5 ÷ 14 = 3.03571
        XCTAssertEqual(rows[0].cumulativeGPA, 3.036)
        XCTAssertEqual(rows[0].deansList.label, "Second Honors")
        XCTAssertEqual(rows[1].gpa, 3.441) // 58.5 ÷ 17 = 3.44118
        XCTAssertEqual(rows[1].cumulativeGPA, 3.258)
        XCTAssertEqual(rows[1].gradedUnits, 17)
        XCTAssertEqual(rows[1].deansList.label, "First Honors (provisional)")
        XCTAssertNil(rows[2].gpa)
        XCTAssertNil(rows[2].cumulativeGPA)
        XCTAssertEqual(rows[2].deansList, .noGrades)
        XCTAssertEqual(rows[2].deansList.label, "")
    }

    func testSeedHonorsTargets() throws {
        try seed()
        let targets = GradeEngine.honorsTargets(for: GradeEngine.summary(terms: try terms()))
        XCTAssertEqual(targets.map(\.tier), [.honorableMention, .cumLaude, .magna, .summa])
        // (target × 169 − 101) ÷ 138: 439.8, 473.6, 507.4 and 541.2 points over 138 units.
        for (target, expected) in zip(targets, [3.1870, 3.4319, 3.6768, 3.9217]) {
            guard case .average(let needed) = target.requirement else { return XCTFail("\(target)") }
            XCTAssertEqual(needed, expected, accuracy: 0.00005)
        }
    }

    private func requirements(_ courses: [(units: Double, grade: GradeValue?, inGPA: Bool, status: GradeStatus)]) -> [HonorsTarget.Requirement] {
        GradeEngine.honorsTargets(for: GradeEngine.summary(terms: [makeTerm(1, 1, courses)])).map(\.requirement)
    }

    func testHonorsTargetEdges() {
        // 3.6 on half the units: Summa needs exactly 4.0, which is still possible.
        let half = requirements([(6, .g40, true, .final), (4, .g30, true, .final), (10, nil, true, .none)])
        guard case .average(let needed) = half[3] else { return XCTFail("\(half)") }
        XCTAssertEqual(needed, 4)
        XCTAssertEqual(requirements([(10, .g30, true, .final), (10, nil, true, .none)]).suffix(2), [.notPossible, .notPossible])
        // 3.4 exactly with everything graded.
        XCTAssertEqual(requirements([(4, .g40, true, .final), (6, .g30, true, .final)]), [.secured, .secured, .missed, .missed])
        // A failing grade rules out every tier.
        XCTAssertEqual(requirements([(3, .g40, true, .final), (0, .fail, false, .final), (3, nil, true, .none)]),
                       Array(repeating: .notPossible, count: 4))
        XCTAssertEqual(requirements([(3, .g40, true, .final), (0, .fail, false, .final)]), Array(repeating: .missed, count: 4))
        // Nothing graded: the target itself. Already far above it: never below zero.
        XCTAssertEqual(requirements([(3, nil, true, .none)])[1], .average(3.4))
        XCTAssertEqual(requirements([(99, .g40, true, .final), (1, nil, true, .none)])[0], .average(0))
    }

    func testTierLabelsAndFailing() {
        func summary(_ courses: [(units: Double, grade: GradeValue?, inGPA: Bool, status: GradeStatus)]) -> StandingSummary {
            GradeEngine.summary(terms: [makeTerm(1, 1, courses)])
        }
        XCTAssertEqual(summary([]).tierLabel, "No grades yet")
        XCTAssertNil(summary([]).cgpa)
        XCTAssertEqual(summary([(3, .g30, true, .final)]).tierLabel, "Below 3.200")
        // P and F are never part of the GPA; F and 0.0 count as failing in any course.
        let failed = summary([(3, .g40, true, .final), (3, .fail, false, .final), (3, .g00, false, .final), (3, .pass, false, .final)])
        XCTAssertEqual(failed.cgpa, 4)
        XCTAssertEqual(failed.failingCount, 2)
        XCTAssertNil(failed.tier)
        XCTAssertEqual(failed.tierLabel, "Not eligible (failing grade)")
        // Exactly 3.2, 3.4, 3.6 and 3.8, each built from thirds that don't add up cleanly in binary.
        for (fours, tier) in zip([2.0, 4, 6, 8], HonorsTier.allCases) {
            let s = summary([(fours / 3, .g40, true, .final), ((10 - fours) / 3, .g30, true, .final)])
            XCTAssertEqual(s.tier, tier)
            XCTAssertEqual(s.cgpa, tier.target)
        }
        // The rounded value decides: 3.3995 → 3.400, 3.3994 → 3.399.
        XCTAssertEqual(summary([(3995, .g40, true, .final), (6005, .g30, true, .final)]).tier, .cumLaude)
        XCTAssertEqual(summary([(3994, .g40, true, .final), (6006, .g30, true, .final)]).tier, .honorableMention)
    }

    func testDeansListRules() {
        func label(_ courses: [(units: Double, grade: GradeValue?, inGPA: Bool, status: GradeStatus)]) -> String {
            let status = GradeEngine.deansList(for: makeTerm(1, 1, courses))
            if case .notQualified(let reason, _) = status { return "\(status.label): \(reason)" }
            return status.label
        }
        XCTAssertEqual(label([(12, .g40, true, .final)]), "First Honors")
        XCTAssertEqual(label([(11, .g40, true, .final), (3, .pass, false, .final)]), "Not qualified: Fewer than 12 academic units")
        XCTAssertEqual(label([(12, .g40, true, .final), (3, .g15, true, .final)]), "Not qualified: A grade below 2.0")
        XCTAssertEqual(label([(12, .g40, true, .final), (3, .g20, true, .final)]), "First Honors")
        XCTAssertEqual(label([(12, .g40, true, .final), (3, .g00, true, .final)]), "Not qualified: A failing grade")
        XCTAssertEqual(label([(12, .g40, true, .final), (0, .fail, false, .final)]), "Not qualified: A failing grade")
        XCTAssertEqual(label([(12, .g25, true, .final)]), "Not qualified: Term GPA below 3.000")
        // Exact boundaries: 3.400 and 3.000, then just under each.
        XCTAssertEqual(label([(6, .g40, true, .final), (9, .g30, true, .final)]), "First Honors")
        XCTAssertEqual(label([(399, .g40, true, .final), (601, .g30, true, .final)]), "Second Honors")
        XCTAssertEqual(label([(12, .g30, true, .final)]), "Second Honors")
        XCTAssertEqual(label([(498, .g35, true, .final), (502, .g25, true, .final)]), "Not qualified: Term GPA below 3.000")
        // Missing academic grade waits; a missing non-academic one doesn't; a sure disqualifier doesn't wait.
        XCTAssertEqual(label([(12, .g40, true, .final), (3, nil, true, .none)]), "Waiting for grades")
        XCTAssertEqual(label([(12, .g40, true, .final), (3, nil, false, .none)]), "First Honors")
        XCTAssertEqual(label([(12, .g10, true, .final), (3, nil, true, .none)]), "Not qualified: A grade below 2.0")
        XCTAssertEqual(label([(12, nil, true, .none)]), "")
        // Provisional suffix, also from a course outside the GPA.
        XCTAssertEqual(label([(12, .g30, true, .final), (0, .pass, false, .provisional)]), "Second Honors (provisional)")
        XCTAssertEqual(label([(12, .g40, true, .provisional), (3, nil, true, .none)]), "Waiting for grades (provisional)")
        XCTAssertEqual(label([(12, .g25, true, .provisional)]), "Not qualified (provisional): Term GPA below 3.000")
    }
}
