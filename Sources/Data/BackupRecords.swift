import Foundation
import SwiftData

// One Codable record per model. Relationships are stored as the other object's id.
// A new stored property needs a line in each of: the record, init(model), init(from:), makeModel().
// Decoding falls back to the model's default when a field is missing, so older backups still open.

protocol BackupRecord: Codable {
    associatedtype Model: PersistentModel
    var id: UUID { get }
    init(_ model: Model)
    /// A new object with every plain property set. Relationships are linked after insertion.
    func makeModel() -> Model
}

private extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) throws -> T { try decodeIfPresent(T.self, forKey: key) ?? fallback }
}

struct TermRecord: BackupRecord {
    var id: UUID
    var year: Int
    var number: Int
    var statusRaw: String
    var finishedAt: Date?
    /// Inside the file, because a restore replaces everything and would otherwise delete the receipts.
    var officialReceiptImageData: Data?
    var officialReceiptAddedAt: Date?

    init(_ model: Term) {
        id = model.id
        year = model.year
        number = model.number
        statusRaw = model.statusRaw
        finishedAt = model.finishedAt
        officialReceiptImageData = model.officialReceiptImageData
        officialReceiptAddedAt = model.officialReceiptAddedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        year = try c.decode(Int.self, forKey: .year)
        number = try c.decode(Int.self, forKey: .number)
        statusRaw = try c.value(.statusRaw, TermStatus.planned.rawValue)
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        officialReceiptImageData = try c.decodeIfPresent(Data.self, forKey: .officialReceiptImageData)
        officialReceiptAddedAt = try c.decodeIfPresent(Date.self, forKey: .officialReceiptAddedAt)
    }

    func makeModel() -> Term {
        let model = Term(year: year, number: number)
        model.id = id
        model.statusRaw = statusRaw
        model.finishedAt = finishedAt
        model.officialReceiptImageData = officialReceiptImageData
        model.officialReceiptAddedAt = officialReceiptAddedAt
        return model
    }
}

struct CourseRecord: BackupRecord {
    var id: UUID
    var termID: UUID?
    var code: String
    var aliases: String
    var units: Double
    var inGPA: Bool
    var gradeRaw: String?
    var gradeStatusRaw: String
    var isRetake: Bool
    var sortOrder: Int
    var instructor: String
    var section: String
    var rooms: String
    var email: String
    var consultationTime: String
    var syllabusURL: String
    var zoomURL: String
    var syllabusNote: String
    var prerequisiteCodes: [String]
    var pairedLabCode: String?

    init(_ model: Course) {
        id = model.id
        termID = model.term?.id
        code = model.code
        aliases = model.aliases
        units = model.units
        inGPA = model.inGPA
        gradeRaw = model.gradeRaw
        gradeStatusRaw = model.gradeStatusRaw
        isRetake = model.isRetake
        sortOrder = model.sortOrder
        instructor = model.instructor
        section = model.section
        rooms = model.rooms
        email = model.email
        consultationTime = model.consultationTime
        syllabusURL = model.syllabusURL
        zoomURL = model.zoomURL
        syllabusNote = model.syllabusNote
        prerequisiteCodes = model.prerequisiteCodes
        pairedLabCode = model.pairedLabCode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        termID = try c.decodeIfPresent(UUID.self, forKey: .termID)
        code = try c.decode(String.self, forKey: .code)
        aliases = try c.value(.aliases, "")
        units = try c.value(.units, 3)
        inGPA = try c.value(.inGPA, true)
        gradeRaw = try c.decodeIfPresent(String.self, forKey: .gradeRaw)
        gradeStatusRaw = try c.value(.gradeStatusRaw, GradeStatus.none.rawValue)
        isRetake = try c.value(.isRetake, false)
        sortOrder = try c.value(.sortOrder, 0)
        instructor = try c.value(.instructor, "")
        section = try c.value(.section, "")
        rooms = try c.value(.rooms, "")
        email = try c.value(.email, "")
        consultationTime = try c.value(.consultationTime, "")
        syllabusURL = try c.value(.syllabusURL, "")
        zoomURL = try c.value(.zoomURL, "")
        syllabusNote = try c.value(.syllabusNote, "")
        // Missing = made before prerequisites existed, so the known ones are filled in. An empty list was cleared on purpose.
        prerequisiteCodes = try c.value(.prerequisiteCodes, PrerequisiteRippleEngine.knownPrerequisites(code: code, aliases: aliases))
        pairedLabCode = try c.decodeIfPresent(String.self, forKey: .pairedLabCode)
    }

    func makeModel() -> Course {
        let model = Course(code: code)
        model.id = id
        model.aliases = aliases
        model.units = units
        model.inGPA = inGPA
        model.gradeRaw = gradeRaw
        model.gradeStatusRaw = gradeStatusRaw
        model.isRetake = isRetake
        model.sortOrder = sortOrder
        model.instructor = instructor
        model.section = section
        model.rooms = rooms
        model.email = email
        model.consultationTime = consultationTime
        model.syllabusURL = syllabusURL
        model.zoomURL = zoomURL
        model.syllabusNote = syllabusNote
        model.prerequisiteCodes = prerequisiteCodes
        model.pairedLabCode = pairedLabCode
        return model
    }
}

struct SlotRecord: BackupRecord {
    var id: UUID
    var courseID: UUID?
    var weekday: Int
    var startMinutes: Int
    var endMinutes: Int
    var modeRaw: String
    var room: String
    var professor: String
    var notes: String

    init(_ model: ScheduleSlot) {
        id = model.id
        courseID = model.course?.id
        weekday = model.weekday
        startMinutes = model.startMinutes
        endMinutes = model.endMinutes
        modeRaw = model.modeRaw
        room = model.room
        professor = model.professor
        notes = model.notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        courseID = try c.decodeIfPresent(UUID.self, forKey: .courseID)
        weekday = try c.value(.weekday, 2)
        startMinutes = try c.value(.startMinutes, 450)
        endMinutes = try c.value(.endMinutes, 540)
        modeRaw = try c.value(.modeRaw, ClassMode.faceToFace.rawValue)
        room = try c.value(.room, "")
        professor = try c.value(.professor, "")
        notes = try c.value(.notes, "")
    }

    func makeModel() -> ScheduleSlot {
        let model = ScheduleSlot(weekday: weekday, startMinutes: startMinutes, endMinutes: endMinutes, mode: .faceToFace)
        model.id = id
        model.modeRaw = modeRaw
        model.room = room
        model.professor = professor
        model.notes = notes
        return model
    }
}

struct ComponentRecord: BackupRecord {
    var id: UUID
    var courseID: UUID?
    var name: String
    var weight: Double
    var expectedItems: Int?
    var sortOrder: Int

    init(_ model: GradeComponent) {
        id = model.id
        courseID = model.course?.id
        name = model.name
        weight = model.weight
        expectedItems = model.expectedItems
        sortOrder = model.sortOrder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        courseID = try c.decodeIfPresent(UUID.self, forKey: .courseID)
        name = try c.value(.name, "")
        weight = try c.value(.weight, 0)
        expectedItems = try c.decodeIfPresent(Int.self, forKey: .expectedItems)
        sortOrder = try c.value(.sortOrder, 0)
    }

    func makeModel() -> GradeComponent {
        let model = GradeComponent(name: name, weight: weight)
        model.id = id
        model.expectedItems = expectedItems
        model.sortOrder = sortOrder
        return model
    }
}

struct CutoffRecord: BackupRecord {
    var id: UUID
    var courseID: UUID?
    var grade: Double
    var minimum: Double

    init(_ model: GradeCutoff) {
        id = model.id
        courseID = model.course?.id
        grade = model.grade
        minimum = model.minimum
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        courseID = try c.decodeIfPresent(UUID.self, forKey: .courseID)
        grade = try c.value(.grade, 0)
        minimum = try c.value(.minimum, 0)
    }

    func makeModel() -> GradeCutoff {
        let model = GradeCutoff(grade: grade, minimum: minimum)
        model.id = id
        return model
    }
}

struct TaskRecord: BackupRecord {
    var id: UUID
    var termID: UUID?
    var courseID: UUID?
    var componentID: UUID?
    var title: String
    var isDone: Bool
    var completedAt: Date?
    var createdAt: Date
    var typeRaw: String
    var submissionRaw: String
    var dueDate: Date?
    var hasDueTime: Bool
    var canvasLink: String
    var notes: String
    var rawScore: Double?
    var totalScore: Double?
    var calendarEventID: String?

    init(_ model: TaskItem) {
        id = model.id
        termID = model.term?.id
        courseID = model.course?.id
        componentID = model.component?.id
        title = model.title
        isDone = model.isDone
        completedAt = model.completedAt
        createdAt = model.createdAt
        typeRaw = model.typeRaw
        submissionRaw = model.submissionRaw
        dueDate = model.dueDate
        hasDueTime = model.hasDueTime
        canvasLink = model.canvasLink
        notes = model.notes
        rawScore = model.rawScore
        totalScore = model.totalScore
        calendarEventID = model.calendarEventID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        termID = try c.decodeIfPresent(UUID.self, forKey: .termID)
        courseID = try c.decodeIfPresent(UUID.self, forKey: .courseID)
        componentID = try c.decodeIfPresent(UUID.self, forKey: .componentID)
        title = try c.value(.title, "")
        isDone = try c.value(.isDone, false)
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        createdAt = try c.value(.createdAt, .now)
        typeRaw = try c.value(.typeRaw, TaskType.assignment.rawValue)
        submissionRaw = try c.value(.submissionRaw, SubmissionMode.canvas.rawValue)
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        hasDueTime = try c.value(.hasDueTime, false)
        canvasLink = try c.value(.canvasLink, "")
        notes = try c.value(.notes, "")
        rawScore = try c.decodeIfPresent(Double.self, forKey: .rawScore)
        totalScore = try c.decodeIfPresent(Double.self, forKey: .totalScore)
        calendarEventID = try c.decodeIfPresent(String.self, forKey: .calendarEventID)
    }

    func makeModel() -> TaskItem {
        let model = TaskItem(title: title)
        model.id = id
        model.isDone = isDone
        model.completedAt = completedAt
        model.createdAt = createdAt
        model.typeRaw = typeRaw
        model.submissionRaw = submissionRaw
        model.dueDate = dueDate
        model.hasDueTime = hasDueTime
        model.canvasLink = canvasLink
        model.notes = notes
        model.rawScore = rawScore
        model.totalScore = totalScore
        model.calendarEventID = calendarEventID
        return model
    }
}

struct HabitRecord: BackupRecord {
    var id: UUID
    var kindRaw: String
    var text: String
    var sortOrder: Int
    var checkedDays: [String]

    init(_ model: HabitRule) {
        id = model.id
        kindRaw = model.kindRaw
        text = model.text
        sortOrder = model.sortOrder
        checkedDays = model.checkedDays
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kindRaw = try c.value(.kindRaw, HabitKind.habit.rawValue)
        text = try c.value(.text, "")
        sortOrder = try c.value(.sortOrder, 0)
        checkedDays = try c.value(.checkedDays, [])
    }

    func makeModel() -> HabitRule {
        let model = HabitRule(kind: .habit, text: text)
        model.id = id
        model.kindRaw = kindRaw
        model.sortOrder = sortOrder
        model.checkedDays = checkedDays
        return model
    }
}
