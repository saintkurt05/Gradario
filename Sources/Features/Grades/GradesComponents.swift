import SwiftData
import SwiftUI

/// Screens pushed inside the Grades tab. They carry the saved ids because a backup restore replaces every object.
enum GradesRoute: Hashable {
    case plan
    case term(UUID)
    case course(UUID)
}

/// Leading and trailing content side by side, stacked at accessibility text sizes.
struct GradesAdaptiveRow<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                leading
                trailing.multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                leading
                Spacer(minLength: 0)
                trailing.multilineTextAlignment(.trailing)
            }
        }
    }
}

/// Two-line trailing value: right-aligned beside its row, left-aligned when the row is stacked.
struct GradesTrailingStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) { content }
    }
}

/// One term: code, units graded and Dean's List on the left, GPAs on the right. Upcoming terms are quieter.
struct GradesTermRow: View {
    var summary: TermSummary
    var severity: HonorsRisk.Severity?

    private var term: Term { summary.term }
    private var isUpcoming: Bool { term.status == .planned && summary.deansList == .noGrades }

    var body: some View {
        GradesAdaptiveRow {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { title }
                    VStack(alignment: .leading, spacing: 4) { title }
                }
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } trailing: {
            if summary.gpa != nil {
                GradesTrailingStack {
                    Text(Fmt.gpa(summary.gpa)).font(.headline).monospacedDigit()
                        .accessibilityLabel("Term GPA \(Fmt.gpa(summary.gpa))")
                    Text("CGPA \(Fmt.gpa(summary.cumulativeGPA))")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(term.code)
                .font(isUpcoming ? .body : .headline)
                .foregroundStyle(isUpcoming ? .secondary : .primary)
            if let severity { RiskDot(severity: severity) }
        }
        if term.status == .active { Pill("Current", tint: .accentColor) }
    }

    private var detail: String {
        if isUpcoming { return gradesCount(term.courses.count, "course") }
        let units = "\(gradesUnits(summary.gradedUnits)) graded"
        let honors = summary.deansList.label
        return honors.isEmpty ? units : units + Wording.separator + honors
    }
}

/// What threatens honors, and why.
struct GradesRiskRow: View {
    var risk: HonorsRisk

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            RiskDot(severity: risk.severity)
            VStack(alignment: .leading, spacing: 4) {
                Text(risk.title)
                Text(risk.message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}

/// Course Detail inside the Grades tab. Finds the course by its saved id, so it stays open through a restore.
struct GradesCourseDestination: View {
    var courseID: UUID
    @Query private var courses: [Course]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let id = courses.first { $0.isLive && $0.id == courseID }?.persistentModelID
        Group {
            if let id {
                CourseDetailView(courseID: id).id(id)
            } else {
                ContentUnavailableView("Course not found", systemImage: "book.closed", description: Text("Go back and choose another course."))
            }
        }
        .onChange(of: id == nil, initial: true) { _, isGone in if isGone { dismiss() } }
    }
}

/// Puts a course back after a failed save. `TermService` saves pending edits before it starts, so a
/// rollback alone can't undo edits made just before calling it.
struct GradesCourseSnapshot {
    private let course: Course
    private let code: String
    private let units: Double
    private let inGPA: Bool
    private let gradeRaw: String?
    private let gradeStatusRaw: String
    private let sortOrder: Int

    init(_ course: Course) {
        self.course = course
        code = course.code
        units = course.units
        inGPA = course.inGPA
        gradeRaw = course.gradeRaw
        gradeStatusRaw = course.gradeStatusRaw
        sortOrder = course.sortOrder
    }

    func restore() {
        guard course.isLive else { return }
        course.code = code
        course.units = units
        course.inGPA = inGPA
        course.gradeRaw = gradeRaw
        course.gradeStatusRaw = gradeStatusRaw
        course.sortOrder = sortOrder
    }
}

extension Term {
    /// Only an empty planned term can be deleted.
    var gradesCanDelete: Bool { status == .planned && courses.isEmpty && tasks.isEmpty }
}

/// "1 course", "2 courses"
func gradesCount(_ n: Int, _ noun: String, plural: String? = nil) -> String {
    "\(n) \(n == 1 ? noun : plural ?? noun + "s")"
}

/// "1 unit", "3 units"
func gradesUnits(_ units: Double) -> String { "\(Fmt.units(units)) \(units == 1 ? "unit" : "units")" }

extension View {
    /// Shows `message` in an alert until it is dismissed.
    func gradesErrorAlert(_ title: String, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(message.wrappedValue ?? "") Nothing was changed. Try again.")
        }
    }
}
