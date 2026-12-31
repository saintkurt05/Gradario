import SwiftUI

/// "What do I need on the final?" One line when collapsed; every grade and the points behind it when expanded.
struct CourseTargetSection: View {
    static let rowID = "course-target"

    var target: ReverseTarget
    /// Owned by the screen, so scrolling the row away doesn't reset it.
    @Binding var isExpanded: Bool
    var editWeights: () -> Void

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(target.brackets) { row($0) }
                if target.hasScores { points }
                if !target.needsItemCount { finishedHint }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.title)
                    Text(summary.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .accessibilityElement(children: .combine)
            }
            .id(Self.rowID)
            // The headline asks for this, so it stays visible when collapsed.
            if target.needsItemCount { itemsButton }
        } header: {
            CourseSectionHeader(title: "Grade target")
        } footer: {
            // Left out when the summary says the same, or when more items could still change what's locked.
            if isExpanded, !target.isFinalized, target.assumedFinished.isEmpty, target.brackets.first?.requirement != .locked,
               target.brackets.contains(where: { $0.requirement == .locked }) {
                Text("Locked grades are yours even with zeros from here on.")
            }
        }
    }

    // MARK: Summary

    private var summary: (title: String, detail: String) {
        if !target.hasScores { return ("Cutoffs for this course", "After your first score, this shows what you need.") }
        if target.needsItemCount {
            return ("Set how many items to expect", "This counts \(finishedNames) as finished. More scores would change what you can reach.")
        }
        if target.isFinalized { return ("Settled", "Everything is scored.") }

        guard let goal = target.goal else {
            return ("Passing is out of reach", "Full marks on what's left would still fall short.")
        }
        guard case .needed(let average) = goal.requirement else {
            let isTop = goal == target.brackets.first
            return ("\(name(goal)) is locked in",
                    isTop ? "You keep it even with zeros from here on." : "Higher grades are out of reach.")
        }
        let purpose = goal.grade == .pass ? "to pass" : target.next == nil ? "to keep a \(name(goal))" : "for a \(name(goal))"
        let work = "Average on the remaining \(Fmt.percent(target.remainingWeight))" + (target.onlyRemaining.map { ": \($0)" } ?? "")
        // Names the assumption behind the number while the full hint is hidden.
        let isAssuming = !isExpanded && !target.assumedFinished.isEmpty
        return ("Need \(Fmt.exactPercent(average)) \(purpose)", isAssuming ? "\(work). Counts \(finishedNames) as finished." : work)
    }

    private var finishedNames: String { target.assumedFinished.formatted(.list(type: .and)) }

    private func name(_ bracket: ReverseTarget.Bracket) -> String {
        bracket.grade == .pass ? "Pass" : bracket.grade.rawValue
    }

    // MARK: Rows

    private func row(_ bracket: ReverseTarget.Bracket) -> some View {
        LabeledContent {
            if target.hasScores {
                switch bracket.requirement {
                case .locked:
                    // Not a Label: inside LabeledContent in a List it makes the row twice as tall and cuts its divider short.
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill").imageScale(.small).accessibilityHidden(true)
                        Text("Locked")
                    }
                    .foregroundStyle(Color.primary)
                case .needed(let average): Text("Need \(Fmt.exactPercent(average))").foregroundStyle(Color.primary)
                case .impossible: Text("Impossible")
                }
            }
        } label: {
            Text(name(bracket))
            Text(CourseInput.cutoffText(bracket.cutoff))
        }
        .monospacedDigit()
    }

    @ViewBuilder private var points: some View {
        // Once everything is scored, the points earned and the highest possible are the percentage in Standing.
        if !target.isFinalized { LabeledContent("Points earned", value: ofCourse(target.bankedPoints)).monospacedDigit() }
        LabeledContent("Points lost", value: ofCourse(target.pointsLost)).monospacedDigit()
        if !target.isFinalized { LabeledContent("Highest possible", value: Fmt.exactPercent(target.maxPossible)).monospacedDigit() }
    }

    private func ofCourse(_ share: Double) -> String { "\(Fmt.exactPercent(share)) of the course" }

    @ViewBuilder private var finishedHint: some View {
        if !target.assumedFinished.isEmpty {
            Text("This counts \(finishedNames) as finished. If more scores are coming, set how many items to expect.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            itemsButton
        }
    }

    private var itemsButton: some View { Button("Set number of items", action: editWeights) }
}
