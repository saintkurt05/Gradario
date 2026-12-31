import SwiftUI

/// One course on step 1 of the wizard, copied out of the model.
struct FinishTermGradeDraft: Identifiable {
    let id: UUID
    let code: String
    let units: Double
    let inGPA: Bool
    let recorded: GradeValue?
    /// A recorded grade that can't be used with the course's In GPA setting. Finishing clears it.
    let unfitGrade: GradeValue?
    let recordedStatus: GradeStatus
    /// Set only when the course has scores.
    let scorePercentage: Double?
    let scoreGrade: GradeValue?
    let scoresCoverCourse: Bool
    let componentsScored: Int
    let componentCount: Int
    let prefilled: GradeValue?
    var selected: GradeValue?

    init(_ course: Course) {
        let fitting = { (grade: GradeValue?) in grade.flatMap { $0.fits(inGPA: course.inGPA) ? $0 : nil } }
        let standing = CourseEngine.standing(for: course)
        let suggestion = fitting(CourseEngine.suggestedFinalGrade(for: course))
        id = course.id
        code = course.code
        units = course.units
        inGPA = course.inGPA
        recorded = fitting(course.grade)
        unfitGrade = recorded == nil ? course.grade : nil
        recordedStatus = course.gradeStatus
        scorePercentage = standing.percentage
        scoreGrade = course.inGPA ? standing.grade : standing.grade.map { $0.isFailing ? .fail : .pass }
        scoresCoverCourse = CourseEngine.scoresCoverWholeCourse(course)
        let counted = standing.components.filter { $0.component.weight > 0 }
        componentsScored = counted.filter { $0.average != nil }.count
        componentCount = counted.count
        // A grade that is already final is official, so scores are shown but don't replace it.
        prefilled = recorded != nil && recordedStatus == .final ? recorded : (suggestion ?? recorded)
        selected = prefilled
    }

    /// A failing grade that finishing would newly lock in.
    var locksNewFail: Bool {
        selected?.isFailing == true && !(recorded?.isFailing == true && recordedStatus == .final)
    }

    var options: [GradeValue] { inGPA ? GradeValue.numeric : GradeValue.passFail }

    /// Preview only, rounded like GradeEngine. The official number comes from GradeEngine once the grades are saved.
    static func previewGPA(_ drafts: [FinishTermGradeDraft]) -> Double? {
        var units = 0.0, points = 0.0
        for draft in drafts where draft.inGPA {
            guard let value = draft.selected?.points else { continue }
            units += draft.units
            points += draft.units * value
        }
        return units > 0 ? (points / units * 1000 + 1e-7).rounded() / 1000 : nil
    }
}

struct FinishTermGradeRow: View {
    @Binding var draft: FinishTermGradeDraft
    var ripple: CourseRipple?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(draft.code, selection: $draft.selected) {
                // finishTerm keeps a recorded grade when none is passed, so "No grade" is offered only without one.
                if draft.recorded == nil { Text("No grade").tag(GradeValue?.none) }
                ForEach(draft.options) { Text($0.rawValue).tag(Optional($0)) }
            }
            Group {
                if let percentage = draft.scorePercentage, let grade = draft.scoreGrade {
                    let lead = draft.scoresCoverCourse ? "From your scores:" : "So far"
                    let tail = draft.scoresCoverCourse ? ""
                        : draft.componentsScored < draft.componentCount
                        ? ", from \(draft.componentsScored) of \(gradesCount(draft.componentCount, "component"))"
                        : ", but the weights don't add up to 100%"
                    Text("\(lead) \(Fmt.percent(percentage)) → \(grade.rawValue)\(tail)")
                        .accessibilityLabel("\(lead) \(Fmt.percent(percentage)), grade \(grade.rawValue)\(tail)")
                }
                if let recorded = draft.recorded {
                    Text("Recorded: \(recorded.rawValue) (\(draft.recordedStatus.label))")
                }
                if let unfit = draft.unfitGrade {
                    Text("The recorded \(unfit.rawValue) doesn't fit this course, which uses \(draft.inGPA ? "4.0 to 0.0" : "P or F"). Finishing clears it unless you choose a grade.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let ripple { RippleBanner(ripple: ripple).padding(.top, 4) }
        }
    }
}
