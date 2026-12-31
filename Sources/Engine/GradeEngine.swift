import Foundation

enum HonorsTier: String, CaseIterable, Identifiable {
    case honorableMention = "Honorable Mention", cumLaude = "Cum Laude"
    case magna = "Magna Cum Laude", summa = "Summa Cum Laude"
    var id: String { rawValue }
    var target: Double {
        switch self {
        case .honorableMention: 3.2
        case .cumLaude: 3.4
        case .magna: 3.6
        case .summa: 3.8
        }
    }
}

struct StandingSummary: Equatable {
    /// Rounded to 3 decimals. Nil until something is graded.
    var cgpa: Double?
    var honorPoints: Double
    var gradedUnits: Double
    var provisionalUnits: Double
    var totalProgramUnits: Double
    var failingCount: Int
    /// Nil when below 3.200, when nothing is graded, or when there is a failing grade.
    var tier: HonorsTier?
    var remainingUnits: Double { max(0, totalProgramUnits - gradedUnits) }
    var isProvisional: Bool { provisionalUnits > 0 }
    /// "Cum Laude", "Below 3.200", "Not eligible (failing grade)" or "No grades yet".
    var tierLabel: String
}

struct HonorsTarget: Identifiable, Equatable {
    enum Requirement: Equatable {
        case average(Double)      // needed on remaining units, 0…4
        case notPossible          // would need more than 4.0
        case secured              // program complete and target met
        case missed               // program complete and target not met
    }
    var tier: HonorsTier
    var requirement: Requirement
    var id: String { tier.id }
}

enum DeansListStatus: Equatable {
    case noGrades
    case waitingForGrades(provisional: Bool)
    case firstHonors(provisional: Bool)
    case secondHonors(provisional: Bool)
    case notQualified(reason: String, provisional: Bool)
    /// e.g. "First Honors (provisional)", "Waiting for grades", "Not qualified". Empty for `.noGrades`.
    var label: String {
        switch self {
        case .noGrades: ""
        case .waitingForGrades(let p): "Waiting for grades" + Self.suffix(p)
        case .firstHonors(let p): "First Honors" + Self.suffix(p)
        case .secondHonors(let p): "Second Honors" + Self.suffix(p)
        case .notQualified(_, let p): "Not qualified" + Self.suffix(p)
        }
    }
    private static func suffix(_ provisional: Bool) -> String { provisional ? " (provisional)" : "" }
}

struct TermSummary: Identifiable {
    var term: Term
    var gradedUnits: Double
    var gpa: Double?
    var cumulativeGPA: Double?
    var deansList: DeansListStatus
    var id: UUID { term.id }
}

enum GradeEngine {
    /// Running totals over In-GPA courses with a numeric grade.
    private struct Tally {
        var points = 0.0, units = 0.0
        init(_ courses: [Course]) {
            for course in courses {
                guard let earned = course.honorPoints else { continue }
                points += earned
                units += course.units
            }
        }
        var gpa: Double? { GradeEngine.gpa(points: points, units: units) }
    }

    /// Rounded to 3 decimals, half up; the nudge keeps x.xxx5 from landing just below the half.
    static func gpa(points: Double, units: Double) -> Double? {
        units > 0 ? (points / units * 1000 + 1e-7).rounded() / 1000 : nil
    }

    // Dean's List rules (Student Handbook 2021-2025, 11.1), shared with the auditor and the simulator.
    static let deansListUnits = 12.0, firstHonorsGPA = 3.4, secondHonorsGPA = 3.0, lowestDeansListGrade = 2.0
    static let underloadReason = "Fewer than \(Fmt.units(deansListUnits)) academic units"

    static func summary(terms: [Term]) -> StandingSummary {
        let courses = terms.flatMap(\.courses)
        let tally = Tally(courses)
        let failing = courses.filter { $0.grade?.isFailing == true }.count
        let cgpa = tally.gpa
        let reached = cgpa.flatMap { gpa in HonorsTier.allCases.last { gpa >= $0.target } }
        let tier = failing == 0 ? reached : nil
        let label = if failing > 0 { "Not eligible (failing grade)" }
            else if cgpa == nil { "No grades yet" }
            else { tier?.rawValue ?? "Below 3.200" }
        return StandingSummary(
            cgpa: cgpa,
            honorPoints: tally.points,
            gradedUnits: tally.units,
            provisionalUnits: Tally(courses.filter { $0.gradeStatus == .provisional }).units,
            totalProgramUnits: courses.filter(\.inGPA).reduce(0) { $0 + $1.units },
            failingCount: failing,
            tier: tier,
            tierLabel: label)
    }

    static func termGPA(_ term: Term) -> Double? { Tally(term.courses).gpa }

    /// In term order. `cumulativeGPA` is nil for terms with no graded units.
    static func termSummaries(_ terms: [Term]) -> [TermSummary] {
        var soFar: [Course] = []
        return terms.sorted { $0.sortIndex < $1.sortIndex }.map { term in
            soFar += term.courses
            let tally = Tally(term.courses)
            return TermSummary(term: term, gradedUnits: tally.units, gpa: tally.gpa,
                               cumulativeGPA: tally.units > 0 ? Tally(soFar).gpa : nil,
                               deansList: deansList(for: term))
        }
    }

    /// Reasons that later grades can't undo come before "waiting".
    static func deansList(for term: Term) -> DeansListStatus {
        let graded = term.courses.filter { $0.grade != nil }
        guard !graded.isEmpty else { return .noGrades }
        let provisional = graded.contains { $0.gradeStatus == .provisional }
        func no(_ reason: String) -> DeansListStatus { .notQualified(reason: reason, provisional: provisional) }

        let academic = term.courses.filter(\.inGPA)
        // A P isn't a GPA grade, so an academic course that has one is still waiting.
        let missing = academic.filter { $0.grade?.points == nil }
        let tally = Tally(academic)
        if graded.contains(where: { $0.grade?.isFailing == true }) { return no("A failing grade") }
        if academic.contains(where: { ($0.grade?.points ?? 4) < lowestDeansListGrade }) { return no("A grade below 2.0") }
        if tally.units + missing.reduce(0, { $0 + $1.units }) < deansListUnits { return no(underloadReason) }
        if !missing.isEmpty { return .waitingForGrades(provisional: provisional) }
        let gpa = tally.gpa ?? 0
        if gpa >= firstHonorsGPA { return .firstHonors(provisional: provisional) }
        if gpa >= secondHonorsGPA { return .secondHonors(provisional: provisional) }
        return no("Term GPA below 3.000")
    }

    /// With a failing grade no tier can be reached, whatever the remaining grades are.
    static func honorsTargets(for summary: StandingSummary) -> [HonorsTarget] {
        HonorsTier.allCases.map { tier in
            let requirement: HonorsTarget.Requirement
            if summary.gradedUnits > 0 && summary.remainingUnits < 1e-9 {
                requirement = summary.failingCount == 0 && (summary.cgpa ?? 0) >= tier.target ? .secured : .missed
            } else if summary.failingCount > 0 {
                requirement = .notPossible
            } else if summary.remainingUnits < 1e-9 {
                requirement = .average(tier.target) // no academic courses at all
            } else {
                let needed = (tier.target * summary.totalProgramUnits - summary.honorPoints) / summary.remainingUnits
                requirement = needed > 4 + 1e-9 ? .notPossible : .average(min(4, max(0, needed)))
            }
            return HonorsTarget(tier: tier, requirement: requirement)
        }
    }
}
