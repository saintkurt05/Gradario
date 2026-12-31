import PhotosUI
import SwiftData
import SwiftUI

/// One term's GPA, Dean's List status and courses. Tap a course to edit it.
struct GradesTermDetailView: View {
    var termID: UUID

    private enum Sheet: Identifiable {
        case edit(GradesCourseDraft), add, simulate
        var id: String {
            switch self {
            case .edit(let draft): draft.id.uuidString
            case .add: "add"
            case .simulate: "simulate"
            }
        }
    }

    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Term.year), SortDescriptor(\Term.number)]) private var storedTerms: [Term]
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    @State private var isConfirmingReopen = false
    @State private var isConfirmingDelete = false
    @State private var reopenError: String?
    @State private var deleteError: String?

    private var terms: [Term] { storedTerms.filter(\.isLive) }
    private var receipt: GradesReceiptImporter { .shared(for: termID) }

    var body: some View {
        if let summary = GradeEngine.termSummaries(terms).first(where: { $0.id == termID }) {
            content(summary)
        } else {
            ContentUnavailableView("Term not found", systemImage: "calendar",
                                   description: Text("Go back and choose another term."))
        }
    }

    private func content(_ summary: TermSummary) -> some View {
        let term = summary.term
        let risks = FragilityAuditor.risks(in: term)
        let termRisks = risks.filter { $0.courseID == nil }
        let severities = risks.reduce(into: [UUID: HonorsRisk.Severity]()) { if let id = $1.courseID { $0[id] = $1.severity } }
        return List {
            if !termRisks.isEmpty {
                Section { ForEach(termRisks) { GradesRiskRow(risk: $0) } }
            }
            Section("Standing") {
                if summary.deansList == .noGrades {
                    Text("No grades yet").foregroundStyle(.secondary)
                } else {
                    fact("Term GPA", Fmt.gpa(summary.gpa))
                    fact("Cumulative GPA", Fmt.gpa(summary.cumulativeGPA))
                    fact("Units graded", Fmt.units(summary.gradedUnits))
                    VStack(alignment: .leading, spacing: 4) {
                        fact("Dean's List", summary.deansList.label)
                        // The underload note above already says it.
                        if case .notQualified(let reason, _) = summary.deansList,
                           reason != GradeEngine.underloadReason || !termRisks.contains(where: { $0.kind == .underload }) {
                            Text(reason).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if term.status == .active, !GradeBandSimulator.tracked(term).isEmpty {
                    Button("Simulate Term Release") { sheet = .simulate }
                }
            }
            Section("Courses") {
                let courses = term.sortedCourses.filter(\.isLive)
                if courses.isEmpty { Text("No courses in this term yet").foregroundStyle(.secondary) }
                ForEach(courses) { course in
                    Button { sheet = .edit(GradesCourseDraft(course)) } label: {
                        GradesCourseRow(course: course, severity: severities[course.id])
                    }
                        .tint(.primary)
                        .accessibilityHint("Edits this course")
                }
                Button("Add course", systemImage: "plus") { sheet = .add }
            }
            Section {
                GradesReceiptRow(image: term.officialReceiptImageData, isSaved: true, detail: term.gradesReceiptAdded,
                                 viewerCaption: term.gradesReceiptCaption, termCode: term.code, importer: receipt,
                                 onPick: { attachReceipt($0, replacing: term.officialReceiptAddedAt) },
                                 onRemove: removeReceipt)
            }
        }
        // An error has been seen by now. One that comes while this page is closed waits for the next visit.
        .onDisappear { if !receipt.isLoading { receipt.clearProblem() } }
        .navigationTitle(term.longName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if term.status == .archived || term.gradesCanDelete {
                Menu("More", systemImage: "ellipsis.circle") {
                    if term.status == .archived {
                        Button("Reopen this term", systemImage: "arrow.uturn.backward") { isConfirmingReopen = true }
                    } else {
                        Button("Delete term", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                    }
                }
            }
        }
        .confirmationDialog("Delete \(term.code)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete term", role: .destructive, action: delete)
        } message: {
            Text("It has no courses or tasks. You can add it again later.")
        }
        .confirmationDialog("Reopen \(term.code)?", isPresented: $isConfirmingReopen, titleVisibility: .visible) {
            Button("Reopen \(term.code)") { reopen() }
        } message: {
            Text(reopenMessage(term))
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .edit(let draft): GradesCourseEditor(original: draft)
            case .add: NewCourseView(term: term)
            case .simulate: GradesReleaseSimulator(termID: termID)
            }
        }
        .gradesErrorAlert("Couldn't reopen the term", message: $reopenError)
        .gradesErrorAlert("Couldn't delete the term", message: $deleteError)
    }

    private func fact(_ title: String, _ value: String) -> some View {
        GradesAdaptiveRow {
            Text(title)
        } trailing: {
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// A slow photo may arrive after this screen closed, so everything is looked up again by ID.
    private func attachReceipt(_ item: PhotosPickerItem, replacing previous: Date?) {
        let context = context, termID = termID, receipt = receipt
        receipt.load(item) { image in
            do {
                guard let term = try TermService.allTerms(context).first(where: { $0.id == termID }) else { return }
                // Only a restore can do this. Replacing was agreed to for the screenshot shown at the time.
                guard term.officialReceiptAddedAt == previous || term.officialReceiptImageData == nil else {
                    receipt.report("The saved screenshot changed while the new one was loading, so the new one wasn't saved. Choose it again to replace it.")
                    return
                }
                try TermService.setReceipt(image, for: term, context: context)
            } catch {
                receipt.report("Couldn't save the screenshot. \(error.localizedDescription) Nothing was changed. Try again.")
            }
        }
    }

    private func removeReceipt() {
        guard let term = terms.first(where: { $0.id == termID }) else { return }
        do {
            try TermService.setReceipt(nil, for: term, context: context)
            receipt.clearProblem()
        } catch {
            receipt.report("Couldn't remove the screenshot. \(error.localizedDescription) Nothing was changed. Try again.")
        }
    }

    private func reopenMessage(_ term: Term) -> String {
        guard let active = TermService.activeTerm(in: terms) else {
            return "It becomes your current term. Grades and tasks stay as they are."
        }
        return "It becomes your current term and \(active.code) goes back to \(active.finishedAt == nil ? "planned" : "finished"). Grades and tasks stay as they are."
    }

    private func reopen() {
        guard let term = terms.first(where: { $0.id == termID }) else { return }
        do { try TermService.reactivate(term, context: context) } catch { reopenError = error.localizedDescription }
    }

    private func delete() {
        guard let term = terms.first(where: { $0.id == termID }) else { return }
        do {
            try TermService.deleteEmptyTerm(term, context: context)
            dismiss()
        } catch {
            deleteError = error.localizedDescription
        }
    }
}

private struct GradesCourseRow: View {
    var course: Course
    var severity: HonorsRisk.Severity?

    var body: some View {
        GradesAdaptiveRow {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { title }
                    VStack(alignment: .leading, spacing: 4) { title }
                }
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } trailing: {
            if let grade = course.grade {
                GradesTrailingStack {
                    Text(grade.rawValue).font(.headline).monospacedDigit()
                    Text((grade.isFailing ? "Failing" + Wording.separator : "") + course.gradeStatus.label)
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("No grade").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(course.code)
            if let severity { RiskDot(severity: severity) }
        }
        if course.isLab { Pill("Lab") }
    }

    private var detail: String {
        var parts = [gradesUnits(course.units)]
        if !course.inGPA { parts.append("Not in GPA") }
        if course.isRetake { parts.append("Retake") }
        return parts.joined(separator: Wording.separator)
    }
}
