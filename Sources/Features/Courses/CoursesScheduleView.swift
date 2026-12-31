import SwiftData
import SwiftUI

/// Root of the Courses & Schedule tab. Owns its NavigationStack.
struct CoursesScheduleView: View {
    private enum Mode: String, CaseIterable { case schedule = "Schedule", courses = "Courses" }
    private enum ActiveSheet: Identifiable {
        case newClass(SlotDraft), newCourse(Term)
        var id: String {
            switch self {
            case .newClass(let draft): "class-\(draft.id)"
            case .newCourse: "course"
            }
        }
    }

    @Environment(AppRouter.self) private var router
    @Query private var allTerms: [Term]
    /// An ID, never a Term: a backup restore replaces every object. Nil follows the active term.
    @State private var termID: UUID?
    @State private var mode = Mode.schedule
    @State private var path: [CourseRoute] = []
    @State private var sheet: ActiveSheet?

    private var terms: [Term] { allTerms.filter(\.isLive) }
    private var term: Term? { terms.first { $0.id == termID } ?? terms.first { $0.status == .active } }

    var body: some View {
        RestoreGated {
            NavigationStack(path: $path) {
                Group {
                    if let term {
                        switch mode {
                        case .schedule: ScheduleView(term: term)
                        case .courses: CoursesListView(term: term) { sheet = .newCourse(term) }
                        }
                    } else {
                        ContentUnavailableView("No term yet", systemImage: "calendar",
                                               description: Text("Add a term in the Grades tab to start."))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
                .safeAreaInset(edge: .top, spacing: 0) {
                    Picker("Show", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color(.systemGroupedBackground))
                }
                .navigationTitle(mode.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { TermSwitcher(terms: terms, selection: $termID) }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(mode == .schedule ? "Add class" : "Add course", systemImage: "plus", action: add)
                            .disabled(term == nil)
                    }
                }
                .navigationDestination(for: CourseRoute.self) { CourseDetailView(courseID: $0.id) }
            }
        }
        .onChange(of: router.scheduleRequest) {
            sheet = nil
            path = []
            termID = nil
            mode = .schedule
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .newClass(let draft): SlotEditorView(draft: draft)
            case .newCourse(let term): NewCourseView(term: term)
            }
        }
    }

    private func add() {
        guard let term else { return }
        sheet = mode == .schedule ? .newClass(SlotDraft(newIn: term)) : .newCourse(term)
    }
}

struct CourseRoute: Hashable { var id: PersistentIdentifier }
