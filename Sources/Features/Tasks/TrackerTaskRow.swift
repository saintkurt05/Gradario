import SwiftData
import SwiftUI

/// A task in a List or a Home card: circle to complete, the rest of the row to edit.
struct TrackerTaskRow: View {
    var task: TaskItem
    /// Passed in so the urgency updates at midnight.
    var now: Date
    var actions: TaskActionCenter
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A deleted task can be drawn once more while its row animates away.
        if task.isLive {
            HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: 4) {
                Button { toggle() } label: {
                    Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(task.isDone ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(task.isDone ? "Mark \(task.title) as not done" : "Mark \(task.title) as done")

                Button { actions.sheet = .edit(task) } label: {
                    details
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .accessibilityHint("Opens the task to edit")
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(task.isDone ? "Mark as not done" : "Mark as done",
                       systemImage: task.isDone ? "arrow.uturn.backward.circle" : "checkmark.circle") { toggle() }
                Button("Edit", systemImage: "pencil") { actions.sheet = .edit(task) }
                Button("Score", systemImage: "percent") { actions.sheet = .score(task) }
                Button("Delete", systemImage: "trash", role: .destructive) { actions.askToDelete(task) }
            }
        }
    }

    @ViewBuilder private var details: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                titles
                status
            }
        } else {
            HStack(spacing: 12) {
                titles.frame(maxWidth: .infinity, alignment: .leading)
                status.fixedSize()
            }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(task.title)
                .font(.body)
                .foregroundStyle(task.isDone ? .secondary : .primary)
            Text(secondLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .multilineTextAlignment(.leading)
    }

    /// Urgency while it is in an open list, the score once it is done.
    @ViewBuilder private var status: some View {
        if !task.isDone || actions.isLingering(task) {
            UrgencyPill(urgency: DueUrgency(task.dueDate, hasTime: task.hasDueTime, now: now))
        } else if let percentage = task.percentage {
            Text(Fmt.percent(percentage)).font(.body.weight(.medium)).monospacedDigit()
        } else {
            Text("No score yet").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var secondLine: String {
        var parts = [task.course?.code, task.type.rawValue]
        if task.isDone, !actions.isLingering(task) {
            if task.percentage != nil { parts.append("\(HomeTasksNumber.text(task.rawScore)) of \(HomeTasksNumber.text(task.totalScore))") }
        } else {
            parts.append(dueText)
            if let percentage = task.percentage { parts.append("Score \(Fmt.percent(percentage))") }
        }
        return parts.compactMap { $0 }.joined(separator: Wording.separator)
    }

    /// The pill already says "Today", so only the time is added then.
    private var dueText: String? {
        guard let due = task.dueDate else { return nil }
        let time = task.hasDueTime ? due.formatted(date: .omitted, time: .shortened) : nil
        if Calendar.current.isDate(due, inSameDayAs: now) { return time }
        return [Fmt.day(due), time].compactMap { $0 }.joined(separator: ", ")
    }

    private func toggle() { actions.toggleDone(task, context: context, animation: reduceMotion ? nil : .snappy) }
}
