import SwiftData
import SwiftUI

/// Root of the Grades tab. Owns its NavigationStack.
struct GradesView: View {
    private enum Sheet: Identifiable {
        case finish(UUID), simulate(UUID)
        var id: String {
            switch self {
            case .finish(let id): "finish-\(id)"
            case .simulate(let id): "simulate-\(id)"
            }
        }
    }

    @Query(sort: [SortDescriptor(\Term.year), SortDescriptor(\Term.number)]) private var storedTerms: [Term]
    @State private var sheet: Sheet?
    @State private var showsAllRisks = false
    @State private var path: [GradesRoute] = []

    private var terms: [Term] { storedTerms.filter(\.isLive) }

    var body: some View {
        RestoreGated {
            NavigationStack(path: $path) {
                Group {
                    if terms.isEmpty {
                        ContentUnavailableView("No terms yet", systemImage: "graduationcap",
                                               description: Text("Restore a backup to see your grades here."))
                    } else {
                        overview
                    }
                }
                .navigationTitle("Grades")
                .navigationDestination(for: GradesRoute.self) { route in
                    switch route {
                    case .plan: GradesPlanView()
                    case .term(let id): GradesTermDetailView(termID: id)
                    case .course(let id): GradesCourseDestination(courseID: id)
                    }
                }
                .sheet(item: $sheet) { sheet in
                    switch sheet {
                    case .finish(let id):
                        if let term = terms.first(where: { $0.id == id }) { FinishTermWizard(term: term) }
                    case .simulate(let id): GradesReleaseSimulator(termID: id)
                    }
                }
            }
        }
    }

    private var overview: some View {
        let standing = GradeEngine.summary(terms: terms)
        let watchlist = FragilityAuditor.watchlist(terms: terms)
        return ScrollView {
            VStack(spacing: 24) {
                GradesStandingCard(standing: standing)
                if !watchlist.isEmpty { watchlistSection(watchlist) }
                if let active = TermService.activeTerm(in: terms) { finishAction(active) }
                GradesHonorsSection(standing: standing)
                termsSection
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func watchlistSection(_ risks: [HonorsRisk]) -> some View {
        let first = risks.prefix(3), rest = risks.dropFirst(3)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Watchlist")
            Card(spacing: 0) {
                ForEach(first) { risk in
                    if risk.id != first.first?.id { Divider() }
                    link(route(for: risk)) { GradesRiskRow(risk: risk) }
                }
                if !rest.isEmpty {
                    Divider()
                    DisclosureGroup(isExpanded: $showsAllRisks) {
                        ForEach(rest) { risk in
                            Divider()
                            link(route(for: risk)) { GradesRiskRow(risk: risk) }
                        }
                    } label: {
                        Text("\(rest.count) more").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                    }
                }
            }
        }
    }

    /// The course when one is to blame, otherwise the term.
    private func route(for risk: HonorsRisk) -> GradesRoute { risk.courseID.map(GradesRoute.course) ?? .term(risk.termID) }

    private func finishAction(_ term: Term) -> some View {
        VStack(spacing: 8) {
            Button { sheet = .finish(term.id) } label: {
                Text("Finish \(term.code)").fontWeight(.semibold).onAccent().frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("Lock your grades and start the next term.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !GradeBandSimulator.tracked(term).isEmpty {
                Button { sheet = .simulate(term.id) } label: {
                    Text("Simulate Term Release").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
            }
        }
    }

    /// The latest terms only. The full list is one tap away so this screen stays short in Year 4 too.
    private var termsSection: some View {
        let started = GradeEngine.termSummaries(terms)
            .filter { $0.term.status != .planned || $0.deansList != .noGrades }
            .suffix(3)
        let severities = started.reduce(into: [UUID: HonorsRisk.Severity]()) { $0[$1.id] = FragilityAuditor.severity(of: $1.term) }
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Term by term")
            Card(spacing: 0) {
                ForEach(started) { summary in
                    link(.term(summary.id)) { GradesTermRow(summary: summary, severity: severities[summary.id]) }
                    Divider()
                }
                link(.plan) { Text("All terms and courses") }
            }
        }
    }

    private func link<Label: View>(_ route: GradesRoute, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                label().frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct GradesStandingCard: View {
    var standing: StandingSummary

    var body: some View {
        Card(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("CGPA").font(.subheadline).foregroundStyle(.secondary)
                Text(Fmt.gpa(standing.cgpa)).font(.largeTitle.bold()).monospacedDigit()
                    .accessibilityLabel(standing.cgpa == nil ? "None yet" : Fmt.gpa(standing.cgpa))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { tier }
                    VStack(alignment: .leading, spacing: 8) { tier }
                }
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 8) {
                fact("Academic units", "\(Fmt.units(standing.gradedUnits)) / \(Fmt.units(standing.totalProgramUnits))")
                if standing.totalProgramUnits > 0 {
                    ProgressView(value: min(standing.gradedUnits, standing.totalProgramUnits), total: standing.totalProgramUnits)
                        .accessibilityHidden(true)
                }
            }
            fact("Provisional units", Fmt.units(standing.provisionalUnits))
            // The Watchlist right below names each failing course.
            fact("Failing grades", "\(standing.failingCount)")
        }
    }

    @ViewBuilder private var tier: some View {
        Text(standing.tierLabel).font(.headline)
        if standing.isProvisional { Pill("Provisional", symbol: "clock", tint: .orange) }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        GradesAdaptiveRow {
            Text(title).foregroundStyle(.secondary)
        } trailing: {
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

private struct GradesHonorsSection: View {
    var standing: StandingSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Latin honors")
            Card {
                if standing.failingCount > 0 {
                    Text("Not available with a failing grade.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(intro).font(.subheadline).foregroundStyle(.secondary)
                    ForEach(GradeEngine.honorsTargets(for: standing)) { target in
                        Divider()
                        row(target)
                    }
                }
            }
            Text("Also needs no failing grade in any course, no disqualifying discipline offense, and 80% of credits earned at DLSU.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var intro: String {
        standing.remainingUnits > 0
            ? "Average GPA you need on your remaining \(gradesUnits(standing.remainingUnits))"
            : "All academic units are graded"
    }

    private func row(_ target: HonorsTarget) -> some View {
        GradesAdaptiveRow {
            VStack(alignment: .leading, spacing: 4) {
                Text(target.tier.rawValue)
                Text("CGPA \(Fmt.gpa(target.tier.target))")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        } trailing: {
            requirement(target.requirement)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func requirement(_ requirement: HonorsTarget.Requirement) -> some View {
        switch requirement {
        case .average(let needed):
            Text(Fmt.gpa(needed)).font(.headline).monospacedDigit().accessibilityLabel("needs \(Fmt.gpa(needed))")
        case .notPossible: Text("Not possible").foregroundStyle(.secondary)
        case .secured: Label("Secured", systemImage: "checkmark")
        case .missed: Text("Missed").foregroundStyle(.secondary)
        }
    }
}
