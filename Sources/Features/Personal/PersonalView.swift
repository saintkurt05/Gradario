import SwiftData
import SwiftUI

private enum PersonalSheet: Identifiable {
    case habitRule(HabitRule?, HabitKind)

    var id: String {
        switch self {
        case .habitRule(let item, let kind): "\(kind.rawValue)-\(item?.id.uuidString ?? "new")"
        }
    }
}

/// A delete waiting for confirmation. The text is captured so it never reads a deleted model.
private struct PersonalDeletion {
    var model: any PersistentModel
    var name: String
    var message: String

    init(_ item: HabitRule) {
        model = item
        name = item.text
        message = item.kind == .habit ? "Its check-in history is deleted too." : "This can't be undone."
    }
}

/// CONTRACT: present as a sheet from Home. Owns its NavigationStack.
struct PersonalView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \HabitRule.sortOrder) private var habitRules: [HabitRule]
    @AppStorage(SettingsKey.userName) private var userName = "Kurt"
    @State private var now = Date.now
    @State private var sheet: PersonalSheet?
    @State private var deletion: PersonalDeletion?
    @State private var problem: String?
    @State private var backupProblem: String?
    @State private var askingForSettings = false
    @Environment(\.openURL) private var openURL

    private var habits: [HabitRule] { habitRules.filter { $0.kind == .habit } }
    private var rules: [HabitRule] { habitRules.filter { $0.kind == .rule } }

    var body: some View {
        NavigationStack {
            Form {
                // This form stays under the restore screen, so its rows have to go meanwhile.
                if !RestoreGate.shared.isClosed {
                    checkInSection
                    rulesSection
                }
                RemindersSection(askingForSettings: $askingForSettings)
                Section("Name") {
                    TextField("Name", text: $userName, prompt: Text("Your name"))
                        .textContentType(.givenName)
                        .submitLabel(.done)
                }
                BackupSection(onRestored: { dismiss() }, problem: $backupProblem)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Personal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .homeTasksKeyboardDone()
            .homeTasksClock($now)
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .habitRule(let item, let kind):
                    HabitRuleEditor(item: item, kind: kind, nextOrder: (habitRules.map(\.sortOrder).max() ?? -1) + 1)
                }
            }
            .confirmationDialog("Delete “\(deletion?.name ?? "")”?",
                                isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                                titleVisibility: .visible, presenting: deletion) { target in
                Button("Delete", role: .destructive) { delete(target) }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.message) }
            .homeTasksAlert(Wording.saveFailed, message: $problem)
            .homeTasksAlert("Backup problem", message: $backupProblem)
            .alert("Notifications are off", isPresented: $askingForSettings) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("To get reminders, allow notifications for Gradario in Settings, then turn the reminder on again.")
            }
        }
    }

    // MARK: Daily check-in

    private var checkInSection: some View {
        Section("Daily check-in") {
            if habits.isEmpty {
                Text("No habits yet. Add one to tick it off each day.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(habits.filter(\.isLive)) { habit in
                let isChecked = habit.checkedDays.contains(Fmt.dayKey(now))
                Button { toggle(habit) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(isChecked ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(habit.text)
                            Text("\(daysChecked(habit)) of the last 7 days").font(.caption).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChecked ? .isSelected : [])
                .accessibilityHint(isChecked ? "Clears today's check" : "Checks it for today")
                .modifier(PersonalRowActions(edit: { sheet = .habitRule(habit, .habit) }, delete: { deletion = PersonalDeletion(habit) }))
            }
            .onMove { move(habits, from: $0, to: $1) }
            Button("Add habit", systemImage: "plus") { sheet = .habitRule(nil, .habit) }
        }
    }

    private func daysChecked(_ habit: HabitRule) -> Int {
        let days = Set(habit.checkedDays)
        return (0..<7).filter { offset in
            Calendar.current.date(byAdding: .day, value: -offset, to: now).map { days.contains(Fmt.dayKey($0)) } ?? false
        }.count
    }

    private func toggle(_ habit: HabitRule) {
        let key = Fmt.dayKey(now)
        if habit.checkedDays.contains(key) { habit.checkedDays.removeAll { $0 == key } } else { habit.checkedDays.append(key) }
        saveChanges()
    }

    // MARK: Rules

    private var rulesSection: some View {
        Section {
            if rules.isEmpty {
                Text("No rules yet. Write down one you want to keep.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(rules.filter(\.isLive)) { rule in
                Button { sheet = .habitRule(rule, .rule) } label: {
                    Text(rule.text)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the rule to edit")
                .modifier(PersonalRowActions(edit: { sheet = .habitRule(rule, .rule) }, delete: { deletion = PersonalDeletion(rule) }))
            }
            .onMove { move(rules, from: $0, to: $1) }
            Button("Add rule", systemImage: "plus") { sheet = .habitRule(nil, .rule) }
        } header: {
            Text("My rules")
        } footer: {
            if rules.count > 1 { Text("Touch and hold a rule, then drag to move it.") }
        }
    }

    // MARK: Changes

    private func move(_ items: [HabitRule], from source: IndexSet, to destination: Int) {
        var items = items
        items.move(fromOffsets: source, toOffset: destination)
        for (index, item) in items.enumerated() { item.sortOrder = index }
        saveChanges()
    }

    private func delete(_ target: PersonalDeletion) {
        context.delete(target.model)
        saveChanges()
    }

    private func saveChanges() {
        do { try context.homeTasksSave() } catch { problem = "Try again. \(error.localizedDescription)" }
    }
}

/// Edit and Delete as swipe actions and in the context menu.
private struct PersonalRowActions: ViewModifier {
    var edit: () -> Void
    var delete: () -> Void
    func body(content: Content) -> some View {
        content
            .swipeActions(allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", action: delete).tint(.red)
                Button("Edit", systemImage: "pencil", action: edit).tint(.gray)
            }
            .contextMenu {
                Button("Edit", systemImage: "pencil", action: edit)
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            }
    }
}
