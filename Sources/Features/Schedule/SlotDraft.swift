import Foundation
import SwiftData

/// Value copy of one class being edited, or of one or more new classes.
struct SlotDraft: Equatable, Identifiable {
    enum CourseChoice: Hashable { case none, new, existing(PersistentIdentifier) }
    struct Day: Equatable {
        var mode: ClassMode
        var room = ""
    }

    let id = UUID()
    /// Nil when adding.
    let slotID: PersistentIdentifier?
    let termID: PersistentIdentifier
    var choice: CourseChoice
    var newCourse = NewCourseDraft()
    /// Keyed by weekday. Exactly one entry when editing.
    var days: [Int: Day] = [:]
    var start = 450
    var end = 540
    var professor = ""
    var notes = ""

    init(newIn term: Term, course: Course? = nil) {
        slotID = nil
        termID = term.persistentModelID
        choice = course.map { .existing($0.persistentModelID) } ?? (term.courses.isEmpty ? .new : .none)
        professor = course?.instructor ?? ""
    }

    init?(_ slot: ScheduleSlot) {
        guard let course = slot.course, let term = course.term else { return nil }
        slotID = slot.persistentModelID
        termID = term.persistentModelID
        choice = .existing(course.persistentModelID)
        days = [slot.weekday: Day(mode: slot.mode, room: slot.room)]
        start = slot.startMinutes
        end = slot.endMinutes
        professor = slot.effectiveProfessor
        notes = slot.notes
    }

    var isNew: Bool { slotID == nil }
    var sortedDays: [Int] { days.keys.sorted { ScheduleTime.dayOrder($0) < ScheduleTime.dayOrder($1) } }

    var problem: String? {
        switch choice {
        case .none: return "Choose a course to save."
        case .new: if let p = newCourse.problem { return p }
        case .existing: break
        }
        if days.isEmpty { return "Pick at least one day to save." }
        if end <= start { return "The end time must be after the start time." }
        return nil
    }

    /// Moves the start and keeps the class length (90 minutes unless changed).
    mutating func moveStart(to minutes: Int) {
        let length = end > start ? end - start : 90
        start = minutes
        end = min(minutes + length, 1439)
    }

    mutating func toggle(_ weekday: Int) {
        if days[weekday] != nil { days[weekday] = nil } else { days[weekday] = Day(mode: Self.usualMode(weekday)) }
    }
    /// A common DLSU week: the first meeting (Mon/Tue) is online, the second is on campus.
    private static func usualMode(_ weekday: Int) -> ClassMode { weekday == 2 || weekday == 3 ? .online : .faceToFace }
}

extension ScheduleSlot {
    /// `professor` is only set when it differs from the course's.
    var effectiveProfessor: String { professor.isEmpty ? course?.instructor ?? "" : professor }
}

enum ScheduleTime {
    /// DLSU class periods, minutes after midnight.
    static let presets: [(start: Int, end: Int)] = [
        (450, 540), (555, 645), (660, 750), (765, 855), (870, 960), (975, 1065), (1080, 1170)
    ]
    /// Monday first, Sunday last.
    static func dayOrder(_ weekday: Int) -> Int { weekday == 1 ? 8 : weekday }
    static let week = [2, 3, 4, 5, 6, 7, 1]

    static func overlaps(_ aStart: Int, _ aEnd: Int, _ bStart: Int, _ bEnd: Int) -> Bool { aStart < bEnd && bStart < aEnd }

    /// 105 → "1 h 45 min"
    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return [h > 0 ? "\(h) h" : nil, m > 0 ? "\(m) min" : nil].compactMap { $0 }.joined(separator: " ")
    }
}
