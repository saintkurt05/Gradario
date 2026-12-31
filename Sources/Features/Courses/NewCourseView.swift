import SwiftData
import SwiftUI

struct NewCourseDraft: Equatable {
    var code = ""
    var units = "3"
    var inGPA = true

    /// What still blocks saving, or nil.
    var problem: String? {
        if CourseInput.trim(code).isEmpty { return "Enter a course code to save." }
        if CourseInput.units(units) == nil { return "Units must be a number from 0 to 30." }
        return nil
    }
}

/// Rows for a new course; also used inline in the class editor.
struct NewCourseFields: View {
    @Binding var draft: NewCourseDraft
    var body: some View {
        CourseTextRow(title: "Code", text: $draft.code, prompt: "Required")
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
        CourseTextRow(title: "Units", text: $draft.units, prompt: "0").keyboardType(.decimalPad)
        Toggle("In GPA", isOn: $draft.inGPA)
    }
}

/// Sheet: add a course to a term. Owns its NavigationStack; also used by the Grades tab.
struct NewCourseView: View {
    private let termID: PersistentIdentifier
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var terms: [Term]
    @State private var draft = NewCourseDraft()
    @State private var errorText: String?

    init(term: Term) { termID = term.persistentModelID }

    private var problem: String? {
        draft.problem ?? Course.duplicateMessage(draft.code, in: terms.first { $0.persistentModelID == termID })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NewCourseFields(draft: $draft)
                } footer: {
                    Text(problem ?? "Professor, links and grade weights can be added later in the course.")
                }
            }
            .courseEditor("Add course", saveLabel: "Add", canSave: problem == nil, hasChanges: draft != NewCourseDraft(), onSave: save)
            .courseErrorAlert($errorText)
        }
    }

    private func save() {
        do {
            guard let term = context.courseUILive(termID, as: Term.self) else { throw CourseUIMissing() }
            try TermService.addCourse(code: CourseInput.trim(draft.code), units: CourseInput.units(draft.units) ?? 3,
                                      inGPA: draft.inGPA, to: term, context: context)
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}
