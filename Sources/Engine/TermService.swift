import Foundation
import SwiftData

// Every mutating call saves the context.

enum TermServiceError: LocalizedError, Equatable {
    case termExists(String)
    case notActive
    case emptyCode
    case invalidTerm
    case termNotEmpty
    var errorDescription: String? {
        switch self {
        case .termExists(let code): "\(code) already exists."
        case .notActive: "Only the current term can be finished."
        case .emptyCode: "Enter a course code."
        case .invalidTerm: "A term needs a year of 1 or more and a number from 1 to 3."
        case .termNotEmpty: "Only an upcoming term with no courses or tasks can be deleted."
        }
    }
}

@MainActor
enum TermService {
    static func activeTerm(in terms: [Term]) -> Term? { terms.first { $0.status == .active } }
    static func allTerms(_ context: ModelContext) throws -> [Term] {
        try context.fetch(FetchDescriptor<Term>()).sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Year/number that follows `term`: Y1 T3 → Y2 T1.
    static func following(year: Int, number: Int) -> (year: Int, number: Int) {
        number >= 3 ? (year + 1, 1) : (year, number + 1)
    }
    /// The nearest later term that isn't archived, or nil when there is none. Archived terms are skipped so
    /// that finishing a reopened old term returns to where the student really is.
    static func nextTerm(after term: Term, in terms: [Term]) -> Term? {
        terms.filter { $0.sortIndex > term.sortIndex && $0.status != .archived }.min { $0.sortIndex < $1.sortIndex }
    }
    @discardableResult
    static func addTerm(year: Int, number: Int, context: ModelContext) throws -> Term {
        guard year >= 1, (1...3).contains(number) else { throw TermServiceError.invalidTerm }
        let terms = try allTerms(context)
        if let existing = terms.first(where: { $0.year == year && $0.number == number }) {
            throw TermServiceError.termExists(existing.code)
        }
        return try context.commit {
            let term = Term(year: year, number: number, status: activeTerm(in: terms) == nil ? .active : .planned)
            context.insert(term)
            return term
        }
    }

    /// Removes a planned term that holds nothing, e.g. one added by mistake.
    static func deleteEmptyTerm(_ term: Term, context: ModelContext) throws {
        guard term.status == .planned, term.courses.isEmpty, term.tasks.isEmpty else { throw TermServiceError.termNotEmpty }
        try context.commit { context.delete(term) }
    }

    /// Marks a term that was finished on a date nobody recorded, so the app never shows a made-up one.
    static let unknownFinish = Date(timeIntervalSince1970: 0)

    /// Keeps the rule that exactly one term is active. `finishedAt` stays set while a finished term is
    /// reopened; it is how the term knows to go back to archived, not planned, when it steps aside.
    private static func makeActive(_ term: Term, among terms: [Term]) {
        for other in terms where other.id != term.id && other.status == .active {
            other.status = other.finishedAt == nil ? .planned : .archived
        }
        term.status = .active
    }

    /// Locks grades (all graded courses become Final), archives `term` with its tasks and schedule
    /// intact, and activates the next term, creating it when none exists. Returns the new active term.
    /// Courses missing from `finalGrades` keep the grade they have. All-or-nothing: rolls back on error.
    @discardableResult
    static func finishTerm(_ term: Term, finalGrades: [UUID: GradeValue], context: ModelContext) throws -> Term {
        guard term.status == .active else { throw TermServiceError.notActive }
        return try context.commit {
            for course in term.courses {
                if let grade = finalGrades[course.id] { course.grade = grade }
                setInGPA(course.inGPA, for: course) // drops a grade of the wrong kind instead of locking it
                course.gradeStatus = course.grade == nil ? .none : .final
            }
            term.status = .archived
            term.finishedAt = .now

            let terms = try allTerms(context)
            let next: Term
            if let existing = nextTerm(after: term, in: terms) {
                next = existing
            } else {
                // After the very last term, so it can never collide with one that exists.
                let last = terms.last ?? term
                let (year, number) = following(year: last.year, number: last.number)
                next = Term(year: year, number: number)
                context.insert(next)
            }
            makeActive(next, among: terms)
            return next
        }
    }
    /// Makes `term` active again (undo for finishing too early). The current active term goes
    /// back to archived if it was finished before, otherwise to planned.
    static func reactivate(_ term: Term, context: ModelContext) throws {
        try context.commit {
            // Terms seeded as archived have no finish date yet.
            if term.status == .archived && term.finishedAt == nil { term.finishedAt = unknownFinish }
            makeActive(term, among: try allTerms(context))
        }
    }

    /// Saves or replaces the official grade screenshot; nil removes it. `image` comes from `ReceiptImage.prepared`.
    static func setReceipt(_ image: Data?, for term: Term, context: ModelContext) throws {
        try context.commit {
            term.officialReceiptImageData = image
            term.officialReceiptAddedAt = image == nil ? nil : .now
        }
    }

    /// The one rule for switching In GPA: In-GPA courses take 4.0–0.0, the others P or F. Clears a grade
    /// that no longer fits and returns true if it did. Doesn't save.
    @discardableResult
    static func setInGPA(_ inGPA: Bool, for course: Course) -> Bool {
        course.inGPA = inGPA
        guard let grade = course.grade, !grade.fits(inGPA: inGPA) else { return false }
        course.grade = nil
        course.gradeStatus = .none
        return true
    }

    private static func nextSortOrder(in term: Term) -> Int { (term.courses.map(\.sortOrder).max() ?? -1) + 1 }

    private static func validCode(_ code: String) throws -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TermServiceError.emptyCode }
        return trimmed
    }

    /// Inserts standard cutoffs without saving.
    static func insertStandardCutoffs(for course: Course, context: ModelContext) {
        for (grade, minimum) in CourseEngine.standardCutoffs {
            let cutoff = GradeCutoff(grade: grade, minimum: minimum)
            context.insert(cutoff)
            cutoff.course = course
        }
    }

    /// Adds a course with standard cutoffs at the end of the term.
    @discardableResult
    static func addCourse(code: String, units: Double, inGPA: Bool, to term: Term, context: ModelContext) throws -> Course {
        let code = try validCode(code)
        return try context.commit {
            let course = Course(code: code, units: max(0, units), inGPA: inGPA)
            course.sortOrder = nextSortOrder(in: term)
            context.insert(course)
            course.term = term
            insertStandardCutoffs(for: course, context: context)
            return course
        }
    }
    /// Moves the course and its tasks.
    static func moveCourse(_ course: Course, to term: Term, context: ModelContext) throws {
        guard course.term?.id != term.id else { return }
        try context.commit {
            course.sortOrder = nextSortOrder(in: term)
            course.term = term
            for task in course.tasks { task.term = term }
        }
    }
    /// New ungraded copy (code, units, In GPA, prerequisites, paired lab, weights, cutoffs) in `term`, flagged as a retake.
    @discardableResult
    static func addRetake(of course: Course, in term: Term, context: ModelContext) throws -> Course {
        let code = try validCode(course.code)
        return try context.commit {
            let retake = Course(code: code, units: course.units, inGPA: course.inGPA)
            retake.aliases = course.aliases
            retake.syllabusNote = course.syllabusNote // the caveat travels with the copied weights
            retake.prerequisiteCodes = course.prerequisiteCodes
            retake.pairedLabCode = course.pairedLabCode
            retake.isRetake = true
            retake.sortOrder = nextSortOrder(in: term)
            context.insert(retake)
            retake.term = term
            for old in course.sortedComponents {
                let new = GradeComponent(name: old.name, weight: old.weight, expectedItems: old.expectedItems, sortOrder: old.sortOrder)
                context.insert(new)
                new.course = retake
            }
            for old in course.cutoffs {
                let new = GradeCutoff(grade: old.grade, minimum: old.minimum)
                context.insert(new)
                new.course = retake
            }
            return retake
        }
    }
    /// Tasks stay in the term without a course.
    static func deleteCourse(_ course: Course, context: ModelContext) throws {
        try context.commit {
            for task in course.tasks {
                task.component = nil
                task.course = nil
            }
            context.delete(course)
        }
    }
    static func applyStandardCutoffs(to course: Course, context: ModelContext) throws {
        try context.commit {
            for cutoff in course.cutoffs { context.delete(cutoff) }
            insertStandardCutoffs(for: course, context: context)
        }
    }
}
