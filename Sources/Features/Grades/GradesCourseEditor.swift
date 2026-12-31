import SwiftData
import SwiftUI

/// Plain copy of the fields the Grades editor changes. Nothing reaches the model until Save.
struct GradesCourseDraft: Identifiable, Equatable {
    let id: UUID
    var code: String
    var unitsText: String
    var inGPA: Bool
    var grade: GradeValue?
    /// Only meaningful with a grade.
    var isFinal: Bool
    var termID: UUID?
    /// A recorded grade that can't be used with the course's In GPA setting. Shown as no grade.
    let unfitGrade: GradeValue?

    init(_ course: Course) {
        id = course.id
        code = course.code
        unitsText = Self.text(course.units)
        inGPA = course.inGPA
        let recorded = course.grade.flatMap { $0.fits(inGPA: course.inGPA) ? $0 : nil }
        grade = recorded
        unfitGrade = recorded == nil ? course.grade : nil
        // A new grade in a finished term is normally the official one.
        isFinal = recorded == nil ? course.term?.status == .archived : course.gradeStatus == .final
        termID = course.term?.id
    }

    var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }
    var units: Double? { Self.units(from: unitsText) }
    var isPlaceholder: Bool { trimmedCode.contains("..") || trimmedCode.uppercased().hasPrefix("SCELEC") }
    var gradeOptions: [GradeValue] { inGPA ? GradeValue.numeric : GradeValue.passFail }

    static func text(_ units: Double) -> String { units.formatted(.number.grouping(.never).precision(.fractionLength(0...2))) }
    static func units(from text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              value.isFinite, (0...30).contains(value) else { return nil }
        return value
    }
}

struct GradesCourseEditor: View {
    private enum Field { case code, units }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var courses: [Course]
    @Query(sort: [SortDescriptor(\Term.year), SortDescriptor(\Term.number)]) private var storedTerms: [Term]

    private let original: GradesCourseDraft
    @State private var draft: GradesCourseDraft
    /// The grade removed by switching In GPA, so switching back restores it.
    @State private var clearedGrade: GradeValue?
    @State private var retakeNote: String?
    @State private var isConfirmingDiscard = false
    @State private var isConfirmingFinal = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    init(original: GradesCourseDraft) {
        self.original = original
        _draft = State(initialValue: original)
    }

    private var course: Course? { courses.first { $0.isLive && $0.id == original.id } }
    private var terms: [Term] { storedTerms.filter(\.isLive) }
    private var hasChanges: Bool { draft != original }
    private var isValid: Bool { !draft.trimmedCode.isEmpty && draft.units != nil && duplicateMessage == nil }
    /// Same rule as adding a course: one course per code in a term. Only checked when the code or term changes.
    private var duplicateMessage: String? {
        guard draft.trimmedCode != original.trimmedCode || draft.termID != original.termID else { return nil }
        return Course.duplicateMessage(draft.trimmedCode, in: terms.first { $0.id == draft.termID }, except: course?.persistentModelID)
    }
    private var changesFinalGrade: Bool {
        original.grade != nil && original.isFinal && (draft.grade != original.grade || !draft.isFinal)
    }
    private var originalTermCode: String { terms.first { $0.id == original.termID }?.code ?? "the term" }
    private func ripple(_ change: PrerequisiteRippleEngine.Change) -> CourseRipple? {
        course.flatMap { PrerequisiteRippleEngine.ripple(of: change, to: $0, in: terms) }
    }
    /// Only for a change being made now, not for how the course already is.
    private var moveRipple: CourseRipple? {
        guard draft.termID != original.termID, let id = draft.termID else { return nil }
        return ripple(.move(toTermID: id))
    }
    private var failRipple: CourseRipple? {
        guard draft.grade?.isFailing == true, original.grade?.isFailing != true else { return nil }
        return ripple(.fail)
    }
    private var deleteMessage: String {
        ["Its grade, schedule and weights are deleted. Its tasks stay in \(originalTermCode) without a course.", ripple(.drop)?.message]
            .compactMap { $0 }.joined(separator: " ")
    }
    private var retakeTerms: [Term] {
        let from = terms.first { $0.id == original.termID }?.sortIndex ?? 0
        return terms.filter {
            $0.sortIndex > from && $0.status != .archived && Course.duplicateMessage(original.code, in: $0) == nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                gradeSection
                courseSection
                termSection
                retakeSection
                deleteSection
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit course")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(hasChanges)
        .onChange(of: draft.inGPA) { fitGradeToCourseType() }
        .onChange(of: course == nil) { _, isGone in if isGone { dismiss() } }
        .gradesErrorAlert(Wording.saveFailed, message: $errorMessage)
    }

    private var gradeSection: some View {
        Section {
            Picker("Grade", selection: $draft.grade) {
                Text("No grade").tag(GradeValue?.none)
                ForEach(draft.gradeOptions) { Text($0.rawValue).tag(Optional($0)) }
            }
            if draft.grade != nil {
                Picker("Status", selection: $draft.isFinal) {
                    Text(GradeStatus.provisional.label).tag(false)
                    Text(GradeStatus.final.label).tag(true)
                }
            }
            if let failRipple { RippleBanner(ripple: failRipple) }
        } footer: {
            if let clearedGrade {
                Text("The grade \(clearedGrade.rawValue) was cleared because \(draft.inGPA ? "GPA courses use 4.0 to 0.0" : "courses outside the GPA use P or F").")
            } else if let unfit = original.unfitGrade, draft.grade == nil {
                Text("The recorded \(unfit.rawValue) doesn't fit \(original.inGPA ? "a GPA course, which uses 4.0 to 0.0" : "a course outside the GPA, which uses P or F"). Choose the right grade.")
            } else if original.grade != nil && original.isFinal {
                Text("This grade is final. You'll be asked to confirm a change.")
            }
        }
    }

    private var courseSection: some View {
        Section {
            LabeledContent("Code") {
                TextField("Code", text: $draft.code)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .code)
            }
            LabeledContent("Units") {
                TextField("Units", text: $draft.unitsText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad)
                    .focused($focus, equals: .units)
            }
            Toggle("In GPA", isOn: $draft.inGPA)
        } footer: {
            if draft.trimmedCode.isEmpty {
                Text("Enter a course code.")
            } else if draft.units == nil {
                Text("Enter units from 0 to 30.")
            } else if let duplicateMessage {
                Text(duplicateMessage)
            } else if draft.isPlaceholder {
                Text("Rename once you pick the course.")
            }
        }
    }

    private var termSection: some View {
        Section {
            Picker("Term", selection: $draft.termID) {
                ForEach(terms) { Text($0.code).tag(Optional($0.id)) }
            }
            if let moveRipple { RippleBanner(ripple: moveRipple) }
        } footer: {
            if draft.termID != original.termID { Text("The course's tasks move with it.") }
        }
    }

    private var retakeSection: some View {
        Section {
            Menu("Add a retake") {
                ForEach(retakeTerms) { term in
                    Button(term.code) { addRetake(in: term) }
                }
            }
            .disabled(retakeTerms.isEmpty || hasChanges)
        } footer: {
            if let retakeNote {
                Text(retakeNote)
            } else if retakeTerms.isEmpty {
                Text("Add a later term without this course first.")
            } else if hasChanges {
                Text("Save your changes before adding a retake.")
            } else {
                Text("Adds an ungraded copy to the term you choose.")
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete course", role: .destructive) { isConfirmingDelete = true }
                .confirmationDialog("Delete \(original.code)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                    Button("Delete course", role: .destructive, action: delete)
                } message: {
                    Text(deleteMessage)
                }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { if hasChanges { isConfirmingDiscard = true } else { dismiss() } }
                .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                    Button("Discard changes", role: .destructive) { dismiss() }
                    Button("Keep editing", role: .cancel) {}
                }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
                focus = nil
                if changesFinalGrade { isConfirmingFinal = true } else { save() }
            }
            .disabled(!hasChanges || !isValid)
            .confirmationDialog("Change a final grade?", isPresented: $isConfirmingFinal, titleVisibility: .visible) {
                Button("Change grade", action: save)
            } message: {
                Text("\(original.code) goes from \(gradeText(original)) to \(gradeText(draft)).")
            }
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { focus = nil }
        }
    }

    private func gradeText(_ draft: GradesCourseDraft) -> String {
        guard let grade = draft.grade else { return "no grade" }
        return "\(grade.rawValue) (\((draft.isFinal ? GradeStatus.final : .provisional).label))"
    }

    private func fitGradeToCourseType() {
        if let grade = draft.grade, !grade.fits(inGPA: draft.inGPA) {
            clearedGrade = grade
            draft.grade = nil
        } else if draft.grade == nil, let cleared = clearedGrade, cleared.fits(inGPA: draft.inGPA) {
            draft.grade = cleared
            clearedGrade = nil
        } else {
            clearedGrade = nil
        }
    }

    private func save() {
        guard let course, let units = draft.units, isValid else { return }
        let before = GradesCourseSnapshot(course), oldCode = course.code, oldTerm = course.term
        course.code = draft.trimmedCode
        course.units = units
        TermService.setInGPA(draft.inGPA, for: course)
        course.grade = draft.grade
        course.gradeStatus = draft.grade == nil ? .none : (draft.isFinal ? .final : .provisional)
        do {
            if draft.termID != original.termID, let term = terms.first(where: { $0.id == draft.termID }) {
                try TermService.moveCourse(course, to: term, context: context)
            }
            // After the move, which saves by itself. Until the save below, a rollback still undoes every other course's links.
            if course.code != oldCode { CourseLinks.codeChanged(from: oldCode, to: course.code, in: courses) }
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            // The move may already be saved, so it needs undoing by hand.
            if let oldTerm, oldTerm.isLive, course.isLive { try? TermService.moveCourse(course, to: oldTerm, context: context) }
            before.restore()
            try? context.save()
            errorMessage = error.localizedDescription
        }
    }

    private func addRetake(in term: Term) {
        guard let course else { return }
        do {
            try TermService.addRetake(of: course, in: term, context: context)
            retakeNote = "Retake added to \(term.code). Both attempts count in the CGPA here. Check the handbook if your college replaces the old grade."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() {
        guard let course else { return dismiss() }
        do {
            try TermService.deleteCourse(course, context: context)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
