import CryptoKit
import Foundation
import SwiftData

enum BackupError: LocalizedError, Equatable {
    case unreadable
    case newerVersion(Int)
    var errorDescription: String? {
        switch self {
        case .unreadable: "This file isn't a complete Gradario backup. Nothing was changed."
        case .newerVersion: "This backup was made by a newer version of the app. Update the app, then try again. Nothing was changed."
        }
    }
}

struct BackupPreview: Equatable {
    var exportedAt: Date
    var termCount: Int
    var courseCount: Int
    var taskCount: Int
    var activeTermCode: String?
    /// Terms with an official grade screenshot.
    var receiptCount = 0
}

/// The whole backup file. Every list is required, so a truncated or foreign file is never accepted.
private struct BackupFile: Codable {
    struct Settings: Codable {
        var userName: String?
    }
    var version: Int
    var exportedAt: Date
    var settings: Settings
    var terms: [TermRecord]
    var courses: [CourseRecord]
    var slots: [SlotRecord]
    var components: [ComponentRecord]
    var cutoffs: [CutoffRecord]
    var tasks: [TaskRecord]
    var habits: [HabitRecord]
}

@MainActor
enum BackupService {
    /// Raise this when an older app could misread or lose something in the file.
    /// 2: grade receipts, prerequisites and paired labs.
    static let currentVersion = 2

    /// Every model plus the UserDefaults values in `SettingsKey`.
    static func export(_ context: ModelContext, at date: Date = .now, defaults: UserDefaults = .standard) throws -> Data {
        func records<R: BackupRecord>(_: R.Type) throws -> [R] {
            try context.fetch(FetchDescriptor<R.Model>()).map(R.init).sorted { $0.id.uuidString < $1.id.uuidString }
        }
        let file = BackupFile(
            version: currentVersion,
            exportedAt: date,
            settings: .init(userName: defaults.string(forKey: SettingsKey.userName)),
            terms: try records(TermRecord.self).sorted { ($0.year, $0.number) < ($1.year, $1.number) },
            courses: try records(CourseRecord.self),
            slots: try records(SlotRecord.self),
            components: try records(ComponentRecord.self),
            cutoffs: try records(CutoffRecord.self),
            tasks: try records(TaskRecord.self),
            habits: try records(HabitRecord.self))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(BackupDate.string(from: date))
        }
        // One odd number must not make the whole backup impossible.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(file)
    }

    /// The same for two exports of the same data, whenever they were made: the export time is left out.
    static func fingerprint(of export: Data) -> String {
        var hash = SHA256()
        // Quotes inside the user's own text are escaped, so only the real key can match.
        if let key = export.range(of: Data("\"exportedAt\" : \"".utf8)),
           let end = export[key.upperBound...].firstIndex(of: UInt8(ascii: "\"")) {
            hash.update(data: export[..<key.upperBound])
            hash.update(data: export[end...])
        } else {
            hash.update(data: export)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Writes the export to a temporary file named "Gradario-yyyy-MM-dd.json" for the share sheet.
    static func exportFile(_ context: ModelContext, defaults: UserDefaults = .standard) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "Gradario-\(Fmt.dayKey()).json")
        try export(context, defaults: defaults).write(to: url, options: .atomic)
        return url
    }

    /// Reads and validates a backup without changing anything, so the UI can confirm first.
    static func preview(_ data: Data) throws -> BackupPreview {
        let file = try read(data)
        let active = file.terms.first { $0.statusRaw == TermStatus.active.rawValue }
        return BackupPreview(exportedAt: file.exportedAt, termCount: file.terms.count, courseCount: file.courses.count,
                             taskCount: file.tasks.count,
                             activeTermCode: active.map { "Y\($0.year) T\($0.number)" },
                             receiptCount: file.terms.filter { $0.officialReceiptImageData != nil }.count)
    }

    /// Replaces everything in the store. Decodes and validates fully before deleting; rolls back on error.
    /// In the app, call it inside `RestoreGate.whileClosed`: a screen still showing a replaced object would crash.
    static func restore(_ data: Data, context: ModelContext, defaults: UserDefaults = .standard) throws {
        let file = try read(data)
        try context.commit {
            func deleteAll<M: PersistentModel>(_: M.Type) throws {
                for model in try context.fetch(FetchDescriptor<M>()) { context.delete(model) }
            }
            // Children first, so no cascade reaches an object that is already gone.
            try deleteAll(TaskItem.self)
            try deleteAll(ScheduleSlot.self)
            try deleteAll(GradeComponent.self)
            try deleteAll(GradeCutoff.self)
            try deleteAll(Course.self)
            try deleteAll(Term.self)
            try deleteAll(HabitRule.self)

            func insert<R: BackupRecord>(_ record: R) -> R.Model {
                let model = record.makeModel()
                context.insert(model)
                return model
            }
            func insertAll<R: BackupRecord>(_ records: [R]) -> [UUID: R.Model] {
                Dictionary(uniqueKeysWithValues: records.map { ($0.id, insert($0)) })
            }
            func find<M>(_ id: UUID?, in models: [UUID: M]) -> M? { id.flatMap { models[$0] } }

            let terms = insertAll(file.terms)
            let courses = insertAll(file.courses)
            let components = insertAll(file.components)
            for record in file.courses { courses[record.id]?.term = find(record.termID, in: terms) }
            for record in file.components { components[record.id]?.course = find(record.courseID, in: courses) }
            for record in file.slots { insert(record).course = find(record.courseID, in: courses) }
            for record in file.cutoffs { insert(record).course = find(record.courseID, in: courses) }
            for record in file.tasks {
                let task = insert(record)
                task.term = find(record.termID, in: terms)
                task.course = find(record.courseID, in: courses)
                task.component = find(record.componentID, in: components)
            }
            for record in file.habits { _ = insert(record) }
        }
        // The records filled in any missing prerequisites, so a later launch must not add more.
        SeedImporter.markPrerequisitesFilled(defaults)
        // Setting nil removes the key, which brings back the app's default.
        defaults.set(file.settings.userName, forKey: SettingsKey.userName)
    }

    private static func read(_ data: Data) throws -> BackupFile {
        struct Header: Decodable { var version: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            guard let date = BackupDate.date(from: try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date")
            }
            return date
        }
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        // Only the version is read first, because a newer file may not decode at all.
        guard let header = try? decoder.decode(Header.self, from: data), header.version >= 1 else { throw BackupError.unreadable }
        guard header.version <= currentVersion else { throw BackupError.newerVersion(header.version) }
        guard let file = try? decoder.decode(BackupFile.self, from: data), isValid(file) else { throw BackupError.unreadable }
        return file
    }

    /// Unique ids, exactly one active term, and every reference points at something in the file.
    private static func isValid(_ file: BackupFile) -> Bool {
        func ids<R: BackupRecord>(_ records: [R]) -> Set<UUID>? {
            let set = Set(records.map(\.id))
            return set.count == records.count ? set : nil
        }
        guard let terms = ids(file.terms), let courses = ids(file.courses), let components = ids(file.components),
              ids(file.slots) != nil, ids(file.cutoffs) != nil,
              ids(file.tasks) != nil, ids(file.habits) != nil,
              file.terms.filter({ $0.statusRaw == TermStatus.active.rawValue }).count == 1 else { return false }
        func resolves(_ references: [UUID?], in known: Set<UUID>) -> Bool { references.allSatisfy { $0.map(known.contains) ?? true } }
        return resolves(file.courses.map(\.termID), in: terms)
            && resolves(file.slots.map(\.courseID) + file.components.map(\.courseID) + file.cutoffs.map(\.courseID), in: courses)
            && resolves(file.tasks.map(\.termID), in: terms)
            && resolves(file.tasks.map(\.courseID), in: courses)
            && resolves(file.tasks.map(\.componentID), in: components)
    }
}

/// ISO 8601 in UTC with milliseconds. The milliseconds are handled as whole numbers because the
/// system formatter truncates them, so a date could drift a little on every export.
enum BackupDate {
    static func string(from date: Date) -> String {
        let total = (date.timeIntervalSince1970 * 1000).rounded()
        let seconds = (total / 1000).rounded(.down)
        let whole = Date(timeIntervalSince1970: seconds).formatted(.iso8601)
        return whole.dropLast() + String(format: ".%03dZ", Int(total - seconds * 1000))
    }

    static func date(from text: String) -> Date? {
        guard let match = text.wholeMatch(of: #/([^.]+?)(\.\d+)?(Z|[+-]\d\d:?\d\d)/#),
              let whole = try? Date(String(match.1) + String(match.3), strategy: .iso8601) else { return nil }
        let fraction = match.2.flatMap { Double("0" + $0) } ?? 0
        return Date(timeIntervalSince1970: whole.timeIntervalSince1970 + fraction)
    }
}
