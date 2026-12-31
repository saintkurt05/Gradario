import SwiftUI

struct HomeClassesSection: View {
    /// All slots of the active term.
    var slots: [ScheduleSlot]
    var now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    private var today: [ScheduleSlot] { slots(on: Calendar.current.component(.weekday, from: now)) }

    private func slots(on weekday: Int) -> [ScheduleSlot] {
        slots.filter { $0.weekday == weekday }.sorted { ($0.startMinutes, $0.endMinutes) < ($1.startMinutes, $1.endMinutes) }
    }

    var body: some View {
        let today = today
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Today's classes")
            Card(spacing: 8) {
                if today.isEmpty {
                    Text("No classes today").font(.body)
                    if let nextLine { Text(nextLine).font(.subheadline).foregroundStyle(.secondary) }
                } else {
                    ForEach(today) { slot in
                        row(slot)
                        if slot.id != today.last?.id { Divider() }
                    }
                }
            }
        }
    }

    /// "Next: Monday at 7:30 AM · CCPROG2"
    private var nextLine: String? {
        let weekday = Calendar.current.component(.weekday, from: now)
        for offset in 1...7 {
            let day = (weekday - 1 + offset) % 7 + 1
            guard let first = slots(on: day).first else { continue }
            let name = offset == 1 ? "tomorrow" : Fmt.weekdayFull(day)
            return ["Next: \(name) at \(Fmt.time(first.startMinutes))", first.course?.code].compactMap { $0 }.joined(separator: Wording.separator)
        }
        return nil
    }

    @ViewBuilder private func row(_ slot: ScheduleSlot) -> some View {
        if slot.isLive, let course = slot.course, course.isLive {
            NavigationLink(value: HomeCourseRoute(courseID: course.persistentModelID)) { rowContent(slot, course: course) }
                .buttonStyle(.plain)
        }
    }

    private func rowContent(_ slot: ScheduleSlot, course: Course) -> some View {
        let minute = Fmt.minutes(from: now)
        let isNow = slot.startMinutes <= minute && minute < slot.endMinutes
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(course.code).font(.headline)
                        if isNow { Pill("Now", symbol: "circle.fill", tint: .accentColor) }
                    }
                    Text(Fmt.timeRange(slot.startMinutes, slot.endMinutes))
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                    ClassModePill(mode: slot.mode)
                    if !slot.room.isEmpty { Text(slot.room).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
