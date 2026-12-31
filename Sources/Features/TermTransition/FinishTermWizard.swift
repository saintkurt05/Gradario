import SwiftData
import SwiftUI

/// CONTRACT: present as a sheet. Owns its NavigationStack.
/// Changes nothing until the confirm button on step 3.
struct FinishTermWizard: View {
    private enum Step: Hashable { case archive, next }

    /// What the done screen shows, kept as plain values.
    private struct Outcome: Equatable {
        var finishedCode: String
        var nextCode: String
        var termGPA: Double?
    }

    private enum ReceiptResult: Equatable { case saving, saved, note(String), failed(String) }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppRouter.self) private var router
    @Query(sort: [SortDescriptor(\Term.year), SortDescriptor(\Term.number)]) private var storedTerms: [Term]

    // State, so the wizard keeps its term even if the presenter passes the new active one after finishing.
    @State private var termID: UUID
    @State private var drafts: [FinishTermGradeDraft] = []
    @State private var isLoaded = false
    @State private var path: [Step] = []
    @State private var outcome: Outcome?
    @State private var isConfirmingDiscard = false
    @State private var errorMessage: String?
    /// Holds the picked screenshot. Saved only after the term is finished.
    @State private var receipt = GradesReceiptImporter()
    @State private var receiptResult: ReceiptResult?
    @State private var backup: FinishTermBackupFile?
    @State private var backupError: String?

    init(term: Term) {
        _termID = State(initialValue: term.id)
    }

    private var terms: [Term] { storedTerms.filter(\.isLive) }
    private var term: Term? { terms.first { $0.id == termID } }
    private var hasEdits: Bool { drafts.contains { $0.selected != $0.prefilled } || receipt.picked != nil || receipt.isLoading }

    var body: some View {
        Group {
            if let outcome {
                done(outcome)
            } else if let term {
                NavigationStack(path: $path) {
                    reviewStep(term)
                        .navigationDestination(for: Step.self) { step in
                            switch step {
                            case .archive: archiveStep(term)
                            case .next: nextStep(term)
                            }
                        }
                }
            } else {
                ContentUnavailableView {
                    Label("Term not found", systemImage: "calendar")
                } actions: {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear(perform: load)
        .interactiveDismissDisabled(outcome == nil ? hasEdits : receiptResult == .saving)
        .sensoryFeedback(.success, trigger: outcome) { _, new in new != nil }
        .gradesErrorAlert("Couldn't finish the term", message: $errorMessage)
    }

    private func load() {
        guard !isLoaded, let term else { return }
        isLoaded = true
        drafts = term.sortedCourses.filter(\.isLive).map(FinishTermGradeDraft.init)
    }

    // MARK: Step 1

    private func reviewStep(_ term: Term) -> some View {
        let missing = drafts.filter { $0.selected == nil }.count
        let ripples = failRipples(term)
        return Form {
            intro(1, "Check each grade against your official grades. They become final when you finish \(term.code).")
            Section {
                GradesAdaptiveRow {
                    Text("Term GPA")
                } trailing: {
                    Text(Fmt.gpa(FinishTermGradeDraft.previewGPA(drafts))).font(.headline).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                if missing > 0 {
                    Label("\(gradesCount(missing, "course")) \(missing == 1 ? "has" : "have") no grade yet. You can add \(missing == 1 ? "it" : "them") later in Grades.",
                          systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                }
            }
            Section("Grades") {
                if drafts.isEmpty { Text("No courses in this term").foregroundStyle(.secondary) }
                ForEach($drafts) { $draft in FinishTermGradeRow(draft: $draft, ripple: ripples[draft.id]) }
            }
            receiptSection(term)
        }
        .navigationTitle("Review grades")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { if hasEdits { isConfirmingDiscard = true } else { dismiss() } }
                    .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) {
                            receipt.cancel()
                            dismiss()
                        }
                        Button("Keep editing", role: .cancel) {}
                    }
            }
            ToolbarItem(placement: .confirmationAction) { Button("Next") { path = [.archive] } }
        }
    }

    /// One note per chain: a course whose affected courses are all named in a note above gets none.
    private func failRipples(_ term: Term) -> [UUID: CourseRipple] {
        var shown: [UUID: CourseRipple] = [:]
        var named: Set<UUID> = []
        for draft in drafts where draft.locksNewFail {
            guard let course = term.courses.first(where: { $0.isLive && $0.id == draft.id }),
                  let ripple = PrerequisiteRippleEngine.ripple(of: .fail, to: course, in: terms) else { continue }
            let affected = Set(ripple.affected.map(\.id))
            guard !affected.isSubset(of: named) else { continue }
            named.formUnion(affected)
            shown[draft.id] = ripple
        }
        return shown
    }

    private func receiptSection(_ term: Term) -> some View {
        let saved = term.officialReceiptImageData
        let onFinish = "\(saved == nil ? "Saved" : "Replaces the saved one") when you finish \(term.code)"
        let isPicked = receipt.picked != nil
        return Section {
            GradesReceiptRow(image: receipt.picked ?? saved, isSaved: !isPicked,
                             detail: isPicked ? onFinish : term.gradesReceiptAdded,
                             viewerCaption: isPicked ? onFinish : term.gradesReceiptCaption,
                             termCode: term.code, importer: receipt,
                             removeTitle: saved == nil ? "Remove" : "Keep the saved one",
                             onPick: { [receipt] in receipt.load($0) { receipt.picked = $0 } },
                             onRemove: isPicked ? { receipt.picked = nil } : nil)
        } footer: {
            Text("Optional. You can also add it later from the \(term.code) page in Grades.")
        }
    }

    // MARK: Step 2

    private func archiveStep(_ term: Term) -> some View {
        let open = term.tasks.filter { $0.isLive && !$0.isDone }
            .sorted { ($0.dueDate ?? .distantFuture, $0.title) < ($1.dueDate ?? .distantFuture, $1.title) }
        return Form {
            intro(2, "\(term.code) moves to your history. Nothing is deleted, and you can still open it anytime.")
            Section("Kept in history") {
                LabeledContent("Courses", value: "\(term.courses.count)")
                LabeledContent("Classes", value: "\(term.slots.count)")
                LabeledContent("Tasks", value: "\(term.tasks.count)")
            }
            Section {
                if open.isEmpty { Text("No open tasks").foregroundStyle(.secondary) }
                ForEach(open) { task in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.title)
                        Text(taskDetail(task)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Still open")
            } footer: {
                if !open.isEmpty {
                    Text("These stay unfinished in \(term.code). To finish them first, go back and cancel. Nothing has changed yet.")
                }
            }
        }
        .navigationTitle("Archive \(term.code)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Next") { path = [.archive, .next] } }
        }
    }

    private func taskDetail(_ task: TaskItem) -> String {
        let due = task.dueDate.map { "Due \(Fmt.day($0))" } ?? "No date"
        return [task.course?.code, due].compactMap { $0 }.joined(separator: Wording.separator)
    }

    // MARK: Step 3

    private func nextStep(_ term: Term) -> some View {
        let next = TermService.nextTerm(after: term, in: terms)
        // Same rule as finishTerm: a new term goes after the last existing one.
        let last = terms.max { $0.sortIndex < $1.sortIndex } ?? term
        let following = TermService.following(year: last.year, number: last.number)
        let nextCode = next?.code ?? "Y\(following.year) T\(following.number)"
        return Form {
            intro(3, next == nil
                  ? "\(nextCode) isn't in your plan yet, so it will be added as your current term."
                  : "\(nextCode) becomes your current term.")
            Section("Planned courses") {
                let courses = (next?.sortedCourses ?? []).filter(\.isLive)
                if courses.isEmpty { Text("No courses planned yet. You can add them after you start.").foregroundStyle(.secondary) }
                ForEach(courses) { course in
                    GradesAdaptiveRow {
                        Text(course.code)
                    } trailing: {
                        Text(gradesUnits(course.units)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Section("To set up after") {
                Label("Class schedule", systemImage: "calendar")
                Label("Professors", systemImage: "person")
                Label("Grade weights", systemImage: "percent")
            }
            Section {
                Button { finish(term) } label: {
                    Text("Finish \(term.code) and start \(nextCode)")
                        .onAccent()
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Start \(nextCode)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func finish(_ term: Term) {
        guard outcome == nil else { return }
        let finishedCode = term.code
        let grades = Dictionary(drafts.compactMap { d in d.selected.map { (d.id, $0) } }, uniquingKeysWith: { $1 })
        do {
            let next = try TermService.finishTerm(term, finalGrades: grades, context: context)
            let result = Outcome(finishedCode: finishedCode, nextCode: next.code, termGPA: GradeEngine.termGPA(term))
            withAnimation(reduceMotion ? nil : .snappy) { outcome = result }
            saveReceiptAndBackUp(finishedCode)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The term is already finished and stays finished, whatever happens to the screenshot.
    private func saveReceiptAndBackUp(_ code: String) {
        let context = context, termID = termID, receipt = receipt
        let wasLoading = receipt.isLoading
        if wasLoading { receiptResult = .saving }
        Task {
            await receipt.settle()
            let wasSkipped = wasLoading && receipt.wasCancelled, didFail = wasLoading && receipt.problem != nil
            if let image = receipt.picked {
                do {
                    guard let term = try TermService.allTerms(context).first(where: { $0.id == termID }) else {
                        throw CocoaError(.persistentStoreSave)
                    }
                    try TermService.setReceipt(image, for: term, context: context)
                    // An older pick still loading for the term page must not replace this one.
                    GradesReceiptImporter.shared(for: termID).cancel()
                    receiptResult = didFail ? .failed("The new screenshot couldn't be loaded, so the one you chose before was saved.")
                        : wasSkipped ? .note("The new screenshot was skipped. The one you chose before was saved.") : .saved
                } catch {
                    receiptResult = .failed("The screenshot wasn't saved. \(error.localizedDescription) Your grades are safe. Add it again from the \(code) page in Grades.")
                }
            } else if didFail {
                receiptResult = .failed("The screenshot couldn't be loaded. Your grades are safe. Add it again from the \(code) page in Grades.")
            } else if wasSkipped {
                receiptResult = .note("Screenshot skipped. You can add it later from the \(code) page in Grades.")
            }
            // Last, so the snapshot includes the screenshot.
            SnapshotBackupService.shared.termLocked(context)
        }
    }

    @ViewBuilder private var receiptStatus: some View {
        switch receiptResult {
        case nil: EmptyView()
        case .saving:
            VStack(spacing: 8) {
                ProgressView()
                Text("Adding your screenshot… Keep this open until it's done.").foregroundStyle(.secondary)
                Button { receipt.cancel() } label: {
                    Text("Skip screenshot").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
            }
        case .saved: Text("Your official grade screenshot is saved.").foregroundStyle(.secondary)
        case .note(let message): Text(message).foregroundStyle(.secondary)
        case .failed(let message):
            Label {
                Text(message)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
        }
    }

    // MARK: Done

    private func done(_ outcome: Outcome) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("\(outcome.finishedCode) is finished")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if let gpa = outcome.termGPA {
                    Text("Term GPA \(Fmt.gpa(gpa))").font(.headline).monospacedDigit()
                }
                Text("\(outcome.nextCode) is now your current term. Add its schedule, professors and grade weights when you have them.")
                    .foregroundStyle(.secondary)
                receiptStatus.font(.subheadline).padding(.top, 12)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 64)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button {
                    router.openCurrentSchedule()
                    dismiss()
                } label: {
                    Text("Set up \(outcome.nextCode)").onAccent().frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                Button("Export a backup", action: exportBackup)
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
            .controlSize(.large)
            .disabled(receiptResult == .saving)
            .padding(16)
            .background(Color(.systemGroupedBackground))
        }
        .background(Color(.systemGroupedBackground))
        .sheet(item: $backup) { FinishTermShareSheet(url: $0.url) }
        .alert("Couldn't export the backup", isPresented: Binding(get: { backupError != nil }, set: { if !$0 { backupError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(backupError ?? "") Your data is safe in the app. Try again.")
        }
    }

    private func exportBackup() {
        do {
            backup = FinishTermBackupFile(url: try BackupService.exportFile(context))
        } catch {
            backupError = error.localizedDescription
        }
    }

    private func intro(_ step: Int, _ text: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Step \(step) of 3").font(.subheadline.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct FinishTermBackupFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet. ShareLink would need the file before the tap.
private struct FinishTermShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
