import SwiftData
import SwiftUI

struct GradeCutoffsDraft: Equatable, Identifiable {
    struct Row: Equatable, Identifiable {
        var grade: Double
        var minimum: String
        var id: Double { grade }
        var label: String { String(format: "%.1f", grade) }
    }
    let id: PersistentIdentifier
    /// 4.0 → 1.0. 0.0 is always 0%.
    var rows: [Row]

    init(_ course: Course) {
        id = course.persistentModelID
        rows = CourseEngine.standardCutoffs.filter { $0.grade > 0 }.map { standard in
            let own = course.cutoffs.first { abs($0.grade - standard.grade) < 0.01 }
            return Row(grade: standard.grade, minimum: CourseInput.percentText(own?.minimum ?? standard.minimum))
        }
    }

    func problem(at index: Int) -> String? {
        guard let value = CourseInput.fraction(rows[index].minimum), value > 0, value <= 1 else {
            return "Enter a percentage above 0, up to 100."
        }
        if index > 0, let above = CourseInput.fraction(rows[index - 1].minimum), value >= above {
            return "Must be lower than \(rows[index - 1].label)'s \(Fmt.percent(above))."
        }
        return nil
    }
    var isValid: Bool { rows.indices.allSatisfy { problem(at: $0) == nil } }
}

/// Sheet: lowest percentage for each DLSU grade.
struct GradeCutoffsEditor: View {
    private let original: GradeCutoffsDraft
    @State private var draft: GradeCutoffsDraft
    @State private var errorText: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(draft: GradeCutoffsDraft) {
        original = draft
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(draft.rows.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(draft.rows[index].label) {
                                CoursePercentEntry(label: "Minimum for \(draft.rows[index].label)", text: $draft.rows[index].minimum)
                            }
                            if let problem = draft.problem(at: index) { CourseInlineNote(problem) }
                        }
                    }
                    LabeledContent("0.0", value: "0%")
                } header: {
                    Text("Lowest percentage for each grade")
                } footer: {
                    Text(draft.isValid ? "Anything below the 1.0 cutoff is a 0.0." : "Fix the marked grades to save.")
                }
            }
            .courseEditor("Grade cutoffs", canSave: draft.isValid, hasChanges: draft != original, onSave: save)
            .courseErrorAlert($errorText)
        }
    }

    private func save() {
        do {
            guard let course = context.courseUILive(draft.id, as: Course.self) else { throw CourseUIMissing() }
            try context.commit {
                let values = draft.rows.map { ($0.grade, CourseInput.fraction($0.minimum) ?? 0) } + [(0.0, 0.0)]
                let existing = course.cutoffs
                for (grade, minimum) in values {
                    if let cutoff = existing.first(where: { abs($0.grade - grade) < 0.01 }) {
                        cutoff.minimum = minimum
                    } else {
                        let cutoff = GradeCutoff(grade: grade, minimum: minimum)
                        context.insert(cutoff)
                        cutoff.course = course
                    }
                }
            }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}
