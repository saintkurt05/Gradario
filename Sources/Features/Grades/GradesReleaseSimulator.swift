import SwiftData
import SwiftUI

/// "What if my grades come out like this?" Works on copies only, so nothing here reaches a saved grade.
struct GradesReleaseSimulator: View {
    var termID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: [SortDescriptor(\Term.year), SortDescriptor(\Term.number)]) private var storedTerms: [Term]
    /// Nil until a grade is changed, so the sheet follows the tracked grades.
    @State private var edited: [SimulatedCourse]?

    private var terms: [Term] { storedTerms.filter(\.isLive) }

    var body: some View {
        let term = terms.first { $0.id == termID && $0.status == .active }
        let tracked = term.map(GradeBandSimulator.tracked) ?? []
        NavigationStack {
            Group {
                if let term, !tracked.isEmpty {
                    content(term, tracked: tracked)
                } else {
                    Color(.systemGroupedBackground).ignoresSafeArea()
                }
            }
            .navigationTitle("Simulate Term Release")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    Button("Reset to Tracked") { edited = nil }
                        .disabled(edited == nil || edited == tracked)
                }
            }
        }
        .onChange(of: tracked) { edited = nil }
        .onChange(of: tracked.isEmpty, initial: true) { _, isGone in if isGone { dismiss() } }
    }

    private func content(_ term: Term, tracked: [SimulatedCourse]) -> some View {
        let courses = edited ?? tracked
        let summary = GradesBandSummary(band: GradeBandSimulator.band(for: term, simulated: courses, terms: terms),
                                        needsExpected: courses.contains { $0.expected == nil })
        // Pinned while grades change, except at accessibility sizes, where it would cover the courses.
        let isPinned = !typeSize.isAccessibilitySize
        return List {
            if !isPinned { Section { summary } }
            Section {
                ForEach(courses) { course in
                    GradesSimulatedRow(course: course) { which, grade in
                        var changed = courses
                        guard let index = changed.firstIndex(where: { $0.id == course.id }) else { return }
                        changed[index].set(which, to: grade)
                        edited = changed
                    }
                }
            } header: {
                Text("Provisional grades count as they stand until a course has scores. Nothing here is saved.").textCase(nil)
            } footer: {
                if term.courses.contains(where: { $0.inGPA && $0.gradeStatus == .final }) {
                    Text("Final grades are counted but not listed.")
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if isPinned {
                VStack(spacing: 0) {
                    summary.padding(16)
                    Divider()
                }
                .background(.bar)
            }
        }
    }
}

/// Dean's List verdict and the two GPA ranges.
private struct GradesBandSummary: View {
    var band: GradeBand
    var needsExpected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                GradesAdaptiveRow {
                    Text("Dean's List")
                } trailing: {
                    Pill(band.verdict.label, symbol: badge.symbol, tint: badge.tint)
                }
                if let reason = band.verdict.reason {
                    Text(reason).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            row("Term GPA", band.term)
            row("Cumulative GPA", band.cumulative)
            if needsExpected, band.term.worst != band.term.best {
                Text("To see your expected GPA, choose an expected grade for every course.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var badge: (symbol: String, tint: Color) {
        switch band.verdict {
        case .firstHonorsLocked: ("lock.fill", .green)
        case .secondHonorsLocked: ("lock.fill", .blue)
        case .onTheBubble: ("exclamationmark.circle.fill", .orange)
        case .notQualified: ("xmark.circle.fill", .red)
        }
    }

    private func row(_ title: String, _ range: GradeBand.Range) -> some View {
        let isSingle = range.worst == range.best
        return GradesAdaptiveRow {
            Text(title)
        } trailing: {
            GradesTrailingStack {
                Text(isSingle ? Fmt.gpa(range.best) : "\(Fmt.gpa(range.worst)) – \(Fmt.gpa(range.best))")
                    .font(.headline)
                    .accessibilityLabel(isSingle ? Fmt.gpa(range.best) : "\(Fmt.gpa(range.worst)) to \(Fmt.gpa(range.best))")
                if !needsExpected, !isSingle {
                    Text("Expected \(Fmt.gpa(range.expected))").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// One course with its best, expected and worst grade, stacked at accessibility text sizes.
private struct GradesSimulatedRow: View {
    var course: SimulatedCourse
    var set: (SimulatedCourse.Case, GradeValue) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GradesAdaptiveRow {
                Text(course.code).font(.headline)
            } trailing: {
                Text(gradesUnits(course.units)).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            layout {
                ForEach(SimulatedCourse.Case.allCases) { menu($0) }
            }
        }
    }

    private func menu(_ which: SimulatedCourse.Case) -> some View {
        let grade = course[which]
        return Menu {
            Picker(which.rawValue, selection: Binding(get: { grade }, set: { if let new = $0 { set(which, new) } })) {
                ForEach(GradeValue.numeric) { Text($0.rawValue).tag(Optional($0)) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(which.rawValue).font(.caption).foregroundStyle(Color.secondary)
                HStack(spacing: 4) {
                    Text(grade?.rawValue ?? "Choose").monospacedDigit()
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .accessibilityLabel("\(course.code), \(which.rawValue)")
        .accessibilityValue(grade?.rawValue ?? "Not set")
    }
}
