import Foundation

/// Something that threatens, or has already cost, Dean's List or Latin honors.
struct HonorsRisk: Identifiable, Equatable {
    enum Severity: Int, Comparable {
        case warning, critical
        static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }
    enum Kind: Equatable { case lowGrade, underload, nonGPAFailure, academicFailure }
    enum Honor { case deansList, latin }

    var kind: Kind
    var severity: Severity
    var threatens: Set<Honor>
    var termID: UUID
    /// Nil when the whole term is the problem.
    var courseID: UUID?
    var title: String
    /// Makes sense without the title, since Course Detail shows only this.
    var message: String
    /// Known in advance and nothing to act on yet, like a light final term. Shown on the term, not in the Watchlist.
    var isUpcoming = false
    var id: String { "\(courseID ?? termID)-\(kind)" }
}

/// Student Handbook 2021-2025, sections 10.5, 11.1 and 12.4.
enum FragilityAuditor {
    /// What needs attention now, most serious first.
    static func watchlist(terms: [Term]) -> [HonorsRisk] {
        terms.sorted { $0.sortIndex > $1.sortIndex }.flatMap(risks).filter { !$0.isUpcoming }
            .enumerated().sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }.map(\.element)
    }

    static func severity(of term: Term) -> HonorsRisk.Severity? { risks(in: term).map(\.severity).max() }

    static func risks(in term: Term) -> [HonorsRisk] {
        let gpa = GradeEngine.termGPA(term)
        return term.sortedCourses.compactMap { risk(for: $0, in: term, termGPA: gpa) } + [underload(term)].compactMap { $0 }
    }

    private static func underload(_ term: Term) -> HonorsRisk? {
        // A finished term can't be changed any more; its Dean's List line already gives the reason.
        guard term.status != .archived, !term.courses.isEmpty else { return nil }
        let units = term.courses.filter(\.inGPA).reduce(0) { $0 + $1.units }
        guard units < GradeEngine.deansListUnits else { return nil }
        let isActive = term.status == .active
        return HonorsRisk(kind: .underload, severity: isActive ? .critical : .warning, threatens: [.deansList], termID: term.id,
                          title: "\(term.code) has \(Fmt.units(units)) academic \(units == 1 ? "unit" : "units")",
                          message: "Dean's List needs at least \(Fmt.units(GradeEngine.deansListUnits)) academic units.", isUpcoming: !isActive)
    }

    private static func risk(for course: Course, in term: Term, termGPA: Double?) -> HonorsRisk? {
        func make(_ kind: HonorsRisk.Kind, _ severity: HonorsRisk.Severity, _ threatens: Set<HonorsRisk.Honor>, _ title: String, _ message: String) -> HonorsRisk {
            HonorsRisk(kind: kind, severity: severity, threatens: threatens, termID: term.id, courseID: course.id, title: title, message: message)
        }
        if course.grade?.isFailing == true {
            return make(course.inGPA ? .academicFailure : .nonGPAFailure, .critical, [.deansList, .latin],
                        "\(course.code) is failing",
                        course.inGPA ? "A failing grade rules out Latin honors, and Dean's List for \(term.code)."
                            : "This course isn't in your GPA, but failing it still rules out Latin honors, and Dean's List for \(term.code).")
        }
        guard course.inGPA, term.status == .active || course.gradeStatus == .provisional else { return nil }

        // A final grade is a fact; before that, the worse of the recorded grade and the scores so far.
        let recorded = course.grade?.points
        let tracked = term.status == .active && course.gradeStatus != .final ? CourseEngine.standing(for: course).grade?.points : nil
        guard let worst = [recorded, tracked].compactMap({ $0 }).min(), worst < 2.5 else { return nil }
        let isRecorded = recorded == worst
        let grade = String(format: "%.1f", worst)
        let title = isRecorded ? "\(course.code) is at \(grade)" : "\(course.code) is on track for \(grade)"
        if worst == 0 {
            return make(.academicFailure, .critical, [.deansList, .latin], title, "Finishing with a failing grade would rule out Dean's List and Latin honors.")
        }
        if worst < GradeEngine.lowestDeansListGrade {
            let limit = isRecorded ? "Any grade below 2.0 rules out Dean's List" : "Finishing below 2.0 would rule out Dean's List"
            let stillHigh = isRecorded && (termGPA ?? 0) >= GradeEngine.secondHonorsGPA
            return make(.lowGrade, .critical, [.deansList], title, stillHigh ? "\(limit), even with your \(Fmt.gpa(termGPA)) term GPA." : "\(limit).")
        }
        return make(.lowGrade, .warning, [.deansList], title, course.gradeStatus == .final
            ? "2.0 is the lowest grade Dean's List allows." : "Dropping below 2.0 would rule out Dean's List.")
    }
}
