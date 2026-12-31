import Foundation

/// What a change to one course does to the courses that depend on it.
struct CourseRipple: Equatable {
    struct Affected: Identifiable, Equatable {
        enum Reason: Equatable { case prerequisite, pairedLab, needsFirst }
        var id: UUID
        var code: String
        var termCode: String
        var reason: Reason
    }
    var affected: [Affected]
    /// One or two short sentences, e.g. "Moving THSSEC1 to Y4 T2 shifts THSSEC2 (Y4 T2) and PRCTSEC (Y4 T3)."
    var message: String
}

enum PrerequisiteRippleEngine {
    enum Change: Equatable {
        case move(toTermID: UUID)
        case drop
        case fail
    }
    /// BSInfSec prerequisites known at the start, by course code.
    static let knownPrerequisites: [String: [String]] = ["THSSEC2": ["THSSEC1"], "PRCTSEC": ["THSSEC2"]]
    static func knownPrerequisites(code: String, aliases: String) -> [String] {
        keys(code: code, aliases: aliases).sorted().compactMap { knownPrerequisites[$0] }.first ?? []
    }

    /// Nil when nothing is affected. Pure: call it before or after asking, but before saving the change.
    static func ripple(of change: Change, to course: Course, in terms: [Term]) -> CourseRipple? {
        let plan = Plan(terms)
        var target: Term?
        if case .move(let id) = change {
            target = terms.first { $0.id == id }
            guard let target, target.id != course.term?.id else { return nil }
        }
        var seen: Set<UUID> = [course.id]
        func fresh(_ courses: [Course]) -> [Course] { courses.filter { seen.insert($0.id).inserted } }
        let waiting = fresh(plan.delayed(by: change, to: course, target: target))
        let apart = fresh(plan.separatedPartners(by: change, of: course, target: target))
        let first = fresh(target.map { plan.unmetPrerequisites(of: course, at: $0) } ?? [])

        func rows(_ courses: [Course], _ reason: CourseRipple.Affected.Reason) -> [CourseRipple.Affected] {
            courses.map { .init(id: $0.id, code: $0.code, termCode: $0.term?.code ?? "", reason: reason) }
        }
        let affected = rows(waiting, .prerequisite) + rows(apart, .pairedLab) + rows(first, .needsFirst)
        guard !affected.isEmpty else { return nil }
        return CourseRipple(affected: affected,
                            message: message(change, course, target: target, waiting: waiting, apart: apart, first: first))
    }

    // MARK: Wording

    /// At most two sentences. Says where the other courses are now, because the app never moves them itself.
    private static func message(_ change: Change, _ course: Course, target: Term?,
                                waiting: [Course], apart: [Course], first: [Course]) -> String {
        let subject = switch change {
        case .move: "Moving \(course.code) to \(target?.code ?? "")"
        case .drop: "Dropping \(course.code)"
        case .fail: "Failing \(course.code)"
        }
        var effects: [String] = []
        if !waiting.isEmpty {
            switch change {
            case .move: effects.append("shifts \(list(waiting))")
            case .drop: effects.append("holds up \(list(waiting))")
            case .fail: effects.append("means \(list(waiting)) must wait for the retake")
            }
        }
        if apart.count == 1 {
            let kind = apart[0].isLab ? "lab" : course.isLab ? "lecture" : "course"
            effects.append("leaves its paired \(kind) \(apart[0].code) in \(apart[0].term?.code ?? "")")
        } else if !apart.isEmpty {
            effects.append("leaves its paired courses \(list(apart)) behind")
        }
        guard !effects.isEmpty else { return "\(subject) is too early: it needs \(list(first)) first." }

        let isOne = waiting.count + apart.count == 1
        let advice = if !first.isEmpty {
            "\(course.code) also needs \(list(first)) first."
        } else if change == .drop {
            "\(isOne ? "It stays" : "They stay") in your plan until you change \(isOne ? "it" : "them")."
        } else {
            "You'll need to move \(isOne ? "it" : "them") yourself."
        }
        return "\(subject) \(effects.joined(separator: ", and ")). \(advice)"
    }

    /// "A (now in Y1 T1)", "A (…) and B (…)", "A (…), B (…), C (…) and 2 more".
    private static func list(_ courses: [Course]) -> String {
        var parts = courses.prefix(3).map { "\($0.code) (now in \($0.term?.code ?? ""))" }
        if courses.count > parts.count { parts.append("\(courses.count - parts.count) more") }
        guard let last = parts.popLast() else { return "" }
        return parts.isEmpty ? last : parts.joined(separator: ", ") + " and " + last
    }

    // MARK: Codes

    fileprivate static func key(_ code: String) -> String { code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
    fileprivate static func keys(code: String, aliases: String) -> Set<String> {
        Set((aliases.components(separatedBy: CharacterSet(charactersIn: ",;/\n")) + [code]).map(key)).subtracting([""])
    }
}

/// The courses of every term, looked up by code. One code can have several attempts, e.g. a failed one and its retake.
private struct Plan {
    /// Later than any term: the course is gone, so nothing that needs it can be taken.
    private static let never = Int.max / 2

    private let courses: [Course]
    private var attempts: [String: [Course]] = [:]
    private let activePosition: Int

    init(_ terms: [Term]) {
        courses = Self.sorted(terms.flatMap(\.courses))
        activePosition = terms.first { $0.status == .active }.map(Self.position) ?? 0
        for course in courses { for key in Self.keys(course) { attempts[key, default: []].append(course) } }
    }

    /// Terms counted in a row, so the next term is always one more: Y1 T3 → Y2 T1.
    private static func position(_ term: Term) -> Int { term.year * 3 + term.number }
    private static func position(_ course: Course) -> Int { course.term.map(position) ?? never }
    private static func sorted(_ courses: [Course]) -> [Course] {
        courses.sorted { (position($0), $0.sortOrder, $0.code) < (position($1), $1.sortOrder, $1.code) }
    }
    private static func keys(_ course: Course) -> Set<String> { PrerequisiteRippleEngine.keys(code: course.code, aliases: course.aliases) }
    private static func prerequisites(_ course: Course) -> [String] { course.prerequisiteCodes.map(PrerequisiteRippleEngine.key) }
    private static func isPassed(_ course: Course) -> Bool { course.grade.map { !$0.isFailing } ?? false }

    /// The other rows of the same course, e.g. its retake.
    private func otherAttempts(of course: Course) -> [Course] {
        Self.keys(course).flatMap { attempts[$0] ?? [] }.filter { $0.id != course.id }
    }
    private func isPassedInAnyAttempt(_ course: Course) -> Bool {
        Self.isPassed(course) || otherAttempts(of: course).contains(where: Self.isPassed)
    }

    // MARK: Prerequisites

    /// Courses that can't stay where they are, because `course` now comes later or never.
    func delayed(by change: PrerequisiteRippleEngine.Change, to course: Course, target: Term?) -> [Course] {
        let others = otherAttempts(of: course)
        guard !others.contains(where: Self.isPassed) else { return [] }
        let old = Self.position(course)
        var open = others.filter { $0.grade == nil }.map(Self.position)
        // A failed attempt that already has a retake no longer matters to anything.
        let counted = course.grade == nil || open.isEmpty

        // The earliest term in which the course can be passed, before and after the change.
        var before = (open + (counted ? [old] : [])).min() ?? old
        let after: Int
        switch change {
        case .move:
            guard let target, !Self.isPassed(course) else { return [] }
            after = (open + (counted ? [Self.position(target)] : [])).min() ?? old
        case .drop:
            if Self.isPassed(course) { before = 0 }
            after = open.min() ?? Self.never
        case .fail:
            before = 0
            open = open.filter { $0 > old }
            // Without a planned retake: next term, but never a term that is already over.
            after = open.min() ?? max(old + 1, activePosition)
        }
        guard after > before else { return [] }

        // Goes through the courses so that each comes after what it needs. A circular link points backwards
        // in that order, to a code that isn't in `ready` yet, so it is ignored.
        var ready: [String: Int] = [:]
        for key in Self.keys(course) { ready[key] = after }
        var positions: [UUID: Int] = [:]
        var affected: [Course] = []
        for item in dependents(of: course) {
            guard let latest = Self.prerequisites(item).compactMap({ ready[$0] }).max(), latest >= Self.position(item) else { continue }
            positions[item.id] = min(latest + 1, Self.never)
            affected.append(item)
            // What needs this course can still use an attempt that stays where it was.
            for key in Self.keys(item) {
                ready[key] = (attempts[key] ?? []).filter { $0.grade == nil }.map { positions[$0.id] ?? Self.position($0) }.min()
            }
        }
        return Self.sorted(affected)
    }

    /// Everything downstream that isn't graded or passed yet, each once and after what it needs.
    private func dependents(of root: Course) -> [Course] {
        var needing: [String: [Course]] = [:]
        for item in courses { for code in Set(Self.prerequisites(item)) { needing[code, default: []].append(item) } }
        var visited = Set(otherAttempts(of: root).map(\.id) + [root.id])
        var finished: [Course] = []
        func visit(_ course: Course) {
            for next in Self.keys(course).sorted().flatMap({ needing[$0] ?? [] }) where next.grade == nil && !isPassedInAnyAttempt(next) {
                guard visited.insert(next.id).inserted else { continue }
                visit(next)
                finished.append(next)
            }
        }
        visit(root)
        return finished.reversed()
    }

    /// Prerequisites of `course` that would sit in the same term as `target`, or later.
    func unmetPrerequisites(of course: Course, at target: Term) -> [Course] {
        Self.prerequisites(course).compactMap { code in
            let all = (attempts[code] ?? []).filter { $0.id != course.id }
            guard !all.contains(where: Self.isPassed), let earliest = Self.currentAttempt(all),
                  Self.position(earliest) >= Self.position(target) else { return nil }
            return earliest
        }
    }

    // MARK: Pairs

    /// The lab or lecture that would no longer be in the same term as `course`. One attempt of each.
    func separatedPartners(by change: PrerequisiteRippleEngine.Change, of course: Course, target: Term?) -> [Course] {
        if change == .fail { return [] }
        // Another attempt stays in the plan, and the partner goes with that one.
        if change == .drop, otherAttempts(of: course).contains(where: { $0.grade?.isFailing != true }) { return [] }
        let own = Self.keys(course)
        var codes: [String] = course.pairedLabCode.map { [PrerequisiteRippleEngine.key($0)] } ?? []
        for other in courses where other.pairedLabCode.map({ own.contains(PrerequisiteRippleEngine.key($0)) }) == true {
            codes.append(PrerequisiteRippleEngine.key(other.code))
        }
        var seen: Set<UUID> = []
        return codes.compactMap { code in
            guard !own.contains(code), let all = attempts[code], !all.contains(where: Self.isPassed) else { return nil }
            // Already where `course` is going: the change brings them together.
            if let target, all.contains(where: { $0.grade == nil && $0.term?.id == target.id }) { return nil }
            let together = all.first { $0.grade == nil && $0.term?.id == course.term?.id }
            return together ?? Self.currentAttempt(all)
        }
        .filter { (target == nil || $0.term?.id != target?.id) && seen.insert($0.id).inserted }
    }

    /// The earliest attempt still ahead, or the last failed one when there is no retake. `all` is in term order.
    private static func currentAttempt(_ all: [Course]) -> Course? { all.first { $0.grade == nil } ?? all.last }
}
