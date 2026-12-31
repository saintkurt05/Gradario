import SwiftUI

/// "Hell Week: 38% total weight across 3 tasks due in the next 5 days". Home puts it in a card, Tasks in a list row.
/// The caller asks `WeightBannerDismissal` first, so a hidden banner leaves no empty row behind.
struct WeightBanner: View {
    var cluster: WeightCluster
    var dismiss: () -> Void
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Two buttons side by side, so neither covers the other.
        HStack(alignment: .top, spacing: 8) {
            Button { router.openTasks(due: cluster.window) } label: {
                HStack(spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        // The shape differs as well as the colour, and the summary names the level.
                        Image(systemName: cluster.level == .hellWeek ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(cluster.level == .hellWeek ? Color.red : Color.orange)
                        Text(cluster.summary).monospacedDigit().multilineTextAlignment(.leading)
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel(cluster.summary)
            .accessibilityHint("Shows all tasks due in these days")
            Button { withAnimation(reduceMotion ? nil : .snappy) { dismiss() } } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Dismiss workload warning")
            .padding(.trailing, -12)
        }
        .buttonStyle(.plain)
    }
}

/// Remembers the dismissed warning for Home and Tasks together. It returns when the level rises or
/// another task joins. Finishing a task, or the days counting down, never brings it back.
struct WeightBannerDismissal: DynamicProperty {
    /// "level|task id,task id". Not part of backups.
    @AppStorage("home.weightBanner.dismissed") private var stored = ""

    func shows(_ cluster: WeightCluster) -> Bool {
        let parts = stored.split(separator: "|")
        guard parts.count == 2, let level = Int(parts[0]) else { return true }
        let known = Set(parts[1].split(separator: ",").map(String.init))
        return cluster.level.rawValue > level || !cluster.taskIDs.allSatisfy { known.contains($0.uuidString) }
    }

    func dismiss(_ cluster: WeightCluster) {
        stored = "\(cluster.level.rawValue)|\(cluster.taskIDs.map(\.uuidString).joined(separator: ","))"
    }
}
