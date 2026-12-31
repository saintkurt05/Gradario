import Foundation

/// How much one step up in a course would help, and how close it is.
struct StudyJump: Identifiable {
    var course: Course
    var target: GradeValue
    /// Percentage points between the current standing and the next cutoff, 0…1.
    var distance: Double
    var cgpaGain: Double
    var termGPAGain: Double
    var score: Double
    var id: UUID { course.id }
}

enum StudyROIRanker {
    /// Gaps under half a point count the same, so a hair's breadth doesn't win on its own.
    private static let smallestGap = 0.005

    /// Active In-GPA courses with scores and a reachable next grade, best return first.
    static func rank(terms: [Term]) -> [StudyJump] {
        guard let active = terms.first(where: { $0.status == .active }) else { return [] }
        let graded = terms.flatMap(\.courses).filter { $0.honorPoints != nil }.reduce(0) { $0 + $1.units }
        let termUnits = active.courses.filter(\.inGPA).reduce(0) { $0 + $1.units }
        return active.courses.compactMap { course -> StudyJump? in
            guard course.inGPA, course.units > 0, course.gradeStatus != .final else { return nil }
            let standing = CourseEngine.standing(for: course)
            guard let percentage = standing.percentage, let current = standing.grade?.points,
                  let next = ReverseTargetCalculator.target(for: course)?.next, let points = next.grade.points, points > current else { return nil }
            let distance = next.cutoff - percentage
            // 0.5 for every step except 0.0 to 1.0.
            let step = points - current
            // A course without a recorded grade joins the average once it has one.
            let units = graded + (course.honorPoints == nil ? course.units : 0)
            let gain = gpaGain(units: course.units, step: step, over: units)
            return StudyJump(course: course, target: next.grade, distance: distance, cgpaGain: gain,
                             termGPAGain: gpaGain(units: course.units, step: step, over: termUnits),
                             score: gain / max(distance, smallestGap))
        }
        .sorted { ($1.score, $0.course.code) < ($0.score, $1.course.code) }
    }

    static func gpaGain(units: Double, step: Double = 0.5, over total: Double) -> Double { total > 0 ? units * step / total : 0 }
}
