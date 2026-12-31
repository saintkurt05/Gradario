import SwiftData
import SwiftUI

/// The whole program: every term, grouped by year.
struct GradesPlanView: View {
    @Query(sort: [SortDescriptor(\Term.year), SortDescriptor(\Term.number)]) private var storedTerms: [Term]
    @Environment(\.modelContext) private var context
    @State private var isAddingTerm = false
    @State private var deletingID: UUID?
    @State private var errorMessage: String?

    private var terms: [Term] { storedTerms.filter(\.isLive) }
    private var deleting: Term? { terms.first { $0.id == deletingID } }

    var body: some View {
        let summaries = GradeEngine.termSummaries(terms)
        let severities = terms.reduce(into: [UUID: HonorsRisk.Severity]()) { $0[$1.id] = FragilityAuditor.severity(of: $1) }
        let years = Set(summaries.map(\.term.year)).sorted()
        List {
            ForEach(years, id: \.self) { year in
                Section {
                    ForEach(summaries.filter { $0.term.year == year }) { summary in
                        NavigationLink(value: GradesRoute.term(summary.id)) { GradesTermRow(summary: summary, severity: severities[summary.id]) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if summary.term.gradesCanDelete {
                                    // Not role: .destructive, which would remove the row before the confirmation.
                                    Button("Delete term", systemImage: "trash") { deletingID = summary.id }.tint(.red)
                                }
                            }
                    }
                } header: {
                    Text("Year \(year)")
                } footer: {
                    if year == years.last { Text("BSInfSec, ID 125 checklist. Open a term to edit its courses.") }
                }
            }
        }
        .navigationTitle("All terms")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Add term", systemImage: "plus") { isAddingTerm = true }
        }
        .sheet(isPresented: $isAddingTerm) { GradesAddTermSheet() }
        .confirmationDialog("Delete \(deleting?.code ?? "term")?", isPresented: isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete term", role: .destructive, action: delete)
        } message: {
            Text("It has no courses or tasks. You can add it again later.")
        }
        .gradesErrorAlert("Couldn't delete the term", message: $errorMessage)
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deletingID = nil } })
    }

    private func delete() {
        guard let term = deleting else { return }
        do { try TermService.deleteEmptyTerm(term, context: context) } catch { errorMessage = error.localizedDescription }
        deletingID = nil
    }
}

private struct GradesAddTermSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Term.year), SortDescriptor(\Term.number)]) private var terms: [Term]
    @State private var year = 1
    @State private var number = 1
    @State private var isLoaded = false
    @State private var errorMessage: String?

    private var alreadyExists: Bool { terms.contains { $0.isLive && $0.year == year && $0.number == number } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("Year \(year)", value: $year, in: 1...10)
                    Picker("Term", selection: $number) {
                        ForEach(1...3, id: \.self) { Text("Term \($0)").tag($0) }
                    }
                } footer: {
                    if alreadyExists { Text("Y\(year) T\(number) is already in your plan.") }
                }
            }
            .navigationTitle("Add term")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add).disabled(alreadyExists)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            guard !isLoaded else { return }
            isLoaded = true
            if let last = terms.last {
                (year, number) = TermService.following(year: last.year, number: last.number)
            }
        }
        .gradesErrorAlert(Wording.saveFailed, message: $errorMessage)
    }

    private func add() {
        do {
            try TermService.addTerm(year: year, number: number, context: context)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
