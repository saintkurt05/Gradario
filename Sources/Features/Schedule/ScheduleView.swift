import SwiftData
import SwiftUI

/// CONTRACT: embedded by CoursesScheduleView. No NavigationStack.
struct ScheduleView: View {
    var term: Term

    private struct PendingDelete { var id: PersistentIdentifier; var title: String }
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedDay = Self.defaultDay()
    /// Day the selection was last matched to, so coming back tomorrow shows tomorrow.
    @State private var openedOn = Fmt.dayKey()
    @State private var showsWeek = false
    @State private var editing: SlotDraft?
    @State private var pendingDelete: PendingDelete?
    @State private var errorText: String?

    private static func defaultDay() -> Int {
        let today = Calendar.current.component(.weekday, from: .now)
        return today == 1 ? 2 : today
    }

    var body: some View {
        if term.isLive {
            let slots = term.slots.filter { $0.isLive && $0.course != nil }
                .sorted { ($0.startMinutes, $0.endMinutes) < ($1.startMinutes, $1.endMinutes) }
            TimelineView(.everyMinute) { timeline in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // The clock runs this again without the check above.
                        if !term.isLive { EmptyView() }
                        else if slots.isEmpty { emptyTerm } else { schedule(slots.filter(\.isLive), now: timeline.date) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
            .background(Color(.systemGroupedBackground))
            .sensoryFeedback(.selection, trigger: selectedDay)
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, openedOn != Fmt.dayKey() else { return }
                openedOn = Fmt.dayKey()
                selectedDay = Self.defaultDay()
            }
            .onChange(of: router.scheduleRequest) {
                selectedDay = Self.defaultDay()
                showsWeek = false
                editing = nil
            }
            .sheet(item: $editing) { SlotEditorView(draft: $0) }
            .confirmationDialog("Delete \(pendingDelete?.title ?? "this class")?",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { item in
                Button("Delete class", role: .destructive) { delete(item.id) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("Only this class time is removed. The course stays.") }
            .courseErrorAlert($errorText)
        }
    }

    private var emptyTerm: some View {
        ContentUnavailableView {
            Label("No classes in \(term.code)", systemImage: "calendar")
        } description: {
            Text("Add a course's class days in one go.")
        } actions: {
            Button("Add class") { editing = SlotDraft(newIn: term) }
        }
        .padding(.top, 48)
    }

    // MARK: Day and week

    @ViewBuilder private func schedule(_ slots: [ScheduleSlot], now: Date) -> some View {
        let days = ScheduleTime.week.filter { day in day != 1 || slots.contains { $0.weekday == 1 } }
        let day = days.contains(selectedDay) ? selectedDay : 2
        let today = term.status == .active ? Calendar.current.component(.weekday, from: now) : nil
        if !showsWeek { dayStrip(days, selected: day, today: today, slots: slots) }
        SectionTitle(showsWeek ? "Whole week" : day == today ? "\(Fmt.weekdayFull(day)), today" : Fmt.weekdayFull(day)) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { showsWeek.toggle() }
            } label: {
                Text(showsWeek ? "Show day" : "Show week").font(.subheadline).frame(minHeight: 44).contentShape(.rect)
            }
        }
        if showsWeek {
            weekList(slots, days: days, today: today)
        } else {
            dayList(slots.filter { $0.weekday == day }, nowMinutes: day == today ? Fmt.minutes(from: now) : nil)
        }
    }

    @ViewBuilder private func dayStrip(_ days: [Int], selected: Int, today: Int?, slots: [ScheduleSlot]) -> some View {
        let strip = HStack(spacing: typeSize.isAccessibilitySize ? 16 : 0) {
            ForEach(days, id: \.self) { day in
                let count = slots.filter { $0.weekday == day }.count
                ScheduleDayButton(weekday: day, isSelected: day == selected, isToday: day == today, hasClasses: count > 0,
                                  label: [Fmt.weekdayFull(day), day == today ? "today" : nil,
                                          count == 0 ? "no classes" : CourseInput.plural(count, "class", "classes")]
                                      .compactMap { $0 }.joined(separator: ", ")) {
                    withAnimation(reduceMotion ? nil : .snappy) { selectedDay = day }
                }
            }
        }
        if typeSize.isAccessibilitySize {
            ScrollView(.horizontal, showsIndicators: false) { strip }
        } else {
            strip
        }
    }

    @ViewBuilder private func dayList(_ slots: [ScheduleSlot], nowMinutes: Int?) -> some View {
        if slots.isEmpty {
            Text("No classes").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 88)
        }
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(slots.enumerated()), id: \.element.persistentModelID) { index, slot in
                let previousEnd = slots[..<index].map(\.endMinutes).max()
                if let previousEnd, slot.startMinutes - previousEnd >= 30 {
                    Text("\(ScheduleTime.duration(slot.startMinutes - previousEnd)) free")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
                slotButton(slot) {
                    ScheduleSlotCard(slot: slot,
                                     isNow: nowMinutes.map { slot.startMinutes <= $0 && $0 < slot.endMinutes } ?? false,
                                     overlapsWith: clashes(of: slot, in: slots))
                }
                .contentShape(.contextMenuPreview, .rect(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .topTrailing) { slotMenu(slot).padding(.top, 6).padding(.trailing, 4) }
            }
        }
    }

    @ViewBuilder private func weekList(_ slots: [ScheduleSlot], days: [Int], today: Int?) -> some View {
        let free = days.filter { day in !slots.contains { $0.weekday == day } }
        ForEach(days.filter { !free.contains($0) }, id: \.self) { day in
            let daySlots = slots.filter { $0.weekday == day }
            Card(spacing: 0) {
                Text(day == today ? "\(Fmt.weekdayFull(day)), today" : Fmt.weekdayFull(day))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                ForEach(daySlots) { slot in
                    HStack(spacing: 8) {
                        slotButton(slot) {
                            ScheduleWeekRow(slot: slot, overlaps: !clashes(of: slot, in: daySlots).isEmpty)
                        }
                        slotMenu(slot).padding(.trailing, -12)
                    }
                }
            }
        }
        if !free.isEmpty {
            Text("No classes on \(free.map(Fmt.weekdayFull).formatted(.list(type: .or)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
    }

    /// Opens the course, like a class on Home. Editing is in the menu button and the context menu.
    private func slotButton<Label: View>(_ slot: ScheduleSlot, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: slot.course.map { CourseRoute(id: $0.persistentModelID) }, label: label)
            .buttonStyle(.plain)
            .accessibilityHint("Opens the course")
            .contextMenu { slotActions(slot) }
    }

    private func slotMenu(_ slot: ScheduleSlot) -> some View {
        Menu { slotActions(slot) } label: {
            Image(systemName: "ellipsis").foregroundStyle(Color.secondary).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Actions for \(slot.course?.code ?? "class"), \(Fmt.weekdayFull(slot.weekday))")
    }

    @ViewBuilder private func slotActions(_ slot: ScheduleSlot) -> some View {
        Button("Edit class", systemImage: "pencil") { editing = SlotDraft(slot) }
        Button("Delete class", systemImage: "trash", role: .destructive) {
            pendingDelete = PendingDelete(id: slot.persistentModelID,
                                          title: "\(slot.course?.code ?? "class") on \(Fmt.weekdayFull(slot.weekday))")
        }
    }

    // MARK: Logic

    private func clashes(of slot: ScheduleSlot, in daySlots: [ScheduleSlot]) -> [String] {
        daySlots.filter {
            $0.persistentModelID != slot.persistentModelID
                && ScheduleTime.overlaps(slot.startMinutes, slot.endMinutes, $0.startMinutes, $0.endMinutes)
        }
        .map { $0.course?.code ?? "another class" }
    }

    private func delete(_ id: PersistentIdentifier) {
        guard let slot = context.courseUILive(id, as: ScheduleSlot.self) else { return }
        do { try context.commit { context.delete(slot) } } catch { errorText = error.localizedDescription }
    }
}

private struct ScheduleSlotCard: View {
    var slot: ScheduleSlot
    var isNow: Bool
    var overlapsWith: [String]

    var body: some View {
        if slot.isLive {
            Card(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        time
                        Spacer(minLength: 8)
                        pills
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        time
                        pills
                    }
                }
                .padding(.trailing, 36) // room for the menu button
                Text(slot.course?.code ?? "Class").font(.title3.weight(.semibold))
                if !details.isEmpty { Text(details).font(.subheadline).foregroundStyle(.secondary) }
                if !slot.notes.isEmpty { Text(slot.notes).font(.subheadline).foregroundStyle(.secondary) }
                if !overlapsWith.isEmpty { CourseInlineNote("Overlaps with \(overlapsWith.formatted(.list(type: .and)))") }
            }
            .multilineTextAlignment(.leading)
        }
    }

    private var time: some View {
        Text(Fmt.timeRange(slot.startMinutes, slot.endMinutes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
    }
    private var pills: some View {
        HStack(spacing: 8) {
            if isNow { Pill("Now", symbol: "circle.fill", tint: .accentColor) }
            ClassModePill(mode: slot.mode)
        }
    }
    private var details: String {
        let section = slot.course?.section ?? ""
        return [slot.room, slot.effectiveProfessor, section.isEmpty ? "" : "Section \(section)"].filter { !$0.isEmpty }.joined(separator: Wording.separator)
    }
}

private struct ScheduleWeekRow: View {
    var slot: ScheduleSlot
    var overlaps: Bool

    var body: some View {
        if slot.isLive {
            VStack(alignment: .leading, spacing: 4) {
                Text(slot.course?.code ?? "Class")
                Text([Fmt.timeRange(slot.startMinutes, slot.endMinutes), slot.mode.shortLabel, slot.room]
                    .filter { !$0.isEmpty }.joined(separator: Wording.separator))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if overlaps { CourseInlineNote("Overlaps with another class") }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
    }
}
