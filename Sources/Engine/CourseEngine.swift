import Foundation

struct ComponentStanding: Identifiable {
    var component: GradeComponent
    /// Mean percentage of scored items, 0…1. Nil until something is scored.
    var average: Double?
    /// Points earned out of the whole course, 0…1.
    var pointsEarned: Double
    var itemsScored: Int
    var itemsEntered: Int
    var id: UUID { component.id }
}

enum WeightStatus: Equatable {
    case notSetUp
    case incomplete(total: Double)
    case ready
    /// "100% set up" or "Setup needed".
    var label: String { self == .ready ? "100% set up" : "Setup needed" }
}

struct CourseStanding {
    /// Graded work only: Σ(average × weight) ÷ Σ(weights with a score). Nil until something is scored.
    var percentage: Double?
    /// DLSU grade at `percentage` using the course's own cutoffs.
    var grade: GradeValue?
    /// Points earned out of the whole course, 0…1.
    var pointsEarned: Double
    var weightTotal: Double
    var weightStatus: WeightStatus
    var components: [ComponentStanding]
}

enum CourseEngine {
    /// Workbook "standard" cutoffs, 4.0 → 0.0.
    static let standardCutoffs: [(grade: Double, minimum: Double)] = [
        (4.0, 0.97), (3.5, 0.94), (3.0, 0.91), (2.5, 0.87), (2.0, 0.83), (1.5, 0.79), (1.0, 0.75), (0.0, 0)
    ]
    static func standing(for course: Course) -> CourseStanding {
        let components = course.sortedComponents.map(standing(for:))
        let scored = components.filter { $0.average != nil }
        let scoredWeight = scored.reduce(0) { $0 + $1.component.weight }
        let percentage = scoredWeight > 0
            ? scored.reduce(0) { $0 + ($1.average ?? 0) * $1.component.weight } / scoredWeight : nil
        return CourseStanding(
            percentage: percentage,
            grade: percentage.map { grade(forPercentage: $0, cutoffs: course.cutoffs) },
            pointsEarned: components.reduce(0) { $0 + $1.pointsEarned },
            weightTotal: weightTotal(of: course),
            weightStatus: weightStatus(for: course),
            components: components)
    }

    private static func standing(for component: GradeComponent) -> ComponentStanding {
        let scores = component.tasks.compactMap(\.percentage)
        let sum = scores.reduce(0, +)
        return ComponentStanding(
            component: component,
            average: scores.isEmpty ? nil : sum / Double(scores.count),
            pointsEarned: sum * itemWeight(for: component),
            itemsScored: scores.count,
            itemsEntered: component.tasks.count)
    }

    private static func weightTotal(of course: Course) -> Double { course.components.reduce(0) { $0 + $1.weight } }

    /// Falls back to `standardCutoffs` when `cutoffs` is empty.
    static func grade(forPercentage percentage: Double, cutoffs: [GradeCutoff]) -> GradeValue {
        // The tolerance only absorbs floating-point noise; 94.9% never becomes 95%.
        let earned = table(cutoffs).first { percentage + 1e-9 >= $0.minimum }
        return earned.flatMap { GradeValue(points: $0.grade) } ?? .g00
    }

    static func weightStatus(for course: Course) -> WeightStatus {
        guard !course.components.isEmpty else { return .notSetUp }
        let total = weightTotal(of: course)
        return abs(total - 1) <= 0.0005 + 1e-9 ? .ready : .incomplete(total: total)
    }

    /// One item's share of the course: weight ÷ max(expectedItems, items entered, 1).
    /// `includingNewItem` counts one extra item, for a task not saved to this component yet.
    static func itemWeight(for component: GradeComponent, includingNewItem: Bool = false) -> Double {
        let entered = component.tasks.count + (includingNewItem ? 1 : 0)
        return component.weight / Double(max(component.expectedItems ?? 0, entered, 1))
    }

    /// percentage × item weight, or nil without a score or component.
    static func weightedScore(for task: TaskItem) -> Double? {
        guard let percentage = task.percentage, let component = task.component else { return nil }
        return percentage * itemWeight(for: component)
    }

    /// Weights add up to 100% and every component that counts has a score, so one early quiz can't
    /// stand in for the whole course.
    static func scoresCoverWholeCourse(_ course: Course) -> Bool {
        weightStatus(for: course) == .ready
            && course.components.allSatisfy { $0.weight <= 0 || $0.tasks.contains { $0.percentage != nil } }
    }

    /// The course's own cutoffs, or the standard ones, highest grade first.
    static func cutoffTable(for course: Course) -> [(grade: Double, minimum: Double)] { table(course.cutoffs) }

    private static func table(_ cutoffs: [GradeCutoff]) -> [(grade: Double, minimum: Double)] {
        (cutoffs.isEmpty ? standardCutoffs : cutoffs.map { (grade: $0.grade, minimum: $0.minimum) })
            .sorted { $0.grade > $1.grade }
    }

    /// Grade to pre-fill in the Finish Term wizard: the computed DLSU grade (P/F for non-GPA
    /// courses) once scores cover the whole course, otherwise the grade already recorded.
    /// A recorded grade of the wrong kind for the course is never suggested.
    static func suggestedFinalGrade(for course: Course) -> GradeValue? {
        guard scoresCoverWholeCourse(course), let computed = standing(for: course).grade else {
            return course.grade.flatMap { $0.fits(inGPA: course.inGPA) ? $0 : nil }
        }
        if course.inGPA { return computed }
        return (computed.points ?? 0) >= 1 ? .pass : .fail
    }
}
