import Foundation

/// Where a course can still end up, and what each grade takes. All shares are fractions of the course, 0…1.
struct ReverseTarget {
    enum Requirement: Equatable {
        case locked               // reached even with zeros from here on
        case needed(Double)       // average on what's left, rounded up to 0.01% so the shown number is enough
        case impossible           // above the ceiling
    }
    struct Bracket: Identifiable, Equatable {
        var grade: GradeValue
        var cutoff: Double
        var requirement: Requirement
        var id: String { grade.id }
    }

    var bankedPoints: Double
    var gradedWeight: Double
    var remainingWeight: Double
    /// Never negative: bonus points can put banked above graded.
    var pointsLost: Double { max(0, gradedWeight - bankedPoints) }
    /// The ceiling: full marks on everything left.
    var maxPossible: Double { bankedPoints + remainingWeight }
    /// Highest grade first. P/F courses have the single bracket P.
    var brackets: [Bracket]
    /// DLSU grade with full marks, and with zeros, on everything left.
    var bestGrade: GradeValue
    var worstGrade: GradeValue
    /// The next grade above the current standing that can still be reached.
    var next: Bracket?
    /// Set when everything left is in one component, e.g. "Final Exam".
    var onlyRemaining: String?
    /// Scored components with no item count: treated as finished, though more items may come.
    /// While this isn't empty, the ceiling and floor are assumptions, so never state them as fact.
    var assumedFinished: [String]
    /// The grade worth aiming for: the next one up, or else the best one within reach.
    var goal: Bracket? { next ?? brackets.first { $0.requirement != .impossible } }
    /// True when all there is to say is "settled", "locked in" or "out of reach", and an item count could change it.
    var needsItemCount: Bool {
        guard hasScores, !assumedFinished.isEmpty else { return false }
        if case .needed = goal?.requirement { return false }
        return true
    }
    var hasScores: Bool { gradedWeight > 0 }
    var isFinalized: Bool { remainingWeight == 0 }
}

enum ReverseTargetCalculator {
    /// Absorbs floating-point noise only.
    private static let tolerance = 1e-9

    /// Nil until the grade weights add up to 100%.
    static func target(for course: Course) -> ReverseTarget? {
        let standing = CourseEngine.standing(for: course)
        guard standing.weightStatus == .ready else { return nil }
        // Three weights of 33.33% also count as set up. Sharing out the real total keeps this in step with the standing.
        let total = standing.weightTotal
        let unscored = standing.components.map { part in
            (name: part.component.name,
             left: (part.component.weight - CourseEngine.itemWeight(for: part.component) * Double(part.itemsScored)) / total)
        }.filter { $0.left > tolerance }
        let remaining = unscored.reduce(0) { $0 + $1.left }
        let banked = standing.pointsEarned / total
        let ceiling = banked + remaining

        let table = CourseEngine.cutoffTable(for: course)
        let wanted: [(GradeValue, Double)] = course.inGPA
            ? table.compactMap { row in row.grade > 0 ? GradeValue(points: row.grade).map { ($0, row.minimum) } : nil }
            : table.filter { $0.grade >= 1 }.map(\.minimum).min().map { [(.pass, $0)] } ?? []
        let brackets = wanted.map { grade, cutoff in
            ReverseTarget.Bracket(grade: grade, cutoff: cutoff,
                                  requirement: requirement(cutoff, banked: banked, remaining: remaining, ceiling: ceiling))
        }
        let current = standing.percentage ?? 0
        return ReverseTarget(
            bankedPoints: banked,
            gradedWeight: standing.percentage == nil ? 0 : 1 - remaining,
            remainingWeight: remaining,
            brackets: brackets,
            bestGrade: CourseEngine.grade(forPercentage: ceiling, cutoffs: course.cutoffs),
            worstGrade: CourseEngine.grade(forPercentage: banked, cutoffs: course.cutoffs),
            next: brackets.last { bracket in
                if case .needed = bracket.requirement { bracket.cutoff > current + tolerance } else { false }
            },
            onlyRemaining: unscored.count == 1 ? unscored[0].name : nil,
            assumedFinished: standing.components
                .filter { $0.component.expectedItems == nil && $0.itemsScored > 0 && $0.itemsScored == $0.itemsEntered && $0.component.weight > 0 }
                .map(\.component.name))
    }

    private static func requirement(_ cutoff: Double, banked: Double, remaining: Double, ceiling: Double) -> ReverseTarget.Requirement {
        if banked + tolerance >= cutoff { return .locked }
        if cutoff > ceiling + tolerance { return .impossible }
        return .needed(min(1, ((cutoff - banked) / remaining * 10_000 - 1e-6).rounded(.up) / 10_000))
    }
}
