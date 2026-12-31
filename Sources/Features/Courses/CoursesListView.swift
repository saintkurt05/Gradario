import SwiftData
import SwiftUI

/// The courses of one term. Rows push `CourseRoute`.
struct CoursesListView: View {
    var term: Term
    var onAdd: () -> Void

    private struct PendingDelete { var id: PersistentIdentifier; var code, message: String }
    @Environment(\.modelContext) private var context
    @Query private var allTerms: [Term]
    @State private var pendingDelete: PendingDelete?
    @State private var pendingMove: CourseMove?
    @State private var errorText: String?

    var body: some View {
        if term.isLive {
            let courses = term.sortedCourses.filter(\.isLive)
            let risks = term.courseRisks
            List {
                ForEach(courses) { course in
                    NavigationLink(value: CourseRoute(id: course.persistentModelID)) {
                        CourseListRow(course: course, isActiveTerm: term.status == .active, risk: risks[course.id]?.severity)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash") { askToDelete(course) }.tint(.red)
                    }
                    .contextMenu {
                        CourseMoveMenu(terms: allTerms, currentTermID: term.persistentModelID) { pendingMove = CourseMove(course, to: $0, in: allTerms) }
                        Button("Delete course", systemImage: "trash", role: .destructive) { askToDelete(course) }
                    }
                }
            }
            .overlay {
                if courses.isEmpty {
                    ContentUnavailableView {
                        Label("No courses in \(term.code)", systemImage: "books.vertical")
                    } description: {
                        Text("Add the courses you're taking this term.")
                    } actions: {
                        Button("Add course", action: onAdd)
                    }
                }
            }
            .confirmationDialog("Delete \(pendingDelete?.code ?? "course")?",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { item in
                Button("Delete course", role: .destructive) { delete(item.id) }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.message) }
            .courseMoveDialog($pendingMove, error: $errorText)
            .courseErrorAlert($errorText)
        }
    }

    private func askToDelete(_ course: Course) {
        pendingDelete = PendingDelete(id: course.persistentModelID, code: course.code,
                                      message: CourseDeletion.message(for: course, in: allTerms))
    }

    private func delete(_ id: PersistentIdentifier) {
        guard let course = context.courseUILive(id, as: Course.self) else { return }
        do { try TermService.deleteCourse(course, context: context) } catch { errorText = error.localizedDescription }
    }
}

enum CourseDeletion {
    static let message = "Its tasks stay in the term without a course. Its classes, grade weights, cutoffs and recorded grade are deleted. This can't be undone."

    /// Adds what deleting `course` does to the courses that depend on it.
    static func message(for course: Course, in terms: [Term]) -> String {
        withRipple(message, PrerequisiteRippleEngine.ripple(of: .drop, to: course, in: terms.filter(\.isLive)))
    }
    static func withRipple(_ message: String, _ ripple: CourseRipple?) -> String {
        [message, ripple?.message].compactMap { $0 }.joined(separator: "\n\n")
    }
}

/// A move waiting for confirmation. Holds text and identifiers only, never models.
struct CourseMove {
    var courseID, termID: PersistentIdentifier
    var courseCode, termCode, message: String
    init(_ course: Course, to term: Term, in terms: [Term]) {
        courseID = course.persistentModelID
        termID = term.persistentModelID
        courseCode = course.code
        termCode = term.code
        message = CourseDeletion.withRipple("Its tasks and classes move too.",
                                            PrerequisiteRippleEngine.ripple(of: .move(toTermID: term.id), to: course, in: terms.filter(\.isLive)))
    }
}

private struct CourseMoveDialog: ViewModifier {
    @Binding var move: CourseMove?
    @Binding var error: String?
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content.confirmationDialog("Move \(move?.courseCode ?? "course") to \(move?.termCode ?? "another term")?",
                                   isPresented: Binding(get: { move != nil }, set: { if !$0 { move = nil } }),
                                   titleVisibility: .visible, presenting: move) { move in
            Button("Move to \(move.termCode)") { perform(move) }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
    }

    private func perform(_ move: CourseMove) {
        do {
            guard let course = context.courseUILive(move.courseID, as: Course.self),
                  let term = context.courseUILive(move.termID, as: Term.self) else { throw CourseUIMissing() }
            if let duplicate = Course.duplicateMessage(course.code, in: term, except: move.courseID) {
                error = duplicate
                return
            }
            try TermService.moveCourse(course, to: term, context: context)
        } catch { self.error = error.localizedDescription }
    }
}

extension View {
    func courseMoveDialog(_ move: Binding<CourseMove?>, error: Binding<String?>) -> some View {
        modifier(CourseMoveDialog(move: move, error: error))
    }
}

/// "Move to another term" submenu.
struct CourseMoveMenu: View {
    var terms: [Term]
    var currentTermID: PersistentIdentifier?
    var onMove: (Term) -> Void
    var body: some View {
        Menu("Move to another term", systemImage: "arrow.right.square") {
            ForEach(terms.filter { $0.isLive && $0.persistentModelID != currentTermID }.sorted { $0.sortIndex < $1.sortIndex }) { term in
                Button(term.status == .active ? "\(term.code) (current)" : term.code) { onMove(term) }
            }
        }
    }
}

private struct CourseListRow: View {
    var course: Course
    var isActiveTerm: Bool
    var risk: HonorsRisk.Severity?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if course.isLive {
            let standing = CourseEngine.standing(for: course)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    // Marks drop below the code when they don't fit beside it, so the code stays whole.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { title }
                        VStack(alignment: .leading, spacing: 4) { title }
                    }
                    Text(details(standing)).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing(standing)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var title: some View {
        Text(course.code).font(.headline)
        if course.isLab { Pill("Lab") }
        if let risk { RiskDot(severity: risk) }
    }

    /// Finished and planned terms lead with the recorded grade; the active term leads with the live standing.
    @ViewBuilder private func trailing(_ standing: CourseStanding) -> some View {
        if !isActiveTerm, let grade = course.grade {
            value(grade.rawValue, caption: course.gradeStatus.label)
        } else if let percentage = standing.percentage {
            value(Fmt.percent(percentage), caption: standing.grade.map { "Grade \($0.rawValue)" })
        } else if isActiveTerm {
            Text("No scores yet").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func value(_ text: String, caption: String?) -> some View {
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
            Text(text).font(.body.weight(.semibold)).monospacedDigit()
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func details(_ standing: CourseStanding) -> String {
        var parts: [String] = []
        if !isActiveTerm { parts.append("\(Fmt.units(course.units)) \(course.units == 1 ? "unit" : "units")") }
        if course.openTaskCount > 0 { parts.append(CourseInput.plural(course.openTaskCount, "open task", "open tasks")) }
        if isActiveTerm || standing.weightStatus != .notSetUp { parts.append(standing.weightStatus.label) }
        return parts.joined(separator: Wording.separator)
    }
}
