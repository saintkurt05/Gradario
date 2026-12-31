import SwiftData
import SwiftUI

private struct TaskDraft: Equatable {
    var title = ""
    var courseID: UUID?
    var componentID: UUID?
    var type = TaskType.assignment
    var submission = SubmissionMode.canvas
    var hasDue = false
    var due = Calendar.current.startOfDay(for: .now)
    var hasTime = false
    var link = ""
    var notes = ""
    var raw = ""
    var total = ""
    var inCalendar = false

    init(task: TaskItem?, course: Course?) {
        // The sheet can be rebuilt once more while it closes after a delete.
        guard let task, task.isLive else {
            courseID = course?.id
            return
        }
        title = task.title
        courseID = task.course?.id
        componentID = task.component?.id
        type = task.type
        submission = task.submission
        hasDue = task.dueDate != nil
        due = task.dueDate ?? due
        hasTime = task.hasDueTime
        link = task.canvasLink
        notes = task.notes
        raw = HomeTasksNumber.text(task.rawScore)
        total = HomeTasksNumber.text(task.totalScore)
        inCalendar = task.calendarEventID != nil
    }

    var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var savedDue: Date? {
        guard hasDue else { return nil }
        return hasTime ? due : Calendar.current.startOfDay(for: due)
    }
}

/// CONTRACT: present as a sheet. Owns its NavigationStack. nil task = new task in `term` (and `course`).
struct TaskEditorView: View {
    var task: TaskItem?
    var term: Term?
    var course: Course?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Query private var terms: [Term]
    @State private var draft: TaskDraft
    @State private var original: TaskDraft
    @State private var isBusy = false
    @State private var eventWasDeleted = false
    @State private var pickedComponent = false
    @State private var askingToDelete = false
    @State private var saveProblem: String?
    @State private var calendarProblem: CalendarProblem?
    @FocusState private var titleFocused: Bool

    private struct CalendarProblem {
        var title: String
        var message: String
        var offersSettings: Bool
        /// The task itself is already saved or deleted, so the sheet closes after the alert.
        var closesEditor: Bool
    }

    init(task: TaskItem? = nil, term: Term? = nil, course: Course? = nil) {
        self.task = task
        self.term = term
        self.course = course
        let start = TaskDraft(task: task, course: course)
        _draft = State(initialValue: start)
        _original = State(initialValue: start)
    }

    // MARK: Derived values

    /// Nil once the task is deleted, so the closing sheet never reads it.
    private var liveTask: TaskItem? { task.flatMap { $0.isLive ? $0 : nil } }
    private var ownTerm: Term? { liveTask?.term ?? term ?? course?.term ?? terms.first { $0.status == .active } }
    private var courses: [Course] { ownTerm?.sortedCourses ?? [] }
    private var selectedCourse: Course? { courses.first { $0.id == draft.courseID } }
    private var selectedComponent: GradeComponent? { selectedCourse?.components.first { $0.id == draft.componentID } }
    private var scoreProblem: String? { TaskScoreInput.problem(raw: draft.raw, total: draft.total) }
    private var percentage: Double? { TaskScoreInput.percentage(raw: draft.raw, total: draft.total) }
    private var weightedScore: (earned: Double, possible: Double)? {
        guard let percentage, let component = selectedComponent else { return nil }
        let isNew = liveTask?.component?.id != component.id
        let weight = CourseEngine.itemWeight(for: component, includingNewItem: isNew)
        return (percentage * weight, weight)
    }
    private var canSave: Bool { !draft.cleanTitle.isEmpty && scoreProblem == nil && (task == nil || draft != original) }

    // MARK: Body

    var body: some View {
        NavigationStack {
            Form {
                titleSection
                courseSection
                dueSection
                scoreSection
                linkSection
                Section("Notes") {
                    TextField("Notes", text: $draft.notes, prompt: Text("Optional"), axis: .vertical).lineLimit(3...)
                }
                if task != nil { deleteSection }
            }
            .homeTasksEditorChrome(task == nil ? "New task" : "Edit task", hasChanges: draft != original,
                                   canSave: canSave, isBusy: isBusy, save: save)
            .homeTasksAlert(Wording.saveFailed, message: $saveProblem)
            .alert(calendarProblem?.title ?? "Calendar",
                   isPresented: Binding(get: { calendarProblem != nil }, set: { if !$0 { calendarProblem = nil } }),
                   presenting: calendarProblem) { problem in
                if problem.offersSettings {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        if problem.closesEditor { dismiss() }
                    }
                }
                Button("OK", role: .cancel) { if problem.closesEditor { dismiss() } }
            } message: { Text($0.message) }
            .onAppear {
                if task == nil { titleFocused = true }
                checkCalendarEvent()
            }
        }
    }

    private var titleSection: some View {
        Section {
            TextField("Title", text: $draft.title, prompt: Text("What is due?"), axis: .vertical)
                .focused($titleFocused)
        } header: {
            Text("Title")
        } footer: {
            if draft.cleanTitle.isEmpty { Text("Add a title to save the task.") }
        }
    }

    private var courseSection: some View {
        Section {
            Picker("Course", selection: Binding(get: { selectedCourse?.id }, set: { newValue in
                guard newValue != draft.courseID else { return }
                draft.courseID = newValue
                draft.componentID = nil
                suggestComponent()
            })) {
                Text("None").tag(UUID?.none)
                ForEach(courses) { Text($0.code).tag(Optional($0.id)) }
            }
            Picker("Type", selection: Binding(get: { draft.type }, set: { newValue in
                draft.type = newValue
                suggestComponent()
            })) {
                ForEach(TaskType.allCases) { Text($0.rawValue).tag($0) }
            }
            if let course = selectedCourse, !course.components.isEmpty {
                TaskComponentPicker(course: course, selection: Binding(get: { selectedComponent?.id }, set: { newValue in
                    pickedComponent = true
                    draft.componentID = newValue
                }))
            }
            Picker("Submission", selection: $draft.submission) {
                ForEach(SubmissionMode.allCases) { Text($0.rawValue).tag($0) }
            }
        } footer: {
            if let course = selectedCourse, course.components.isEmpty {
                Text(TaskComponentPicker.noWeightsMessage(course))
            }
        }
    }

    private var dueSection: some View {
        Section {
            Toggle("Due date", isOn: $draft.hasDue.animation())
            if draft.hasDue {
                DatePicker("Date", selection: $draft.due, displayedComponents: .date)
                Toggle("Set a time", isOn: Binding(get: { draft.hasTime }, set: { isOn in
                    // Most online deadlines are at the end of the day.
                    if isOn { draft.due = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: draft.due) ?? draft.due }
                    draft.hasTime = isOn
                }).animation())
                if draft.hasTime {
                    DatePicker("Time", selection: $draft.due, displayedComponents: .hourAndMinute)
                }
                Toggle("Add to iOS Calendar", isOn: Binding(get: { draft.inCalendar }, set: setInCalendar))
            }
        } footer: {
            if draft.hasDue, eventWasDeleted, !draft.inCalendar {
                Text("The event was deleted in the Calendar app. Turn this on to add it again.")
            } else if !draft.hasDue, original.inCalendar {
                Text("Without a due date, the calendar event is removed when you save.")
            }
        }
    }

    private var scoreSection: some View {
        Section {
            HomeTasksNumberField(title: "Raw score", prompt: "None", text: $draft.raw)
            HomeTasksNumberField(title: "Total score", prompt: "None", text: $draft.total)
            if let scoreProblem { HomeTasksFieldError(message: scoreProblem) }
            if let percentage {
                LabeledContent("Percentage") { Text(Fmt.percent(percentage)).monospacedDigit() }
                if let weightedScore {
                    LabeledContent("Weighted score") {
                        Text("\(Fmt.percent(weightedScore.earned)) of \(Fmt.percent(weightedScore.possible))").monospacedDigit()
                    }
                }
            }
        } header: {
            Text("Score")
        } footer: {
            if percentage != nil, let course = selectedCourse, !course.components.isEmpty, selectedComponent == nil {
                Text("Choose a grade component to count this score in \(course.code).")
            }
        }
    }

    private var linkSection: some View {
        Section("Canvas link") {
            TextField("Canvas link", text: $draft.link, prompt: Text("Paste a link"))
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if let url = Fmt.webURL(draft.link) {
                Button("Open link", systemImage: "arrow.up.right.square") { openURL(url) }
            } else if !draft.link.trimmingCharacters(in: .whitespaces).isEmpty {
                HomeTasksFieldError(message: "This isn't a web link, so it can't be opened.")
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete task", role: .destructive) { askingToDelete = true }
                .frame(maxWidth: .infinity)
                .confirmationDialog("Delete this task?", isPresented: $askingToDelete, titleVisibility: .visible) {
                    Button("Delete task", role: .destructive, action: delete)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(TaskDeletionText.message(title: original.title,
                                                  hasScore: TaskScoreInput.percentage(raw: original.raw, total: original.total) != nil,
                                                  hasEvent: original.inCalendar))
                }
        }
    }

    // MARK: Actions

    /// New tasks only: picks the one component that matches the type, until the user chooses one.
    private func suggestComponent() {
        guard task == nil, !pickedComponent else { return }
        let names: (has: String, not: String?)? = switch draft.type {
        case .quiz, .longQuiz: ("quiz", nil)
        case .project: ("project", nil)
        case .midterm: ("exam", "final")
        case .finalExam: ("exam", "midterm")
        case .assignment, .other: nil
        }
        let matches = names.map { names in
            (selectedCourse?.components ?? []).filter { component in
                component.name.localizedCaseInsensitiveContains(names.has)
                    && !(names.not.map { component.name.localizedCaseInsensitiveContains($0) } ?? false)
            }
        } ?? []
        draft.componentID = matches.count == 1 ? matches[0].id : nil
    }

    /// If the user deleted the event in Calendar, show the switch as off instead of bringing it back.
    private func checkCalendarEvent() {
        guard !eventWasDeleted, let id = liveTask?.calendarEventID, CalendarSync.isMissing(eventID: id) else { return }
        eventWasDeleted = true
        draft.inCalendar = false
        original.inCalendar = false
    }

    /// Asks for access when the switch is turned on, so a refusal is explained right there.
    private func setInCalendar(_ isOn: Bool) {
        draft.inCalendar = isOn
        guard isOn else { return }
        Task {
            do { try await CalendarSync.requestAccess() } catch {
                draft.inCalendar = false
                calendarProblem = CalendarProblem(
                    title: "Calendar access is off",
                    message: "To add due dates to your calendar, allow full calendar access in Settings. Save this task first, because iOS may restart the app when you change it.",
                    offersSettings: true, closesEditor: false)
            }
        }
    }

    private func save() {
        guard canSave else { return }
        isBusy = true
        let item: TaskItem
        if let task { item = task } else {
            item = TaskItem(title: draft.cleanTitle)
            context.insert(item)
        }
        if item.term == nil { item.term = ownTerm }
        item.title = draft.cleanTitle
        item.course = selectedCourse
        item.component = selectedComponent
        item.type = draft.type
        item.submission = draft.submission
        item.dueDate = draft.savedDue
        item.hasDueTime = draft.hasDue && draft.hasTime
        item.canvasLink = draft.link.trimmingCharacters(in: .whitespacesAndNewlines)
        item.notes = draft.notes
        item.rawScore = HomeTasksNumber.parse(draft.raw)
        item.totalScore = HomeTasksNumber.parse(draft.total)
        do { try context.homeTasksSave() } catch {
            isBusy = false
            saveProblem = "The task wasn't saved. Try again. \(error.localizedDescription)"
            return
        }
        // The task is safe from here on, whatever the calendar does.
        Task {
            do {
                try await updateCalendar(for: item)
                dismiss()
            } catch {
                calendarProblem = CalendarProblem(
                    title: "Task saved, calendar not updated", message: error.localizedDescription,
                    offersSettings: error as? CalendarSyncError == .accessOff, closesEditor: true)
            }
        }
    }

    private func updateCalendar(for item: TaskItem) async throws {
        let eventID = item.calendarEventID
        if draft.inCalendar, let due = item.dueDate {
            let changed = draft.title != original.title || draft.savedDue != original.savedDue || draft.hasTime != original.hasTime
                || draft.courseID != original.courseID || draft.link != original.link
            guard eventID == nil || changed || !original.inCalendar else { return }
            let title = [item.course?.code, item.title].compactMap { $0 }.joined(separator: ": ")
            let details = CalendarSync.Details(title: title, due: due, hasTime: item.hasDueTime, url: Fmt.webURL(item.canvasLink))
            let newID = try await CalendarSync.save(details, eventID: eventID)
            guard newID != eventID else { return }
            item.calendarEventID = newID
            try context.homeTasksSave()
        } else if let eventID {
            try await CalendarSync.remove(eventID: eventID)
            item.calendarEventID = nil
            try context.homeTasksSave()
        }
    }

    private func delete() {
        guard let task = liveTask else { return }
        isBusy = true
        let eventID = task.calendarEventID
        context.delete(task)
        do { try context.homeTasksSave() } catch {
            isBusy = false
            saveProblem = "The task wasn't deleted. Try again. \(error.localizedDescription)"
            return
        }
        Task {
            if let eventID, let message = await TaskActionCenter.removeEvent(eventID) {
                calendarProblem = CalendarProblem(title: "Event not removed", message: message, offersSettings: false, closesEditor: true)
            } else {
                dismiss()
            }
        }
    }
}
