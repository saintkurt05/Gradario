import SwiftData
import SwiftUI

struct GradeWeightsDraft: Equatable, Identifiable {
    struct Row: Equatable, Identifiable {
        let id = UUID()
        var componentID: PersistentIdentifier?
        var taskCount = 0
        var name = ""
        var weight = ""
        var items = ""

        var isBlank: Bool { componentID == nil && [name, weight, items].allSatisfy { CourseInput.trim($0).isEmpty } }
        var problem: String? {
            if isBlank { return nil }
            if CourseInput.trim(name).isEmpty { return "Add a name." }
            guard let w = CourseInput.fraction(weight), w > 0, w <= 1 else { return "Enter a weight above 0, up to 100%." }
            if !CourseInput.trim(items).isEmpty, itemCount == nil { return "Items must be a whole number, or blank." }
            return nil
        }
        var itemCount: Int? { Int(CourseInput.trim(items)).flatMap { $0 > 0 ? $0 : nil } }
    }

    let id = UUID()
    let courseID: PersistentIdentifier
    var rows: [Row]

    init(_ course: Course) {
        courseID = course.persistentModelID
        rows = course.sortedComponents.map {
            Row(componentID: $0.persistentModelID, taskCount: $0.tasks.count, name: $0.name,
                weight: CourseInput.percentText($0.weight), items: $0.expectedItems.map(String.init) ?? "")
        }
        if rows.isEmpty { rows = [Row()] }
    }

    var total: Double { rows.compactMap { CourseInput.fraction($0.weight) }.reduce(0, +) }
    var isValid: Bool { rows.allSatisfy { $0.problem == nil } }
}

/// Sheet: the whole syllabus breakdown at once, with a live total that stays above the keyboard.
struct GradeWeightsEditor: View {
    private let original: GradeWeightsDraft
    @State private var draft: GradeWeightsDraft
    @State private var pendingDelete: GradeWeightsDraft.Row?
    @State private var errorText: String?
    @FocusState private var focusedName: UUID?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(draft: GradeWeightsDraft) {
        original = draft
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($draft.rows) { $row in rowEditor($row) }
                        .onDelete(perform: askToDelete)
                        .onMove { draft.rows.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("Items is how many quizzes, exercises or exams the syllabus promises. Leave it blank to split the weight across the ones you've added.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .safeAreaInset(edge: .bottom, spacing: 0) { totalBar }
            .courseEditor("Grade weights", canSave: draft.isValid, hasChanges: draft != original, onSave: save)
            .confirmationDialog("Delete \(pendingDelete?.name ?? "")?",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { row in
                Button("Delete", role: .destructive) { draft.rows.removeAll { $0.id == row.id } }
                Button("Cancel", role: .cancel) {}
            } message: { row in
                Text("Its \(CourseInput.plural(row.taskCount, "task stays", "tasks stay")) in the course, but won't count toward the grade until you give \(row.taskCount == 1 ? "it" : "them") another component.")
            }
            .courseErrorAlert($errorText)
        }
    }

    private func rowEditor(_ row: Binding<GradeWeightsDraft.Row>) -> some View {
        // Delete and move controls leave little width, so the two fields stack early.
        let layout = typeSize >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 16))
        let name = CourseInput.trim(row.wrappedValue.name)
        return VStack(alignment: .leading, spacing: 4) {
            TextField("Component name", text: row.name, prompt: Text("Name, e.g. Quizzes"), axis: .vertical)
                .font(.headline)
                .focused($focusedName, equals: row.wrappedValue.id)
                .frame(minHeight: 44)
            layout {
                HStack(spacing: 8) {
                    Text("Weight").foregroundStyle(.secondary).accessibilityHidden(true)
                    CoursePercentEntry(label: name.isEmpty ? "Weight" : "\(name) weight", text: row.weight)
                }
                HStack(spacing: 8) {
                    Text("Items").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Expected items", text: row.items, prompt: Text("Any"))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(minHeight: 44)
                        .accessibilityLabel(name.isEmpty ? "Expected items" : "\(name) expected items")
                }
            }
            .font(.subheadline)
            if let problem = row.wrappedValue.problem { CourseInlineNote(problem) }
        }
    }

    private var totalBar: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text("Total \(Fmt.percent(draft.total))").font(.headline).monospacedDigit()
                Group {
                    if !draft.isValid { Text("Finish the marked rows to save.") }
                    else if let gap = CourseInput.weightGap(draft.total) { Text("Setup needed: \(gap)") }
                    else { Label("100% set up", systemImage: "checkmark") }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Add component", systemImage: "plus", action: addRow)
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func addRow() {
        // Reuse a blank row instead of stacking empty ones.
        let row = draft.rows.first(where: \.isBlank) ?? {
            let new = GradeWeightsDraft.Row()
            draft.rows.append(new)
            return new
        }()
        Task { focusedName = row.id }
    }

    private func askToDelete(_ offsets: IndexSet) {
        guard let index = offsets.first else { return }
        if draft.rows[index].taskCount > 0 { pendingDelete = draft.rows[index] } else { draft.rows.remove(at: index) }
    }

    private func save() {
        do {
            guard let course = context.courseUILive(draft.courseID, as: Course.self) else { throw CourseUIMissing() }
            try context.commit {
                let rows = draft.rows.filter { !$0.isBlank }
                let existing = course.components
                let kept = Set(rows.compactMap(\.componentID))
                for component in existing where !kept.contains(component.persistentModelID) { context.delete(component) }
                for (index, row) in rows.enumerated() {
                    let name = CourseInput.trim(row.name), weight = CourseInput.fraction(row.weight) ?? 0
                    if let component = existing.first(where: { $0.persistentModelID == row.componentID }) {
                        component.name = name
                        component.weight = weight
                        component.expectedItems = row.itemCount
                        component.sortOrder = index
                    } else {
                        let component = GradeComponent(name: name, weight: weight, expectedItems: row.itemCount, sortOrder: index)
                        context.insert(component)
                        component.course = course
                    }
                }
            }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}
