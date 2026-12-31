import SwiftData
import SwiftUI

/// Rules for raw and total score, used by the editor and the quick score sheet.
enum TaskScoreInput {
    static func problem(raw: String, total: String) -> String? {
        let rawBlank = HomeTasksNumber.isBlank(raw), totalBlank = HomeTasksNumber.isBlank(total)
        if !rawBlank {
            guard let value = HomeTasksNumber.parse(raw) else { return "The raw score isn't a number." }
            if value < 0 { return "The raw score can't be below 0." }
        }
        if !totalBlank {
            guard let value = HomeTasksNumber.parse(total) else { return "The total score isn't a number." }
            if value <= 0 { return "The total score must be above 0." }
        }
        return !rawBlank && totalBlank ? "Add the total score too." : nil
    }
    static func percentage(raw: String, total: String) -> Double? {
        guard problem(raw: raw, total: total) == nil,
              let r = HomeTasksNumber.parse(raw), let t = HomeTasksNumber.parse(total) else { return nil }
        return r / t
    }
}

/// Grade component choices, shared by the editor and the quick score sheet.
struct TaskComponentPicker: View {
    var course: Course
    @Binding var selection: UUID?

    var body: some View {
        Picker("Grade component", selection: $selection) {
            Text("None").tag(UUID?.none)
            ForEach(course.sortedComponents) { component in
                Text("\(component.name) (\(Fmt.percent(component.weight)))").tag(Optional(component.id))
            }
        }
    }

    static func noWeightsMessage(_ course: Course) -> String {
        "\(course.code) has no grade weights yet. Add them on its course page to count this score."
    }
}

struct TaskScoreSheet: View {
    var task: TaskItem
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var raw: String
    @State private var total: String
    @State private var componentID: UUID?
    @State private var markDone = true
    @State private var problem: String?
    @FocusState private var rawFocused: Bool
    private let title: String
    private let wasOpen: Bool
    private let initialRaw: String
    private let initialTotal: String
    /// The task's course while the task has no grade component; nil when there is nothing to choose.
    private let course: Course?

    init(task: TaskItem) {
        self.task = task
        title = task.title
        wasOpen = !task.isDone
        initialRaw = HomeTasksNumber.text(task.rawScore)
        initialTotal = HomeTasksNumber.text(task.totalScore)
        course = task.component == nil ? task.course : nil
        _raw = State(initialValue: initialRaw)
        _total = State(initialValue: initialTotal)
    }

    private var inputProblem: String? { TaskScoreInput.problem(raw: raw, total: total) }
    private var percentage: Double? { TaskScoreInput.percentage(raw: raw, total: total) }
    private var hasChanges: Bool { raw != initialRaw || total != initialTotal || componentID != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HomeTasksNumberField(title: "Raw score", prompt: "None", text: $raw).focused($rawFocused)
                    HomeTasksNumberField(title: "Total score", prompt: "None", text: $total)
                    LabeledContent("Percentage") { Text(Fmt.percent(percentage)).monospacedDigit() }
                    if let inputProblem { HomeTasksFieldError(message: inputProblem) }
                    if let course, course.isLive, !course.components.isEmpty {
                        TaskComponentPicker(course: course, selection: $componentID)
                    }
                } header: {
                    Text(title)
                } footer: {
                    if let course, course.isLive {
                        if course.components.isEmpty {
                            Text(TaskComponentPicker.noWeightsMessage(course))
                        } else if percentage != nil, componentID == nil {
                            Text("Choose a grade component to count this score in \(course.code).")
                        }
                    }
                }
                if wasOpen, percentage != nil { Toggle("Mark as done", isOn: $markDone) }
            }
            .homeTasksEditorChrome("Score", hasChanges: hasChanges, canSave: inputProblem == nil && hasChanges, save: save)
            .homeTasksAlert(Wording.saveFailed, message: $problem)
            .onAppear { rawFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        task.rawScore = HomeTasksNumber.parse(raw)
        task.totalScore = HomeTasksNumber.parse(total)
        if let componentID, let component = course?.components.first(where: { $0.id == componentID }) {
            task.component = component
        }
        if wasOpen, markDone, percentage != nil {
            task.isDone = true
            task.completedAt = .now
        }
        do {
            try context.homeTasksSave()
            dismiss()
        } catch {
            problem = "Try again. \(error.localizedDescription)"
        }
    }
}
