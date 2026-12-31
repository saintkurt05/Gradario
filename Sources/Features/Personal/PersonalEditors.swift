import SwiftData
import SwiftUI

/// Text of a habit or a rule.
struct HabitRuleEditor: View {
    var item: HabitRule?
    var kind: HabitKind
    var nextOrder: Int
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var problem: String?
    @FocusState private var focused: Bool
    private let start: String

    init(item: HabitRule?, kind: HabitKind, nextOrder: Int) {
        self.item = item
        self.kind = kind
        self.nextOrder = nextOrder
        start = item?.text ?? ""
        _text = State(initialValue: start)
    }

    private var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var word: String { kind == .habit ? "habit" : "rule" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(word.capitalized, text: $text, prompt: Text("Write your \(word)"), axis: .vertical).focused($focused)
                } header: {
                    Text(word.capitalized)
                } footer: {
                    if cleanText.isEmpty { Text("Add some text to save the \(word).") }
                }
            }
            .homeTasksEditorChrome(item == nil ? "New \(word)" : "Edit \(word)", hasChanges: text != start,
                                   canSave: !cleanText.isEmpty && text != start, save: save)
            .homeTasksAlert(Wording.saveFailed, message: $problem)
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        if let item { item.text = cleanText } else {
            context.insert(HabitRule(kind: kind, text: cleanText, sortOrder: nextOrder))
        }
        do {
            try context.homeTasksSave()
            dismiss()
        } catch { problem = "Try again. \(error.localizedDescription)" }
    }
}
