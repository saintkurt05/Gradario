import SwiftData
import SwiftUI

/// CONTRACT: push inside a NavigationStack.
/// Keeps only the course's identifier, so it can pop safely when the course is deleted or replaced by a restore.
struct CourseDetailView: View {
    private let courseID: PersistentIdentifier
    /// True when Home links here: the grade target opens expanded and in view.
    private let opensTarget: Bool
    @Query private var courses: [Course]
    @Environment(\.dismiss) private var dismiss
    @State private var openedInTerm: PersistentIdentifier?

    init(course: Course) { self.init(courseID: course.persistentModelID) }
    init(courseID: PersistentIdentifier, opensTarget: Bool = false) {
        self.courseID = courseID
        self.opensTarget = opensTarget
    }

    private var course: Course? { courses.first { $0.persistentModelID == courseID && $0.isLive } }

    var body: some View {
        Group {
            if let course {
                CourseDetailContent(course: course, allCourses: courses, opensTarget: opensTarget)
            } else {
                ContentUnavailableView("Course not found", systemImage: "book.closed",
                                       description: Text("It was deleted or replaced. Go back to see your courses."))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: course == nil, initial: true) { _, isGone in if isGone { dismiss() } }
        .onChange(of: course?.term?.persistentModelID, initial: true) { _, term in
            if openedInTerm == nil { openedInTerm = term } else if course != nil, term != openedInTerm { dismiss() }
        }
    }
}

private struct CourseDetailContent: View {
    var course: Course
    var allCourses: [Course]

    /// Editors get value drafts, never models, so a delete can't leave a sheet reading a dead object.
    private enum ActiveSheet: Identifiable {
        case details(CourseDetailsDraft), weights(GradeWeightsDraft), cutoffs(GradeCutoffsDraft)
        case links(CourseLinksDraft), slot(SlotDraft)
        var id: String {
            switch self {
            case .details: "details"
            case .weights: "weights"
            case .cutoffs: "cutoffs"
            case .links: "links"
            case .slot(let draft): "slot-\(draft.id)"
            }
        }
    }

    @Environment(\.modelContext) private var context
    @Query private var allTerms: [Term]
    @State private var sheet: ActiveSheet?
    @State private var confirmsDelete = false
    @State private var deleteMessage = CourseDeletion.message
    @State private var confirmsStandardCutoffs = false
    @State private var confirmsSyllabus = false
    @State private var pendingMove: CourseMove?
    @State private var errorText: String?
    @State private var actions = TaskActionCenter()
    @State private var now = Date.now
    @State private var showsDone = false
    @State private var showsTarget: Bool
    /// True until the first appearance has scrolled to the target.
    @State private var scrollsToTarget: Bool

    init(course: Course, allCourses: [Course], opensTarget: Bool) {
        self.course = course
        self.allCourses = allCourses
        _showsTarget = State(initialValue: opensTarget)
        _scrollsToTarget = State(initialValue: opensTarget)
    }

    var body: some View {
        // The object can die a moment before the parent's query notices.
        if course.isLive {
            let standing = CourseEngine.standing(for: course)
            let target = openTarget
            ScrollViewReader { proxy in
                List {
                    // SwiftUI may run this closure again on its own after the course was deleted in another tab.
                    if course.isLive {
                        standingSection(standing, showsPoints: target == nil)
                        if let target { CourseTargetSection(target: target, isExpanded: $showsTarget, editWeights: editWeights) }
                        tasksSection
                        detailsSection
                        classesSection
                        if !course.syllabusNote.isEmpty { syllabusNoteSection }
                        weightsSection(standing)
                        cutoffsSection
                        linksSection
                    }
                }
                .task {
                    guard scrollsToTarget else { return }
                    scrollsToTarget = false
                    // Not .top, which would put the section title behind the navigation bar.
                    if target != nil { proxy.scrollTo(CourseTargetSection.rowID, anchor: .center) }
                }
            }
            .navigationTitle(course.code)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { moreMenu } }
            .sheet(item: $sheet, content: sheetContent)
            .confirmationDialog("Delete \(course.code)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Delete course", role: .destructive) { attempt { try TermService.deleteCourse(course, context: context) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(deleteMessage) }
            .courseMoveDialog($pendingMove, error: $errorText)
            .courseErrorAlert($errorText)
            .homeTasksClock($now)
            .taskActions(actions)
        }
    }

    // MARK: Sections

    /// Nil when there is nothing left to aim for: a final grade is recorded, or custom cutoffs have no passing grade.
    private var openTarget: ReverseTarget? {
        if course.grade != nil, course.gradeStatus == .final { return nil }
        return ReverseTargetCalculator.target(for: course).flatMap { $0.brackets.isEmpty ? nil : $0 }
    }

    /// `showsPoints` is false when the target section already covers the points earned.
    private func standingSection(_ standing: CourseStanding, showsPoints: Bool) -> some View {
        Section {
            if let percentage = standing.percentage {
                LabeledContent {
                    Text(standing.grade?.rawValue ?? "–").font(.title2.weight(.semibold)).foregroundStyle(Color.primary)
                        .accessibilityLabel("DLSU grade \(standing.grade?.rawValue ?? "none")")
                } label: {
                    Text(Fmt.percent(percentage)).font(.title2.weight(.semibold))
                }
                .monospacedDigit()
                if showsPoints { LabeledContent("Points earned", value: "\(Fmt.percent(standing.pointsEarned)) of the course") }
            } else {
                Text("No scores yet").foregroundStyle(.secondary)
            }
            if let grade = course.grade {
                LabeledContent("Recorded grade", value: [grade.rawValue, course.gradeStatus.label].joined(separator: Wording.separator))
            }
            if let risk = course.term?.courseRisks[course.id] {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    RiskDot(severity: risk.severity)
                    Text(risk.message).font(.subheadline)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            CourseSectionHeader(title: "Standing")
        } footer: {
            Text(standing.percentage == nil ? "Add scores to this course's tasks to see where you stand."
                 : "Counts graded work only. Not your final grade.")
        }
    }

    private var hasMissingDetails: Bool {
        [course.instructor, course.section, course.rooms, course.email, course.consultationTime, course.syllabusURL, course.zoomURL]
            .contains { $0.isEmpty }
    }

    private var detailsSection: some View {
        Section {
            if course.isLab { LabeledContent("Type") { Pill("Lab") } }
            LabeledContent("Units", value: Fmt.units(course.units))
            LabeledContent("In GPA", value: course.inGPA ? "Yes" : "No")
            detail("Professor", course.instructor)
            detail("Section", course.section)
            detail("Rooms", course.rooms)
            if let url = Fmt.mailURL(course.email) {
                LabeledContent("Email") { Link(course.email, destination: url) }
            } else {
                detail("Email", course.email)
            }
            detail("Consultation", course.consultationTime)
            link("Open syllabus", "Syllabus", "doc.text", course.syllabusURL)
            link("Open Zoom", "Zoom", "video", course.zoomURL)
            if hasMissingDetails { Button("Add details", action: editDetails) }
        } header: {
            CourseSectionHeader(title: "Details", action: "Edit", actionLabel: "Edit details", perform: editDetails)
        } footer: {
            let notes = [course.isRetake ? "Retake." : nil, course.aliases.isEmpty ? nil : "Also listed as \(course.aliases)"].compactMap { $0 }
            if !notes.isEmpty { Text(notes.joined(separator: " ")) }
        }
    }

    @ViewBuilder private func detail(_ title: String, _ value: String) -> some View {
        if !value.isEmpty { LabeledContent(title, value: value) }
    }

    @ViewBuilder private func link(_ action: String, _ title: String, _ symbol: String, _ text: String) -> some View {
        if let url = Fmt.webURL(text) {
            Link(destination: url) { Label(action, systemImage: symbol) }
        } else {
            detail(title, text)
        }
    }

    private var classesSection: some View {
        Section {
            ForEach(course.sortedSlots.filter(\.isLive)) { slot in
                Button { if let draft = SlotDraft(slot) { sheet = .slot(draft) } } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Fmt.weekdayFull(slot.weekday)), \(Fmt.timeRange(slot.startMinutes, slot.endMinutes))")
                        Text([slot.mode.rawValue, slot.room].filter { !$0.isEmpty }.joined(separator: Wording.separator))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edits this class")
            }
            Button("Add class time") {
                if let term = course.term { sheet = .slot(SlotDraft(newIn: term, course: course)) }
            }
        } header: {
            CourseSectionHeader(title: "Class times")
        }
    }

    private var syllabusNoteSection: some View {
        Section {
            CourseInlineNote(course.syllabusNote)
            Button("Mark as confirmed") { confirmsSyllabus = true }
                .confirmationDialog("Do the weights and cutoffs match your syllabus?", isPresented: $confirmsSyllabus, titleVisibility: .visible) {
                    Button("Mark as confirmed") {
                        attempt { try context.commit { course.syllabusNote = "" } }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("This removes the note.") }
        }
    }

    private func weightsSection(_ standing: CourseStanding) -> some View {
        Section {
            ForEach(course.sortedComponents.filter(\.isLive)) { component in
                Button(action: editWeights) {
                    CourseComponentRow(component: component, standing: standing.components.first { $0.id == component.id })
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edits the grade weights")
            }
            if course.components.isEmpty {
                Text("Copy the grade breakdown from your syllabus to see your standing.").foregroundStyle(.secondary)
                Button("Add grade weights", action: editWeights)
            } else {
                LabeledContent("Total") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(Fmt.percent(standing.weightTotal)).monospacedDigit()
                        if standing.weightStatus != .ready {
                            Text([standing.weightStatus.label, CourseInput.weightGap(standing.weightTotal)].compactMap { $0 }.joined(separator: ": "))
                                .font(.caption)
                        }
                    }
                }
            }
        } header: {
            if course.components.isEmpty {
                CourseSectionHeader(title: "Grade weights")
            } else {
                CourseSectionHeader(title: "Grade weights", action: "Edit", actionLabel: "Edit grade weights", perform: editWeights)
            }
        }
    }

    private var usesStandardCutoffs: Bool {
        course.cutoffs.count == CourseEngine.standardCutoffs.count && CourseEngine.standardCutoffs.allSatisfy { standard in
            course.cutoffs.contains { abs($0.grade - standard.grade) < 0.01 && abs($0.minimum - standard.minimum) < 0.00005 }
        }
    }

    private var cutoffsSection: some View {
        let cutoffs = course.sortedCutoffs.filter(\.isLive)
        return Section {
            DisclosureGroup {
                ForEach(cutoffs) { cutoff in
                    LabeledContent(String(format: "%.1f", cutoff.grade), value: cutoff.grade > 0 ? CourseInput.cutoffText(cutoff.minimum) : "Below that")
                        .monospacedDigit()
                }
            } label: {
                LabeledContent("Cutoffs", value: course.cutoffs.isEmpty ? "Not set, using standard" : usesStandardCutoffs ? "Standard" : "Custom")
            }
            if !usesStandardCutoffs {
                Button("Apply standard cutoffs") {
                    if course.cutoffs.isEmpty { applyStandardCutoffs() } else { confirmsStandardCutoffs = true }
                }
                .confirmationDialog("Replace this course's cutoffs?", isPresented: $confirmsStandardCutoffs, titleVisibility: .visible) {
                    Button("Apply standard cutoffs", role: .destructive, action: applyStandardCutoffs)
                    Button("Cancel", role: .cancel) {}
                } message: { Text("The percentages you have now will be replaced.") }
            }
        } header: {
            CourseSectionHeader(title: "Grade cutoffs", action: "Edit", actionLabel: "Edit grade cutoffs") {
                sheet = .cutoffs(GradeCutoffsDraft(course))
            }
        }
    }

    /// Prerequisites and the lab or lecture that goes with this course.
    private var linksSection: some View {
        let own = CourseLinks.key(course.code)
        let prerequisites = course.prerequisiteCodes.filter { ![own, ""].contains(CourseLinks.key($0)) }
        let partner = CourseLinks.partners(in: allCourses)[own]
        let isEmpty = prerequisites.isEmpty && partner == nil
        return Section {
            if !prerequisites.isEmpty { LabeledContent("Prerequisites", value: prerequisites.joined(separator: ", ")) }
            if let partner { LabeledContent(CourseLinksDraft.pairTitle(isLab: course.isLab), value: partner) }
            if isEmpty { Button(course.isLab ? "Add prerequisites or lecture" : "Add prerequisites or lab", action: editLinks) }
        } header: {
            CourseSectionHeader(title: "Linked courses", action: isEmpty ? nil : "Edit", actionLabel: "Edit linked courses", perform: editLinks)
        }
    }

    private var tasksSection: some View {
        let tasks = course.tasks.filter(\.isLive)
        let open = tasks.filter { !$0.isDone }.sorted(by: TaskOrder.byDueDate)
        let done = tasks.filter(\.isDone).sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
        return Section {
            ForEach(open) { taskRow($0) }
            if open.isEmpty { Text("No open tasks").foregroundStyle(.secondary) }
            Button("Add task") { actions.sheet = .new(term: course.term, course: course) }
            if !done.isEmpty {
                DisclosureGroup("Done (\(done.count))", isExpanded: $showsDone) {
                    ForEach(done) { taskRow($0) }
                }
            }
        } header: {
            CourseSectionHeader(title: "Tasks")
        }
    }

    /// Same row and swipe actions as the Tasks tab.
    private func taskRow(_ task: TaskItem) -> some View {
        TrackerTaskRow(task: task, now: now, actions: actions)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 16))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash") { actions.askToDelete(task) }.tint(.red)
                Button("Score", systemImage: "percent") { actions.sheet = .score(task) }.tint(.blue)
                Button("Edit", systemImage: "pencil") { actions.sheet = .edit(task) }.tint(.gray)
            }
    }

    private var moreMenu: some View {
        Menu("More", systemImage: "ellipsis.circle") {
            Button("Edit details", systemImage: "pencil", action: editDetails)
            CourseMoveMenu(terms: allTerms, currentTermID: course.term?.persistentModelID) { term in
                pendingMove = CourseMove(course, to: term, in: allTerms)
            }
            Divider()
            Button("Delete course", systemImage: "trash", role: .destructive) {
                deleteMessage = CourseDeletion.message(for: course, in: allTerms)
                confirmsDelete = true
            }
        }
    }

    // MARK: Sheets and actions

    @ViewBuilder private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .details(let draft): CourseDetailsEditor(draft: draft)
        case .weights(let draft): GradeWeightsEditor(draft: draft)
        case .cutoffs(let draft): GradeCutoffsEditor(draft: draft)
        case .links(let draft): CourseLinksEditor(draft: draft)
        case .slot(let draft): SlotEditorView(draft: draft)
        }
    }

    private func editDetails() { sheet = .details(CourseDetailsDraft(course)) }
    private func editLinks() { sheet = .links(CourseLinksDraft(course, in: allCourses)) }
    private func editWeights() { sheet = .weights(GradeWeightsDraft(course)) }
    private func applyStandardCutoffs() { attempt { try TermService.applyStandardCutoffs(to: course, context: context) } }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { errorText = error.localizedDescription }
    }
}

private struct CourseComponentRow: View {
    var component: GradeComponent
    var standing: ComponentStanding?
    var body: some View {
        if component.isLive {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(component.name)
                    Text(progress).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(Fmt.percent(component.weight)).monospacedDigit()
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }
    private var progress: String {
        guard let standing, let average = standing.average else { return "No scores yet" }
        return ["Average \(Fmt.percent(average))", "\(Fmt.percent(standing.pointsEarned)) earned"].joined(separator: Wording.separator)
    }
}
