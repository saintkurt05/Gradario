import SwiftData
import XCTest
@testable import KurtsTracker

@MainActor
final class BackupTests: EngineTestCase {
    /// Seed data plus one object using every optional field and relationship.
    private func fillStore() throws {
        try seed()
        let stt = try course("STT101A")
        stt.zoomURL = "https://example.com/meeting"
        stt.isRetake = true
        stt.sortedComponents[0].expectedItems = 5
        stt.slots[0].notes = "Bring calculator"
        stt.pairedLabCode = "LBYSTT1"
        let task = addTask("Quiz 1 “é”", to: stt, component: stt.sortedComponents[0], raw: 17.5, total: 20)
        task.isDone = true
        task.completedAt = Date(timeIntervalSince1970: 1_790_000_000.123456)
        task.dueDate = Date(timeIntervalSince1970: 1_790_000_100.999)
        task.hasDueTime = true
        task.type = .longQuiz
        task.submission = .faceToFace
        task.canvasLink = "https://example.com/task"
        task.notes = "Line 1\nLine 2"
        task.calendarEventID = "event-1"
        let loose = TaskItem(title: "No course", term: nil)
        context.insert(loose)
        loose.term = try term("Y1 T1")
        let habit = HabitRule(kind: .rule, text: "Sleep early", sortOrder: 2)
        habit.checkedDays = ["2026-12-30", "2026-12-28", "2026-12-29"]
        context.insert(habit)
        try TermService.finishTerm(term("Y1 T2"), finalGrades: [:], context: context)
        let old = try term("Y1 T1")
        old.officialReceiptImageData = Data([0xFF, 0xD8, 0x00, 0x7F])
        old.officialReceiptAddedAt = Date(timeIntervalSince1970: 1_790_000_200.25)
        defaults.set("Sam A", forKey: SettingsKey.userName)
    }

    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    /// Everything except the export time.
    private func content(_ data: Data) throws -> NSDictionary {
        var object = try json(data)
        object["exportedAt"] = nil
        return object as NSDictionary
    }
    private func edited(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try json(data)
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    func testRoundTripIntoFreshStore() throws {
        try fillStore()
        let first = try BackupService.export(context, defaults: defaults)
        defaults.removeObject(forKey: SettingsKey.userName)

        let other = try AppStore.makeContainer(inMemory: true)
        try BackupService.restore(first, context: other.mainContext, defaults: defaults)
        XCTAssertEqual(try content(BackupService.export(other.mainContext, defaults: defaults)), try content(first))
        XCTAssertEqual(defaults.string(forKey: SettingsKey.userName), "Sam A")

        let task = try XCTUnwrap(other.mainContext.fetch(FetchDescriptor<TaskItem>()).first { $0.course != nil })
        XCTAssertEqual(task.course?.code, "STT101A")
        XCTAssertEqual(task.component?.course?.code, "STT101A")
        XCTAssertEqual(task.calendarEventID, "event-1")
        XCTAssertEqual(try XCTUnwrap(task.completedAt).timeIntervalSince1970, 1_790_000_000.123, accuracy: 0.0005)
        XCTAssertEqual(GradeEngine.summary(terms: try TermService.allTerms(other.mainContext)).cgpa, 3.258)
    }

    func testRestoreReplacesExistingData() throws {
        try fillStore()
        let backup = try BackupService.export(context, defaults: defaults)
        try TermService.deleteCourse(course("SCPROG1"), context: context)
        addTask("Extra", to: try course("SCDATAM"))
        try BackupService.restore(backup, context: context, defaults: defaults)
        XCTAssertEqual(try content(BackupService.export(context, defaults: defaults)), try content(backup))
        XCTAssertEqual(try count(Course.self), 75)
        XCTAssertEqual(try count(GradeCutoff.self), 600)
    }

    /// Fails if a model gains a stored property that the backup doesn't carry.
    func testEveryStoredPropertyIsBackedUp() throws {
        try fillStore()
        let file = try json(BackupService.export(context, defaults: defaults))
        let lists = ["Term": "terms", "Course": "courses", "ScheduleSlot": "slots", "GradeComponent": "components", "GradeCutoff": "cutoffs",
                     "TaskItem": "tasks", "HabitRule": "habits"]
        let entities = Schema(versionedSchema: SchemaV1.self).entities
        XCTAssertEqual(Set(entities.map(\.name)), Set(lists.keys))
        for entity in entities {
            let rows = try XCTUnwrap(file[XCTUnwrap(lists[entity.name])] as? [[String: Any]])
            let keys = Set(rows.flatMap(\.keys))
            for attribute in entity.attributes { XCTAssertTrue(keys.contains(attribute.name), "\(entity.name).\(attribute.name)") }
            for relation in entity.relationships where relation.isToOneRelationship {
                XCTAssertTrue(keys.contains(relation.name + "ID"), "\(entity.name).\(relation.name)")
            }
        }
    }

    func testPreviewAndFile() throws {
        try fillStore()
        let url = try BackupService.exportFile(context, defaults: defaults)
        XCTAssertEqual(url.lastPathComponent, "Gradario-\(Fmt.dayKey()).json")
        let preview = try BackupService.preview(Data(contentsOf: url))
        XCTAssertEqual(preview.termCount, 12)
        XCTAssertEqual(preview.courseCount, 75)
        XCTAssertEqual(preview.taskCount, 2)
        XCTAssertEqual(preview.activeTermCode, "Y1 T3")
        XCTAssertEqual(preview.exportedAt.timeIntervalSinceNow, 0, accuracy: 60)
    }

    func testBadBackupsChangeNothing() throws {
        try fillStore()
        let good = try BackupService.export(context, defaults: defaults)
        func rows(_ object: [String: Any], _ key: String) -> [[String: Any]] { object[key] as? [[String: Any]] ?? [] }
        func editingRows(_ key: String, _ change: (inout [[String: Any]]) -> Void) throws -> Data {
            try edited(good) { var list = rows($0, key); change(&list); $0[key] = list }
        }
        let bad: [(String, Data, BackupError)] = [
            ("empty", Data(), .unreadable),
            ("not JSON", Data("hello".utf8), .unreadable),
            ("other JSON", Data("{\"version\": 1}".utf8), .unreadable),
            ("cut short", good.prefix(good.count / 2), .unreadable),
            ("newer", try edited(good) { $0["version"] = 99; $0["terms"] = "changed shape" }, .newerVersion(99)),
            ("missing list", try edited(good) { $0["tasks"] = nil }, .unreadable),
            ("no terms", try editingRows("terms") { $0 = [] }, .unreadable),
            ("no active term", try editingRows("terms") { for i in $0.indices { $0[i]["statusRaw"] = "planned" } }, .unreadable),
            ("two active terms", try editingRows("terms") { $0[0]["statusRaw"] = "active" }, .unreadable),
            ("dangling course", try editingRows("slots") { $0[0]["courseID"] = UUID().uuidString }, .unreadable),
            ("dangling task term", try editingRows("tasks") { $0[0]["termID"] = UUID().uuidString }, .unreadable),
            ("dangling task component", try editingRows("tasks") { $0[0]["componentID"] = UUID().uuidString }, .unreadable),
            ("duplicate id", try editingRows("courses") { $0.append($0[0]) }, .unreadable),
            ("bad date", try editingRows("tasks") { $0[0]["createdAt"] = "yesterday" }, .unreadable)
        ]
        for (name, data, error) in bad {
            XCTAssertThrowsError(try BackupService.preview(data), name) { XCTAssertEqual($0 as? BackupError, error, name) }
            XCTAssertThrowsError(try BackupService.restore(data, context: context, defaults: defaults), name) { XCTAssertEqual($0 as? BackupError, error, name) }
            XCTAssertEqual(try content(BackupService.export(context, defaults: defaults)), try content(good), name)
        }
        XCTAssertNotNil(BackupError.newerVersion(99).errorDescription)
    }

    func testMissingFieldsUseDefaults() throws {
        try fillStore()
        let old = try edited(BackupService.export(context, defaults: defaults)) { file in
            file["settings"] = [String: Any]()
            var courses = file["courses"] as? [[String: Any]] ?? []
            for i in courses.indices { courses[i]["zoomURL"] = nil; courses[i]["isRetake"] = nil }
            file["courses"] = courses
        }
        try BackupService.restore(old, context: context, defaults: defaults)
        XCTAssertEqual(try course("STT101A").zoomURL, "")
        XCTAssertFalse(try course("STT101A").isRetake)
        XCTAssertNil(defaults.object(forKey: SettingsKey.userName))
    }

    func testDatesAreStable() {
        for time in [0, 1_790_000_000.123, 1_790_000_000.9996, 1_234_567_890.001, -1.5, 4_102_444_800] {
            let text = BackupDate.string(from: Date(timeIntervalSince1970: time))
            let date = BackupDate.date(from: text)
            XCTAssertEqual(date?.timeIntervalSince1970 ?? .nan, time, accuracy: 0.0006, text)
            XCTAssertEqual(date.map(BackupDate.string(from:)), text)
        }
        XCTAssertEqual(BackupDate.date(from: "2026-12-30T08:00:00+08:00"), BackupDate.date(from: "2026-12-30T00:00:00.000Z"))
        XCTAssertNil(BackupDate.date(from: "2026-12-30"))
    }
}
