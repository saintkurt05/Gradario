import Foundation
import SwiftData

// Every stored property has a default and every to-one relationship is optional, so later
// versions can add fields without breaking a store that already holds years of data.

@Model
final class Term {
    var id: UUID = UUID()
    var year: Int = 1
    var number: Int = 1
    var statusRaw: String = TermStatus.planned.rawValue
    var finishedAt: Date?
    /// Screenshot of the official grades, as a compressed JPEG (`ReceiptImage`). Kept in a file beside the store.
    @Attribute(.externalStorage) var officialReceiptImageData: Data?
    var officialReceiptAddedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Course.term) var courses: [Course] = []
    @Relationship(deleteRule: .cascade, inverse: \TaskItem.term) var tasks: [TaskItem] = []

    init(year: Int, number: Int, status: TermStatus = .planned) {
        self.year = year
        self.number = number
        self.statusRaw = status.rawValue
    }

    var code: String { "Y\(year) T\(number)" }
    var longName: String { "Year \(year), Term \(number)" }
    var sortIndex: Int { year * 10 + number }
    var status: TermStatus {
        get { TermStatus(rawValue: statusRaw) ?? .planned }
        set { statusRaw = newValue.rawValue }
    }
    var sortedCourses: [Course] { courses.sorted { ($0.sortOrder, $0.code) < ($1.sortOrder, $1.code) } }
    /// All class slots of this term's courses.
    var slots: [ScheduleSlot] { courses.flatMap(\.slots) }
}

@Model
final class Course {
    var id: UUID = UUID()
    var code: String = ""
    /// Another code for the same course, e.g. NSTP-01 for NSTPLT1.
    var aliases: String = ""
    var units: Double = 3
    var inGPA: Bool = true
    var gradeRaw: String?
    var gradeStatusRaw: String = GradeStatus.none.rawValue
    var isRetake: Bool = false
    var sortOrder: Int = 0

    var instructor: String = ""
    var section: String = ""
    var rooms: String = ""
    var email: String = ""
    var consultationTime: String = ""
    var syllabusURL: String = ""
    var zoomURL: String = ""
    /// Caveat about the weights or cutoffs, e.g. "Unconfirmed: based on an older syllabus."
    var syllabusNote: String = ""
    /// Codes of the courses that must be passed first. May name a course that isn't in the plan.
    var prerequisiteCodes: [String] = []
    /// The lecture this lab goes with, or the lab this lecture goes with. Stored on either one.
    var pairedLabCode: String?

    var term: Term?
    @Relationship(deleteRule: .cascade, inverse: \ScheduleSlot.course) var slots: [ScheduleSlot] = []
    @Relationship(deleteRule: .cascade, inverse: \GradeComponent.course) var components: [GradeComponent] = []
    @Relationship(deleteRule: .cascade, inverse: \GradeCutoff.course) var cutoffs: [GradeCutoff] = []
    /// Deleting a course keeps its tasks in the term, without a course.
    @Relationship(deleteRule: .nullify, inverse: \TaskItem.course) var tasks: [TaskItem] = []

    init(code: String, units: Double = 3, inGPA: Bool = true) {
        self.code = code
        self.units = units
        self.inGPA = inGPA
    }

    /// DLSU lab courses start with LBY.
    var isLab: Bool { code.uppercased().hasPrefix("LBY") }

    var grade: GradeValue? {
        get { gradeRaw.flatMap(GradeValue.init(rawValue:)) }
        set { gradeRaw = newValue?.rawValue }
    }
    var gradeStatus: GradeStatus {
        get { grade == nil ? .none : (GradeStatus(rawValue: gradeStatusRaw) ?? .none) }
        set { gradeStatusRaw = newValue.rawValue }
    }
    /// Units × grade points when the course counts in the GPA and has a numeric grade.
    var honorPoints: Double? {
        guard inGPA, let p = grade?.points else { return nil }
        return units * p
    }
    var sortedComponents: [GradeComponent] { components.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) } }
    var sortedCutoffs: [GradeCutoff] { cutoffs.sorted { $0.grade > $1.grade } }
    var sortedSlots: [ScheduleSlot] { slots.sorted { ($0.weekday, $0.startMinutes) < ($1.weekday, $1.startMinutes) } }
    var openTaskCount: Int { tasks.filter { !$0.isDone }.count }
}

@Model
final class ScheduleSlot {
    var id: UUID = UUID()
    /// Same numbering as Calendar: 1 = Sunday, 2 = Monday … 7 = Saturday.
    var weekday: Int = 2
    /// Minutes after midnight.
    var startMinutes: Int = 450
    var endMinutes: Int = 540
    var modeRaw: String = ClassMode.faceToFace.rawValue
    var room: String = ""
    var professor: String = ""
    var notes: String = ""
    var course: Course?

    init(weekday: Int, startMinutes: Int, endMinutes: Int, mode: ClassMode, room: String = "", professor: String = "") {
        self.weekday = weekday
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
        self.modeRaw = mode.rawValue
        self.room = room
        self.professor = professor
    }

    var mode: ClassMode {
        get { ClassMode(rawValue: modeRaw) ?? .faceToFace }
        set { modeRaw = newValue.rawValue }
    }
    var term: Term? { course?.term }
}

@Model
final class GradeComponent {
    var id: UUID = UUID()
    var name: String = ""
    /// Fraction of the course, 0…1.
    var weight: Double = 0
    /// How many graded items the syllabus promises. Nil = share the weight across items entered so far.
    var expectedItems: Int?
    var sortOrder: Int = 0
    var course: Course?
    @Relationship(deleteRule: .nullify, inverse: \TaskItem.component) var tasks: [TaskItem] = []

    init(name: String, weight: Double, expectedItems: Int? = nil, sortOrder: Int = 0) {
        self.name = name
        self.weight = weight
        self.expectedItems = expectedItems
        self.sortOrder = sortOrder
    }
}

@Model
final class GradeCutoff {
    var id: UUID = UUID()
    /// DLSU grade, 4.0…0.0.
    var grade: Double = 0
    /// Lowest percentage that earns it, as a fraction 0…1.
    var minimum: Double = 0
    var course: Course?

    init(grade: Double, minimum: Double) {
        self.grade = grade
        self.minimum = minimum
    }
}

@Model
final class TaskItem {
    var id: UUID = UUID()
    var title: String = ""
    var isDone: Bool = false
    var completedAt: Date?
    var createdAt: Date = Date()
    var typeRaw: String = TaskType.assignment.rawValue
    var submissionRaw: String = SubmissionMode.canvas.rawValue
    var dueDate: Date?
    /// False = due any time that day; true = the time in `dueDate` matters.
    var hasDueTime: Bool = false
    var canvasLink: String = ""
    var notes: String = ""
    var rawScore: Double?
    var totalScore: Double?
    /// EventKit identifier when the due date is synced to the iOS Calendar.
    var calendarEventID: String?

    var term: Term?
    var course: Course?
    var component: GradeComponent?

    init(title: String, term: Term? = nil, course: Course? = nil) {
        self.title = title
        self.term = term
        self.course = course
    }

    var type: TaskType {
        get { TaskType(rawValue: typeRaw) ?? .other }
        set { typeRaw = newValue.rawValue }
    }
    var submission: SubmissionMode {
        get { SubmissionMode(rawValue: submissionRaw) ?? .canvas }
        set { submissionRaw = newValue.rawValue }
    }
    /// Raw ÷ total as a fraction, or nil until both are valid.
    var percentage: Double? {
        guard let rawScore, let totalScore, totalScore > 0 else { return nil }
        return rawScore / totalScore
    }
}

@Model
final class HabitRule {
    var id: UUID = UUID()
    var kindRaw: String = HabitKind.habit.rawValue
    var text: String = ""
    var sortOrder: Int = 0
    /// Days this habit was ticked, as "yyyy-MM-dd". Unused for rules.
    var checkedDays: [String] = []

    init(kind: HabitKind, text: String, sortOrder: Int = 0) {
        self.kindRaw = kind.rawValue
        self.text = text
        self.sortOrder = sortOrder
    }

    var kind: HabitKind {
        get { HabitKind(rawValue: kindRaw) ?? .habit }
        set { kindRaw = newValue.rawValue }
    }
}
