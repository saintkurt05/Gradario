import Foundation

/// One course whose grade isn't final, with the grades being tried out. Holds values only, so nothing here can reach a saved grade.
struct SimulatedCourse: Identifiable, Equatable {
    enum Case: String, CaseIterable, Identifiable { case best = "Best", expected = "Expected", worst = "Worst"; var id: String { rawValue } }

    var id: UUID
    var code: String
    var units: Double
    private(set) var best: GradeValue
    /// Nil until there is something to base it on.
    private(set) var expected: GradeValue?
    private(set) var worst: GradeValue

    init(id: UUID = UUID(), code: String, units: Double, best: GradeValue, expected: GradeValue?, worst: GradeValue) {
        self.id = id
        self.code = code
        self.units = units
        self.best = best
        self.expected = expected
        self.worst = worst
    }

    subscript(_ which: Case) -> GradeValue? {
        switch which {
        case .best: best
        case .expected: expected
        case .worst: worst
        }
    }

    /// Moves the other two when needed, so worst ≤ expected ≤ best always holds.
    mutating func set(_ which: Case, to grade: GradeValue) {
        func points(_ g: GradeValue) -> Double { g.points ?? 0 }
        switch which {
        case .best:
            best = grade
            if let e = expected, points(e) > points(grade) { expected = grade }
            if points(worst) > points(grade) { worst = grade }
        case .expected:
            expected = grade
            if points(best) < points(grade) { best = grade }
            if points(worst) > points(grade) { worst = grade }
        case .worst:
            worst = grade
            if let e = expected, points(e) < points(grade) { expected = grade }
            if points(best) < points(grade) { best = grade }
        }
    }
}

struct GradeBand: Equatable {
    enum Verdict: Equatable {
        case firstHonorsLocked, secondHonorsLocked
        /// `reason` is what goes wrong in the worst case.
        case onTheBubble(reason: String)
        case notQualified(reason: String)
        var label: String {
            switch self {
            case .firstHonorsLocked: "First Honors Locked"
            case .secondHonorsLocked: "Second Honors Locked"
            case .onTheBubble: "On the Bubble"
            case .notQualified: "Not Qualified"
            }
        }
        var reason: String? {
            switch self {
            case .firstHonorsLocked, .secondHonorsLocked: nil
            case .onTheBubble(let reason), .notQualified(let reason): reason
            }
        }
    }
    struct Range: Equatable {
        var worst: Double?
        /// Nil until every course has an expected grade.
        var expected: Double?
        var best: Double?
    }
    var term: Range
    var cumulative: Range
    var verdict: Verdict
}

enum GradeBandSimulator {
    /// The In-GPA courses still waiting for a final grade. Scores give the range: full marks, the current
    /// standing, and zeros on what's left. Without scores, the recorded grade; without that, anything is possible.
    /// A scored component with no item count may get more items, so then the two ends stay open.
    /// A P on an academic course isn't a GPA grade, so it still counts as waiting. An F is a 0.0.
    static func tracked(_ term: Term) -> [SimulatedCourse] {
        term.sortedCourses.filter { $0.inGPA && ($0.gradeStatus != .final || $0.grade == .pass) }.map { course in
            if let target = ReverseTargetCalculator.target(for: course), target.hasScores,
               let standing = CourseEngine.standing(for: course).grade {
                let isOpen = !target.assumedFinished.isEmpty && !target.isFinalized
                return SimulatedCourse(id: course.id, code: course.code, units: course.units,
                                       best: isOpen ? .g40 : target.bestGrade, expected: standing,
                                       worst: isOpen ? .g00 : target.worstGrade)
            }
            let recorded: GradeValue? = course.grade == .pass ? nil : course.grade == .fail ? .g00 : course.grade
            return SimulatedCourse(id: course.id, code: course.code, units: course.units,
                                   best: recorded ?? .g40, expected: recorded, worst: recorded ?? .g00)
        }
    }

    static func band(for term: Term, simulated: [SimulatedCourse], terms: [Term]) -> GradeBand {
        let ids = Set(simulated.map(\.id))
        let fixed = term.courses.filter { $0.honorPoints != nil && !ids.contains($0.id) }
        let others = terms.filter { $0.id != term.id }.flatMap(\.courses).filter { $0.honorPoints != nil }
        func total(_ courses: [Course]) -> (points: Double, units: Double) {
            (courses.reduce(0) { $0 + ($1.honorPoints ?? 0) }, courses.reduce(0) { $0 + $1.units })
        }
        let own = total(fixed), rest = total(others)
        let units = own.units + simulated.reduce(0) { $0 + $1.units }

        func points(_ which: SimulatedCourse.Case) -> Double? {
            simulated.reduce(Optional(own.points)) { sum, course in
                guard let sum, let grade = course[which]?.points else { return nil }
                return sum + grade * course.units
            }
        }
        func range(adding base: (points: Double, units: Double)) -> GradeBand.Range {
            func gpa(_ which: SimulatedCourse.Case) -> Double? {
                points(which).flatMap { GradeEngine.gpa(points: $0 + base.points, units: units + base.units) }
            }
            return .init(worst: gpa(.worst), expected: gpa(.expected), best: gpa(.best))
        }
        let termRange = range(adding: (0, 0))

        /// Every Dean's List rule only gets easier as grades rise, so checking the two ends covers all cases between.
        func problem(_ which: SimulatedCourse.Case, gpa: Double?) -> String? {
            if let failed = term.courses.first(where: { $0.grade?.isFailing == true && !ids.contains($0.id) }) { return "\(failed.code) is failing." }
            let lowest = GradeEngine.lowestDeansListGrade
            if let low = fixed.first(where: { ($0.grade?.points ?? 4) < lowest })?.code
                ?? simulated.first(where: { ($0[which]?.points ?? 0) < lowest })?.code { return "\(low) is below 2.0." }
            if units < GradeEngine.deansListUnits { return "Fewer than \(Fmt.units(GradeEngine.deansListUnits)) academic units." }
            guard (gpa ?? 0) < GradeEngine.secondHonorsGPA else { return nil }
            if which == .worst { return "the term GPA is below 3.000." }
            return simulated.isEmpty ? "The term GPA is below 3.000." : "Even the best case is below a 3.000 term GPA."
        }
        let verdict: GradeBand.Verdict = if let reason = problem(.best, gpa: termRange.best) { .notQualified(reason: reason) }
            else if let reason = problem(.worst, gpa: termRange.worst) { .onTheBubble(reason: "Worst case: \(reason)") }
            else if (termRange.worst ?? 0) >= GradeEngine.firstHonorsGPA { .firstHonorsLocked }
            else { .secondHonorsLocked }
        return GradeBand(term: termRange, cumulative: range(adding: rest), verdict: verdict)
    }
}
