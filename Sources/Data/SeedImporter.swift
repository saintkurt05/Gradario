import Foundation
import SwiftData

@MainActor
enum SeedImporter {
    /// The owner's own data, which stays out of Git, then the invented sample data that comes with the source code.
    nonisolated static let resources = ["seed.personal", "seed"]
    nonisolated static let sampleOnly = ["seed"]

    /// Imports the first of `resources` that is in the app, only when the store has no terms.
    /// Safe to call on every launch.
    static func seedIfNeeded(_ context: ModelContext, defaults: UserDefaults = .standard, from resources: [String] = resources) throws {
        guard try context.fetchCount(FetchDescriptor<Term>()) == 0 else {
            // If this fails, nothing changed and the next launch tries again. It must never keep the app from opening.
            try? fillPrerequisitesOnce(context, defaults: defaults)
            return
        }
        // The bundle holding the app code, which also works in hosted tests.
        let bundle = Bundle(for: BundleToken.self)
        guard let url = resources.lazy.compactMap({ bundle.url(forResource: $0, withExtension: "json") }).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        try importSeed(Data(contentsOf: url), context: context)
        markPrerequisitesFilled(defaults)
    }

    private static let prerequisitesFilledKey = "seed.prerequisitesFilled"
    static func markPrerequisitesFilled(_ defaults: UserDefaults = .standard) { defaults.set(true, forKey: prerequisitesFilledKey) }

    /// Stores made before prerequisites existed get the known ones, once, so any that are cleared later stay cleared.
    static func fillPrerequisitesOnce(_ context: ModelContext, defaults: UserDefaults) throws {
        guard !defaults.bool(forKey: prerequisitesFilledKey) else { return }
        try context.commit {
            for course in try context.fetch(FetchDescriptor<Course>()) where course.prerequisiteCodes.isEmpty {
                let known = PrerequisiteRippleEngine.knownPrerequisites(code: course.code, aliases: course.aliases)
                if !known.isEmpty { course.prerequisiteCodes = known }
            }
        }
        markPrerequisitesFilled(defaults)
    }

    /// All or nothing: any bad value rolls the whole import back.
    static func importSeed(_ data: Data, context: ModelContext) throws {
        let seed = try JSONDecoder().decode(Seed.self, from: data)
        guard let activeIndex = seed.terms.firstIndex(where: { $0.code == seed.activeTerm }) else {
            throw SeedError.badValue(seed.activeTerm)
        }
        try context.commit {
            for (index, item) in seed.terms.enumerated() {
                let status: TermStatus = index < activeIndex ? .archived : index == activeIndex ? .active : .planned
                let (year, number) = try parse(item.code)
                let term = Term(year: year, number: number, status: status)
                context.insert(term)
                for (order, course) in item.courses.enumerated() {
                    try insert(course, order: order, term: term, context: context)
                }
            }
        }
    }

    private static func insert(_ item: Seed.CourseItem, order: Int, term: Term, context: ModelContext) throws {
        let course = Course(code: item.code, units: item.units, inGPA: item.inGPA)
        course.aliases = item.aliases
        course.sortOrder = order
        course.instructor = item.instructor
        course.section = item.section
        course.rooms = item.rooms
        course.email = item.email
        course.consultationTime = item.consultationTime
        course.syllabusURL = item.syllabusURL
        course.zoomURL = item.zoomURL
        course.syllabusNote = item.syllabusNote
        course.prerequisiteCodes = PrerequisiteRippleEngine.knownPrerequisites(code: item.code, aliases: item.aliases)
        if let raw = item.grade {
            course.grade = try value(raw, GradeValue.init(rawValue:))
            course.gradeStatus = try value(item.status ?? "", { ["Final": .final, "Provisional": .provisional][$0] })
        }
        context.insert(course)
        course.term = term

        for (index, part) in item.components.enumerated() {
            let component = GradeComponent(name: part.name, weight: part.weight, expectedItems: part.expectedItems, sortOrder: index)
            context.insert(component)
            component.course = course
        }
        if item.cutoffs.isEmpty { TermService.insertStandardCutoffs(for: course, context: context) }
        for part in item.cutoffs {
            let cutoff = GradeCutoff(grade: part.grade, minimum: part.minimum)
            context.insert(cutoff)
            cutoff.course = course
        }
        for part in item.slots {
            // A slot names a professor only when it isn't the course's instructor.
            let professor = part.professor == item.instructor ? "" : part.professor
            let slot = ScheduleSlot(weekday: part.weekday, startMinutes: part.start, endMinutes: part.end,
                                    mode: try value(part.mode, ClassMode.init(rawValue:)), room: part.room, professor: professor)
            slot.notes = part.notes
            context.insert(slot)
            slot.course = course
        }
    }

    private static func value<T>(_ raw: String, _ make: (String) -> T?) throws -> T {
        guard let result = make(raw) else { throw SeedError.badValue(raw) }
        return result
    }

    /// "Y1 T2" → (1, 2)
    private static func parse(_ code: String) throws -> (Int, Int) {
        guard let match = code.wholeMatch(of: #/Y(\d+) T(\d+)/#), let year = Int(match.1), let number = Int(match.2) else {
            throw SeedError.badValue(code)
        }
        return (year, number)
    }
}

private final class BundleToken {}

enum SeedError: LocalizedError {
    case badValue(String)
    var errorDescription: String? {
        switch self {
        case .badValue(let value): "The starting data has a value the app doesn't understand: \(value)"
        }
    }
}

/// Shape of seed.json, and of seed.personal.json as Scripts/generate_seed.py writes it.
private struct Seed: Decodable {
    var activeTerm: String
    var terms: [TermItem]

    struct TermItem: Decodable {
        var code: String
        var courses: [CourseItem]
    }
    struct CourseItem: Decodable {
        var code, aliases: String
        var units: Double
        var inGPA: Bool
        var grade, status: String?
        var instructor, section, rooms, email, consultationTime, syllabusURL, zoomURL, syllabusNote: String
        var components: [Component]
        var cutoffs: [Cutoff]
        var slots: [Slot]
    }
    struct Component: Decodable {
        var name: String
        var weight: Double
        var expectedItems: Int?
    }
    struct Cutoff: Decodable { var grade, minimum: Double }
    struct Slot: Decodable {
        var weekday, start, end: Int
        var mode, room, professor, notes: String
    }
}
