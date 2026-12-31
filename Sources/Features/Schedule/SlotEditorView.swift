import SwiftData
import SwiftUI

/// Sheet: edit one class, or add a course's classes for several days at once.
struct SlotEditorView: View {
    @State private var original: SlotDraft
    @State private var draft: SlotDraft
    @State private var lastAdded: String?
    @State private var confirmsDelete = false
    @State private var errorText: String?
    @Query private var allCourses: [Course]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .subheadline) private var dayWidth = 44.0

    init(draft: SlotDraft) {
        _original = State(initialValue: draft)
        _draft = State(initialValue: draft)
    }

    private var courses: [Course] {
        allCourses.filter { $0.isLive && $0.term?.persistentModelID == draft.termID }
            .sorted { ($0.sortOrder, $0.code) < ($1.sortOrder, $1.code) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                Form {
                    if let lastAdded {
                        Section { Label(lastAdded, systemImage: "checkmark.circle").foregroundStyle(.secondary).id("added") }
                    }
                    courseSection
                    daySection
                    timeSection
                    Section {
                        CourseTextRow(title: "Professor", text: $draft.professor).textInputAutocapitalization(.words)
                        if !draft.isNew { CourseTextRow(title: "Notes", text: $draft.notes) }
                    }
                    actionSection
                }
                // "Save and add another" sits at the bottom; the next class starts at the top.
                .onChange(of: lastAdded) { _, added in if added != nil { scroll.scrollTo("added", anchor: .top) } }
            }
            .courseEditor(draft.isNew ? "Add class" : "Edit class", canSave: draft.problem == nil,
                          hasChanges: draft != original) { save(addAnother: false) }
            .courseErrorAlert($errorText)
        }
    }

    // MARK: Sections

    private var courseSection: some View {
        Section {
            Picker("Course", selection: Binding(get: { draft.choice }, set: choose)) {
                if draft.choice == .none { Text("Choose").tag(SlotDraft.CourseChoice.none) }
                ForEach(courses) { Text($0.code).tag(SlotDraft.CourseChoice.existing($0.persistentModelID)) }
                Divider()
                Text("New course…").tag(SlotDraft.CourseChoice.new)
            }
            if draft.choice == .new { NewCourseFields(draft: $draft.newCourse) }
        }
    }

    @ViewBuilder private var daySection: some View {
        if draft.isNew {
            Section("Days") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: dayWidth), spacing: 0)], spacing: 4) {
                    ForEach(ScheduleTime.week, id: \.self) { day in
                        ScheduleDayButton(weekday: day, isSelected: draft.days[day] != nil, label: Fmt.weekdayFull(day)) {
                            draft.toggle(day)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                .sensoryFeedback(.selection, trigger: draft.sortedDays)
            }
        }
        ForEach(draft.sortedDays, id: \.self) { day in
            Section(draft.isNew ? Fmt.weekdayFull(day) : "Day and place") {
                if !draft.isNew {
                    Picker("Day", selection: Binding(get: { day }, set: { new in
                        draft.days = [new: draft.days[day] ?? SlotDraft.Day(mode: .faceToFace)]
                    })) {
                        ForEach(ScheduleTime.week, id: \.self) { Text(Fmt.weekdayFull($0)).tag($0) }
                    }
                }
                placeRows(place(day), day: day)
            }
        }
    }

    @ViewBuilder private func placeRows(_ place: Binding<SlotDraft.Day>, day: Int) -> some View {
        Picker("\(Fmt.weekdayFull(day)) class is", selection: place.mode) {
            ForEach(ClassMode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        if place.wrappedValue.mode == .faceToFace || !place.wrappedValue.room.isEmpty {
            CourseTextRow(title: "Room", text: place.room)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
        }
    }

    private func place(_ day: Int) -> Binding<SlotDraft.Day> {
        Binding(get: { draft.days[day] ?? SlotDraft.Day(mode: .faceToFace) },
                set: { if draft.days[day] != nil { draft.days[day] = $0 } })
    }

    private var presetIndex: Int { ScheduleTime.presets.firstIndex { $0.start == draft.start && $0.end == draft.end } ?? -1 }

    private var timeSection: some View {
        Section {
            Picker("Class period", selection: Binding(get: { presetIndex }, set: { index in
                guard ScheduleTime.presets.indices.contains(index) else { return }
                (draft.start, draft.end) = ScheduleTime.presets[index]
            })) {
                if presetIndex == -1 { Text("Custom").tag(-1) }
                ForEach(ScheduleTime.presets.indices, id: \.self) { index in
                    Text(Fmt.timeRange(ScheduleTime.presets[index].start, ScheduleTime.presets[index].end)).tag(index)
                }
            }
            DatePicker("Starts", selection: Binding(get: { Fmt.date(minutes: draft.start) },
                                                    set: { draft.moveStart(to: Fmt.minutes(from: $0)) }),
                       displayedComponents: .hourAndMinute)
            DatePicker("Ends", selection: Binding(get: { Fmt.date(minutes: draft.end) },
                                                  set: { draft.end = Fmt.minutes(from: $0) }),
                       displayedComponents: .hourAndMinute)
            if draft.end <= draft.start { CourseInlineNote("The end time must be after the start time.") }
            ForEach(clashes, id: \.self) { CourseInlineNote($0) }
        } header: {
            Text("Time")
        } footer: {
            if draft.days.count > 1 { Text("Every day you picked uses this time.") }
        }
    }

    private var actionSection: some View {
        Section {
            if draft.isNew {
                Button("Save and add another") { save(addAnother: true) }.disabled(draft.problem != nil)
            } else {
                Button("Delete class", role: .destructive) { confirmsDelete = true }
                    .confirmationDialog("Delete this class?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                        Button("Delete class", role: .destructive, action: delete)
                        Button("Cancel", role: .cancel) {}
                    } message: { Text("Only this class time is removed. The course stays.") }
            }
        } footer: {
            if let problem = draft.problem { Text(problem) }
        }
    }

    // MARK: Logic

    private func instructor(of choice: SlotDraft.CourseChoice) -> String {
        guard case .existing(let id) = choice else { return "" }
        return courses.first { $0.persistentModelID == id }?.instructor ?? ""
    }

    /// Follows the course's professor unless a different name was typed.
    private func choose(_ choice: SlotDraft.CourseChoice) {
        if draft.professor.isEmpty || draft.professor == instructor(of: draft.choice) {
            draft.professor = instructor(of: choice)
        }
        draft.choice = choice
        lastAdded = nil
    }

    private func otherSlots(on day: Int) -> [ScheduleSlot] {
        courses.flatMap(\.slots).filter { $0.isLive && $0.weekday == day && $0.persistentModelID != draft.slotID }
    }

    private var clashes: [String] {
        guard draft.end > draft.start else { return [] }
        return draft.sortedDays.flatMap { day in
            otherSlots(on: day)
                .filter { ScheduleTime.overlaps(draft.start, draft.end, $0.startMinutes, $0.endMinutes) }
                .map { "Overlaps with \($0.course?.code ?? "another class") on \(Fmt.weekdayFull(day)), \(Fmt.timeRange($0.startMinutes, $0.endMinutes))." }
        }
    }

    private func resolveCourse() throws -> Course {
        if case .existing(let id) = draft.choice {
            guard let course = context.courseUILive(id, as: Course.self) else { throw CourseUIMissing() }
            return course
        }
        let code = CourseInput.trim(draft.newCourse.code)
        if let same = courses.first(where: { $0.code.caseInsensitiveCompare(code) == .orderedSame }) { return same }
        guard let term = context.courseUILive(draft.termID, as: Term.self) else { throw CourseUIMissing() }
        return try TermService.addCourse(code: code, units: CourseInput.units(draft.newCourse.units) ?? 3,
                                         inGPA: draft.newCourse.inGPA, to: term, context: context)
    }

    private func save(addAnother: Bool) {
        guard draft.problem == nil else { return }
        do {
            let course = try resolveCourse()
            // From here on it exists, so a retry must not create it again.
            draft.choice = .existing(course.persistentModelID)
            try context.commit { try write(to: course) }
            if addAnother { prepareNext(after: course) } else { dismiss() }
        } catch { errorText = error.localizedDescription }
    }

    private func write(to course: Course) throws {
        let typed = CourseInput.trim(draft.professor)
        if course.instructor.isEmpty { course.instructor = typed }
        // "" follows the course's professor, also when that changes later.
        let professor = typed == course.instructor ? "" : typed

        if let slotID = draft.slotID {
            guard let slot = context.courseUILive(slotID, as: ScheduleSlot.self), let day = draft.sortedDays.first,
                  let place = draft.days[day] else { throw CourseUIMissing() }
            slot.weekday = day
            slot.startMinutes = draft.start
            slot.endMinutes = draft.end
            slot.mode = place.mode
            slot.room = CourseInput.trim(place.room)
            slot.professor = professor
            slot.notes = CourseInput.trim(draft.notes)
            if slot.course?.persistentModelID != course.persistentModelID { slot.course = course }
        } else {
            for day in draft.sortedDays {
                guard let place = draft.days[day] else { continue }
                let slot = ScheduleSlot(weekday: day, startMinutes: draft.start, endMinutes: draft.end, mode: place.mode,
                                        room: CourseInput.trim(place.room), professor: professor)
                context.insert(slot)
                slot.course = course
            }
        }
    }

    /// Keeps the days and moves to the next free period, since the next class is usually right after.
    private func prepareNext(after course: Course) {
        let days = draft.sortedDays
        let message = "Added \(course.code) on \(days.map(Fmt.weekdayShort).joined(separator: ", "))"
        for day in days { draft.days[day]?.room = "" }
        let saved = (start: draft.start, end: draft.end)
        let taken = days.flatMap { otherSlots(on: $0).map { ($0.startMinutes, $0.endMinutes) } } + [saved]
        if let next = ScheduleTime.presets.first(where: { p in
            p.start >= saved.end && !taken.contains { ScheduleTime.overlaps(p.start, p.end, $0.0, $0.1) }
        }) { (draft.start, draft.end) = next }
        draft.choice = .none
        draft.newCourse = NewCourseDraft()
        draft.professor = ""
        original = draft
        lastAdded = message
        AccessibilityNotification.Announcement(message).post()
    }

    private func delete() {
        do {
            if let id = draft.slotID, let slot = context.courseUILive(id, as: ScheduleSlot.self) {
                try context.commit { context.delete(slot) }
            }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}
