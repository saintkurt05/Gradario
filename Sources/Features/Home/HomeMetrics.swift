import SwiftUI

/// Open tasks and due soon side by side, CGPA below so its honors label never truncates.
struct HomeMetrics: View {
    var tasks: [TaskItem]
    var summary: StandingSummary
    var now: Date
    @Environment(AppRouter.self) private var router
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let urgencies = tasks.map { DueUrgency($0.dueDate, hasTime: $0.hasDueTime, now: now) }
        let overdue = urgencies.filter { $0 == .overdue }.count
        let pair = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        VStack(spacing: 12) {
            pair {
                metric("Open tasks", value: "\(tasks.count)", action: router.openCurrentTasks) { EmptyView() }
                metric("Due in 7 days", value: "\(urgencies.filter(\.isWithinWeek).count)", action: router.openCurrentTasks) {
                    if overdue > 0 { Pill("\(overdue) overdue", symbol: "exclamationmark.circle.fill", tint: .red) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            metric("CGPA", value: Fmt.gpa(summary.cgpa), hint: "Opens Grades", action: { router.tab = .grades }) {
                Pill(summary.isProvisional ? "\(summary.tierLabel)\(Wording.separator)Provisional" : summary.tierLabel,
                     tint: summary.failingCount > 0 ? .red : .secondary)
            }
        }
    }

    private func metric(_ title: String, value: String, hint: String = "Opens Tasks", action: @escaping () -> Void,
                        @ViewBuilder detail: () -> some View) -> some View {
        let number = Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        let detail = detail()
        return Button(action: action) {
            Card(spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { number; Spacer(minLength: 0); detail }
                        VStack(alignment: .leading, spacing: 4) { number; detail }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint)
    }
}
