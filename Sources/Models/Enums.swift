import Foundation

enum TermStatus: String, Codable, CaseIterable { case planned, active, archived }

/// `none` means no grade has been entered yet.
enum GradeStatus: String, Codable, CaseIterable {
    case none, provisional, final
    var label: String {
        switch self {
        case .none: "No grade"
        case .provisional: "Provisional"
        case .final: "Final"
        }
    }
}

/// Every grade DLSU can give. Raw values match the workbook and the backup file.
enum GradeValue: String, Codable, CaseIterable, Identifiable {
    case g40 = "4.0", g35 = "3.5", g30 = "3.0", g25 = "2.5", g20 = "2.0", g15 = "1.5", g10 = "1.0", g00 = "0.0"
    case pass = "P", fail = "F"

    var id: String { rawValue }
    /// Grade points, or nil for P and F.
    var points: Double? { Double(rawValue) }
    var isFailing: Bool { self == .g00 || self == .fail }
    init?(points: Double) { self.init(rawValue: String(format: "%.1f", points)) }

    static let numeric: [GradeValue] = [.g40, .g35, .g30, .g25, .g20, .g15, .g10, .g00]
    static let passFail: [GradeValue] = [.pass, .fail]
}

enum TaskType: String, Codable, CaseIterable, Identifiable {
    case assignment = "Assignment", quiz = "Quiz", longQuiz = "Long Quiz", project = "Project"
    case midterm = "Midterm Exam", finalExam = "Final Exam", other = "Other"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .assignment: "doc.text"
        case .quiz: "checklist"
        case .longQuiz: "list.bullet.clipboard"
        case .project: "hammer"
        case .midterm, .finalExam: "graduationcap"
        case .other: "circle.dashed"
        }
    }
}

enum SubmissionMode: String, Codable, CaseIterable, Identifiable {
    case canvas = "Canvas (Online)", online = "Other Online", faceToFace = "Face-to-Face"
    var id: String { rawValue }
}

enum ClassMode: String, Codable, CaseIterable, Identifiable {
    case online = "Online", faceToFace = "Face-to-Face"
    var id: String { rawValue }
    var shortLabel: String { self == .online ? "Online" : "F2F" }
    var symbol: String { self == .online ? "video" : "mappin.and.ellipse" }
}

/// `habit` rows appear in the Daily Check-in; `rule` rows appear in My Rules.
enum HabitKind: String, Codable, CaseIterable { case habit, rule }
