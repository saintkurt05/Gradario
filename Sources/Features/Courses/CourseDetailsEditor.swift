import SwiftData
import SwiftUI

struct CourseDetailsDraft: Equatable, Identifiable {
    let id: PersistentIdentifier
    var code, units, instructor, section, rooms, email, consultationTime, syllabusURL, zoomURL: String
    var inGPA: Bool
    /// The recorded grade, to warn before switching In GPA clears it.
    let grade: GradeValue?

    init(_ c: Course) {
        id = c.persistentModelID
        code = c.code
        units = Fmt.units(c.units)
        instructor = c.instructor
        section = c.section
        rooms = c.rooms
        email = c.email
        consultationTime = c.consultationTime
        syllabusURL = c.syllabusURL
        zoomURL = c.zoomURL
        inGPA = c.inGPA
        grade = c.grade
    }

    var problem: String? {
        if CourseInput.trim(code).isEmpty { return "The course needs a code." }
        if CourseInput.units(units) == nil { return "Units must be a number from 0 to 30." }
        return nil
    }

    var gradeWarning: String? {
        guard let grade, !grade.fits(inGPA: inGPA) else { return nil }
        let reason = inGPA ? "courses in the GPA use 4.0 to 0.0" : "courses outside the GPA use P or F"
        return "Your \(grade.rawValue) will be cleared because \(reason)."
    }

    @MainActor func apply(to c: Course) {
        c.code = CourseInput.trim(code)
        // Fmt.units shows one decimal, so only write units the user really changed.
        if units != Fmt.units(c.units), let value = CourseInput.units(units) { c.units = value }
        if inGPA != c.inGPA { _ = TermService.setInGPA(inGPA, for: c) }
        let professor = CourseInput.trim(instructor)
        if professor != c.instructor {
            // "" means "the course's professor", so classes that named the old one follow the change.
            for slot in c.slots where slot.professor == c.instructor || slot.professor == professor { slot.professor = "" }
            c.instructor = professor
        }
        c.section = CourseInput.trim(section)
        c.rooms = CourseInput.trim(rooms)
        c.email = CourseInput.trim(email)
        c.consultationTime = CourseInput.trim(consultationTime)
        c.syllabusURL = CourseInput.trim(syllabusURL)
        c.zoomURL = CourseInput.trim(zoomURL)
    }
}

/// Sheet: edit everything about a course except its schedule, weights and cutoffs.
struct CourseDetailsEditor: View {
    private let original: CourseDetailsDraft
    @State private var draft: CourseDetailsDraft
    @State private var errorText: String?
    @Query private var courses: [Course]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(draft: CourseDetailsDraft) {
        original = draft
        _draft = State(initialValue: draft)
    }

    private var problem: String? {
        if let p = draft.problem { return p }
        guard CourseInput.trim(draft.code) != original.code else { return nil }
        let term = courses.first { $0.persistentModelID == draft.id && $0.isLive }?.term
        return Course.duplicateMessage(draft.code, in: term, except: draft.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CourseTextRow(title: "Code", text: $draft.code, prompt: "Required")
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    CourseTextRow(title: "Units", text: $draft.units, prompt: "0").keyboardType(.decimalPad)
                    Toggle("In GPA", isOn: $draft.inGPA)
                    if draft.inGPA != original.inGPA, let warning = draft.gradeWarning { CourseInlineNote(warning) }
                    if let problem { CourseInlineNote(problem) }
                }
                Section("Class") {
                    CourseTextRow(title: "Professor", text: $draft.instructor).textInputAutocapitalization(.words)
                    CourseTextRow(title: "Section", text: $draft.section)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    CourseTextRow(title: "Rooms", text: $draft.rooms).autocorrectionDisabled()
                }
                Section("Contact") {
                    CourseTextRow(title: "Email", text: $draft.email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !CourseInput.trim(draft.email).isEmpty, Fmt.mailURL(draft.email) == nil {
                        CourseInlineNote("This doesn't look like an email address, so it won't be tappable.")
                    }
                    CourseTextRow(title: "Consultation", text: $draft.consultationTime)
                }
                Section("Links") {
                    link("Syllabus", $draft.syllabusURL)
                    link("Zoom", $draft.zoomURL)
                }
            }
            .courseEditor("Edit details", canSave: problem == nil, hasChanges: draft != original, onSave: save)
            .courseErrorAlert($errorText)
        }
    }

    @ViewBuilder private func link(_ title: String, _ text: Binding<String>) -> some View {
        CourseTextRow(title: title, text: text)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        if !CourseInput.trim(text.wrappedValue).isEmpty, Fmt.webURL(text.wrappedValue) == nil {
            CourseInlineNote("This doesn't look like a web link, so it won't open.")
        }
    }

    private func save() {
        do {
            guard let course = context.courseUILive(draft.id, as: Course.self) else { throw CourseUIMissing() }
            let courses = try context.fetch(FetchDescriptor<Course>())
            try context.commit {
                draft.apply(to: course)
                CourseLinks.codeChanged(from: original.code, to: course.code, in: courses)
            }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}
