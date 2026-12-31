import SwiftData
import SwiftUI

/// The one course where a small gain in marks helps the CGPA most. Hidden for the day once dismissed.
/// The caller leaves it out when there is no suggestion.
struct HomeClosestJump: View {
    var jump: StudyJump
    var now: Date
    /// The last dismissed suggestion, as "course id|target grade|day". Not part of backups.
    @AppStorage("home.closestJump.dismissed") private var dismissed = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The course can die a moment before the parent's query notices.
        if jump.course.isLive, dismissed != key {
            Card {
                // Link and button sit side by side, so neither covers the other.
                HStack(alignment: .top, spacing: 8) {
                    NavigationLink(value: HomeCourseRoute(courseID: jump.course.persistentModelID, opensTarget: true)) { label }
                        .buttonStyle(.plain)
                        .accessibilityLabel(spokenText)
                        .accessibilityHint("Opens the grade target")
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) { dismissed = key }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss Closest Jump")
                    .padding(.trailing, -12)
                }
            }
        }
    }

    private var key: String { [jump.course.id.uuidString, jump.target.rawValue, Fmt.dayKey(now)].joined(separator: "|") }

    private var label: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Closest Jump").foregroundStyle(.secondary)
            if typeSize.isAccessibilitySize {
                ForEach(parts, id: \.self) { Text($0) }
            } else {
                // Non-breaking spaces keep each part whole, so a long line breaks between parts.
                Text(parts.map { $0.replacingOccurrences(of: " ", with: "\u{A0}") }.joined(separator: "\u{A0}· "))
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    /// "STT101A", "1.8% to 3.5", "+0.048 CGPA"
    private var parts: [String] {
        [jump.course.code, "\(isTiny ? "under 0.1" : points)% to \(jump.target.rawValue)", "+\(Fmt.gpa(jump.cgpaGain)) CGPA"]
    }

    private var spokenText: String {
        "Closest Jump: \(jump.course.code), \(isTiny ? "under 0.1" : points) percentage points to \(jump.target.rawValue). "
            + "Adds \(Fmt.gpa(jump.cgpaGain)) to your CGPA and \(Fmt.gpa(jump.termGPAGain)) to your term GPA."
    }

    /// The small allowance only absorbs floating-point noise.
    private var isTiny: Bool { jump.distance + 1e-9 < 0.001 }
    private var points: String { String(format: "%.1f", jump.distance * 100) }
}
