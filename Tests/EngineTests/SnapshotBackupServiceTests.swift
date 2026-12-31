import SwiftData
import XCTest
@testable import KurtsTracker

@MainActor
final class SnapshotBackupServiceTests: EngineTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        try await super.tearDown()
    }

    private func day(_ offset: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(offset) * 86_400) }
    private func names(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path()).sorted() }
    private func wait(for backup: SnapshotBackupService) async throws {
        for _ in 0..<200 where backup.isSavingToFolder { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(backup.isSavingToFolder)
    }

    func testKeepsOneFileADayAndTheLastTwelve() throws {
        let folder = BackupFolder(directory: root, installID: "aaa")
        for offset in 0..<15 { try folder.saveDaily(Data("\(offset)".utf8), on: day(offset)) }
        try folder.saveDaily(Data("again".utf8), on: day(14))
        let copies = folder.copies()
        XCTAssertEqual(copies.count, 12)
        XCTAssertEqual(try Data(contentsOf: copies[0].url), Data("again".utf8))
        XCTAssertEqual(try Data(contentsOf: copies[11].url), Data("3".utf8))
    }

    func testNeverTouchesFilesItDidNotMake() throws {
        let old = BackupFolder(directory: root, installID: "old")
        try old.saveDaily(Data("precious".utf8), on: day(0))
        let manual = root.appending(path: "Gradario-2026-12-30.json")
        try Data("manual".utf8).write(to: manual)
        let new = BackupFolder(directory: root, installID: "new")
        for offset in 0..<15 { try new.saveDaily(Data("fresh".utf8), on: day(offset)) }
        XCTAssertEqual(try Data(contentsOf: old.copies()[0].url), Data("precious".utf8))
        XCTAssertEqual(try Data(contentsOf: manual), Data("manual".utf8))
        XCTAssertEqual(new.copies().count, 12)
    }

    func testSafetyCopiesHaveTheirOwnLimit() throws {
        let folder = BackupFolder(directory: root, installID: "aaa")
        try folder.saveDaily(Data(), on: day(0))
        for offset in 0..<5 { try folder.saveBeforeRestore(Data(), on: day(0).addingTimeInterval(Double(offset))) }
        XCTAssertEqual(folder.copies().filter(\.isBeforeRestore).count, 3)
        XCTAssertEqual(folder.copies().filter { !$0.isBeforeRestore }.count, 1)
    }

    func testSavesOnlyWhenSomethingChangedAndCanBeRestored() throws {
        try seed()
        let backup = SnapshotBackupService(defaults: defaults, directory: root)
        backup.run(context)
        let first = try XCTUnwrap(backup.localDate)
        backup.run(context)
        XCTAssertEqual(backup.localDate, first)
        try course("SCPROG1").instructor = "Someone"
        backup.run(context)
        XCTAssertNotEqual(backup.localDate, first)

        let data = try Data(contentsOf: backup.local.copies()[0].url)
        try course("SCPROG1").instructor = "Wrong"
        try BackupService.restore(data, context: context, defaults: defaults)
        XCTAssertEqual(try course("SCPROG1").instructor, "Someone")
        XCTAssertEqual(try count(Course.self), 75)
    }

    func testChosenFolder() async throws {
        try seed()
        let folder = root.appending(path: "Cloud", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backup = SnapshotBackupService(defaults: defaults, directory: root.appending(path: "Local"))
        try backup.chooseFolder(folder, context: context)
        try await wait(for: backup)
        XCTAssertNil(backup.folderProblem)
        XCTAssertNotNil(backup.folderDate)
        let file = try XCTUnwrap(names(folder).first)
        XCTAssertEqual(try BackupService.preview(Data(contentsOf: folder.appending(path: file))).courseCount, 75)

        // A deleted copy is written again even though nothing changed.
        try FileManager.default.removeItem(at: folder.appending(path: file))
        backup.run(context)
        try await wait(for: backup)
        XCTAssertEqual(try names(folder).count, 1)
        XCTAssertEqual(try BackupService.preview(Data(contentsOf: folder.appending(path: names(folder)[0]))).courseCount, 75)

        // A missing folder is reported, remembered, and not recreated.
        try FileManager.default.removeItem(at: folder)
        backup.run(context)
        try await wait(for: backup)
        XCTAssertNotNil(backup.folderProblem)
        XCTAssertNotNil(SnapshotBackupService(defaults: defaults, directory: root).folderProblem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path()))
        backup.forgetFolder()
        XCTAssertNil(backup.folderName)
        XCTAssertNil(backup.folderProblem)
    }

    // MARK: Names and kinds

    /// Local time, like the file names.
    private func date(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second)))
    }
    private func put(_ name: String, _ text: String, in folder: URL, modified: Date? = nil) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path(percentEncoded: false)) }
    }
    private func text(_ copy: BackupFolder.Copy) throws -> String { String(decoding: try Data(contentsOf: copy.url), as: UTF8.self) }

    func testFileNames() throws {
        let folder = BackupFolder(directory: root, installID: "a1b2c3")
        let time = try date(30, 22, 59, 41)
        try folder.save(Data("1".utf8), kind: .automatic, on: time)
        try folder.save(Data("2".utf8), kind: .termLock, on: time)
        try folder.save(Data("3".utf8), kind: .manual, on: time)
        try folder.save(Data("4".utf8), kind: .manual, on: time)
        try folder.save(Data("5".utf8), kind: .beforeRestore, on: time)
        XCTAssertEqual(try names(root), [
            "Gradario-2026-12-30_2259-a1b2c3.json",
            "Gradario-2026-12-30_2259-before-restore-5-a1b2c3.json",
            "Gradario-2026-12-30_2259-manual-3-a1b2c3.json",
            "Gradario-2026-12-30_2259-manual-4-a1b2c3.json",
            "Gradario-2026-12-30_2259-termlock-2-a1b2c3.json"
        ])
        XCTAssertEqual(try folder.copies().map(text), ["5", "4", "3", "2", "1"])
        XCTAssertEqual(folder.copies().map(\.kind), [.beforeRestore, .manual, .manual, .termLock, .automatic])
        XCTAssertEqual(folder.copies().map(\.savedAt), Array(repeating: try date(30, 22, 59), count: 5))
        XCTAssertTrue(BackupFolder(directory: root, installID: "b1b2c3").copies().isEmpty)
    }

    func testAutomaticCopyReplacesOnlyThatDaysAutomaticCopy() throws {
        let folder = BackupFolder(directory: root, installID: "aaa")
        try folder.save(Data("yesterday".utf8), kind: .automatic, on: date(29, 9, 0))
        try folder.save(Data("morning".utf8), kind: .automatic, on: date(30, 9, 0))
        try folder.save(Data("mine".utf8), kind: .manual, on: date(30, 10, 0))
        try folder.save(Data("locked".utf8), kind: .termLock, on: date(30, 11, 0))
        try folder.save(Data("evening".utf8), kind: .automatic, on: date(30, 21, 0))
        try folder.save(Data("same minute".utf8), kind: .automatic, on: date(30, 21, 0, 30))
        XCTAssertEqual(try folder.copies().map(text), ["same minute", "locked", "mine", "yesterday"])
    }

    func testEachKindHasItsOwnLimit() throws {
        let folder = BackupFolder(directory: root, installID: "aaa")
        func kept(_ kind: BackupFolder.Copy.Kind) throws -> [String] { try folder.copies().filter { $0.kind == kind }.map(text) }
        for i in 0..<14 { try folder.save(Data("a\(i)".utf8), kind: .automatic, on: date(1 + i, 8, 0)) }
        for i in 0..<14 { try folder.save(Data("t\(i)".utf8), kind: .termLock, on: date(1 + i, 9, 0)) }
        for i in 0..<4 { try folder.save(Data("r\(i)".utf8), kind: .beforeRestore, on: date(20, 8, 0, i)) }
        for i in 0..<15 { try folder.save(Data("m\(i)".utf8), kind: .manual, on: date(21, 8, i)) }
        XCTAssertEqual(try kept(.automatic), (2...13).reversed().map { "a\($0)" })
        XCTAssertEqual(try kept(.termLock), (2...13).reversed().map { "t\($0)" })
        XCTAssertEqual(try kept(.manual), ["m14", "m13", "m12", "m11", "m10"])
        XCTAssertEqual(try kept(.beforeRestore), ["r3", "r2", "r1"])
    }

    /// The clock was wrong once: the copies from the "future" must not push out the one just made.
    func testNewCopySurvivesOlderFilesWithLaterDates() throws {
        let folder = BackupFolder(directory: root, installID: "aaa")
        for i in 0..<12 { try folder.save(Data("future".utf8), kind: .automatic, on: date(10 + i, 8, 0)) }
        try folder.save(Data("now".utf8), kind: .automatic, on: date(1, 8, 0))
        XCTAssertEqual(folder.copies().count, 12)
        XCTAssertEqual(try text(XCTUnwrap(folder.copies().last)), "now")
    }

    func testOldFileNames() throws {
        let folder = BackupFolder(directory: root, installID: "aaa")
        try put("Gradario auto 2026-12-28 aaa.json", "28", in: root, modified: date(28, 20, 15))
        try put("Gradario auto 2026-12-29 aaa.json", "29", in: root, modified: date(31, 7, 0)) // touched later, e.g. by a sync
        try put("Gradario before restore 2026-12-28 201630 aaa.json", "r", in: root, modified: date(31, 7, 0))
        try put("Gradario auto 2026-12-28 bbb.json", "other install", in: root)
        try put("Gradario-2026-12-30.json", "by hand", in: root)
        XCTAssertEqual(try folder.copies().map(text), ["29", "r", "28"])
        XCTAssertEqual(folder.copies().map(\.kind), [.automatic, .beforeRestore, .automatic])
        XCTAssertEqual(folder.copies().map(\.savedAt), [try date(29, 0, 0), try date(28, 20, 16, 30), try date(28, 20, 15)])

        try folder.save(Data("new 29".utf8), kind: .automatic, on: date(29, 21, 0))
        XCTAssertEqual(try folder.copies().map(text), ["new 29", "r", "28"])
        for i in 0..<12 { try folder.save(Data("x".utf8), kind: .automatic, on: date(30 + i, 8, 0)) }
        for i in 0..<3 { try folder.save(Data("y".utf8), kind: .beforeRestore, on: date(30, 9, i)) }
        XCTAssertEqual(try names(root).filter { $0.hasPrefix("Gradario ") }, ["Gradario auto 2026-12-28 bbb.json"])
        XCTAssertTrue(try names(root).contains("Gradario-2026-12-30.json"))
        XCTAssertEqual(folder.copies().count, 15)
    }

    func testMovesCopiesFromTheOldFolder() throws {
        let old = root.appending(path: "Old"), new = root.appending(path: "New")
        defaults.set("aaa", forKey: "backup.installID")
        try put("Gradario auto 2026-12-28 aaa.json", "28", in: old, modified: date(28, 20, 15))
        try put("Gradario auto 2026-12-27 bbb.json", "other install", in: old)
        try put("notes.txt", "old notes", in: old)
        try put("notes.txt", "new notes", in: new)
        var backup = SnapshotBackupService(defaults: defaults, directory: new, oldDirectory: old)
        XCTAssertEqual(try backup.local.copies().map(text), ["28"])
        XCTAssertEqual(backup.local.copies()[0].savedAt, try date(28, 20, 15))
        XCTAssertEqual(try names(new), ["Gradario auto 2026-12-27 bbb.json", "Gradario auto 2026-12-28 aaa.json", "notes.txt"])
        // A name that is taken: neither file is lost.
        XCTAssertEqual(try String(contentsOf: old.appending(path: "notes.txt"), encoding: .utf8), "old notes")
        XCTAssertEqual(try String(contentsOf: new.appending(path: "notes.txt"), encoding: .utf8), "new notes")

        try FileManager.default.removeItem(at: old.appending(path: "notes.txt"))
        backup = SnapshotBackupService(defaults: defaults, directory: new, oldDirectory: old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path()))
        backup = SnapshotBackupService(defaults: defaults, directory: new, oldDirectory: old)
        XCTAssertEqual(try names(new).count, 3)
    }

    // MARK: Service

    func testEachTriggerMakesItsOwnCopyHereAndInTheFolder() async throws {
        try seed()
        let folder = root.appending(path: "Cloud", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backup = SnapshotBackupService(defaults: defaults, directory: root.appending(path: "Local"))
        try backup.chooseFolder(folder, context: context)
        // Without waiting in between: nothing asked for while the folder is busy may be skipped.
        backup.backUpNow(context)
        backup.backUpNow(context)
        backup.termLocked(context)
        backup.run(context) // nothing changed since the last snapshot
        try backup.saveBeforeRestore(context)
        try await wait(for: backup)
        let expected: [BackupFolder.Copy.Kind] = [.beforeRestore, .termLock, .manual, .manual, .automatic]
        XCTAssertEqual(backup.local.copies().map(\.kind), expected)
        // In the folder the later automatic copy took the place of the one still waiting, and then had nothing new to save.
        XCTAssertEqual(BackupFolder(directory: folder, installID: backup.local.installID).copies().map(\.kind), expected.dropLast())
        XCTAssertNil(backup.folderProblem)
        XCTAssertNil(backup.localProblem)
    }

    func testFingerprintIgnoresOnlyTheExportTime() throws {
        try seed()
        try course("SCPROG1").instructor = "\"exportedAt\" : \"x\""
        let first = try BackupService.export(context, at: day(0), defaults: defaults), second = try BackupService.export(context, at: day(1), defaults: defaults)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(BackupService.fingerprint(of: first), BackupService.fingerprint(of: second))
        try term("Y1 T1").officialReceiptImageData = Data([1])
        XCTAssertNotEqual(BackupService.fingerprint(of: try BackupService.export(context, at: day(0), defaults: defaults)), BackupService.fingerprint(of: first))
    }

    func testSnapshotKeepsReceiptsAndPrerequisites() throws {
        try seed()
        let image = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try TermService.setReceipt(image, for: term("Y1 T1"), context: context)
        let added = try XCTUnwrap(term("Y1 T1").officialReceiptAddedAt)
        try course("SCNET01").pairedLabCode = "LBYSNT1"
        try course("SCPROG2").prerequisiteCodes = ["SCPROG1", "CCPROG1"]
        try course("PRCTSEC").prerequisiteCodes = [] // cleared on purpose
        let backup = SnapshotBackupService(defaults: defaults, directory: root)
        backup.backUpNow(context)
        XCTAssertEqual(try BackupService.preview(Data(contentsOf: backup.local.copies()[0].url)).receiptCount, 1)

        let other = try AppStore.makeContainer(inMemory: true)
        try BackupService.restore(Data(contentsOf: backup.local.copies()[0].url), context: other.mainContext, defaults: defaults)
        let terms = try TermService.allTerms(other.mainContext)
        let courses = terms.flatMap(\.courses)
        XCTAssertEqual(terms.count, 12)
        XCTAssertEqual(courses.count, 75)
        XCTAssertEqual(terms[0].officialReceiptImageData, image)
        XCTAssertEqual(try XCTUnwrap(terms[0].officialReceiptAddedAt).timeIntervalSince1970, added.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertNil(terms[1].officialReceiptImageData)
        XCTAssertEqual(courses.first { $0.code == "SCNET01" }?.pairedLabCode, "LBYSNT1")
        XCTAssertEqual(courses.first { $0.code == "SCPROG2" }?.prerequisiteCodes, ["SCPROG1", "CCPROG1"])
        XCTAssertEqual(courses.first { $0.code == "THSSEC2" }?.prerequisiteCodes, ["THSSEC1"])
        XCTAssertEqual(courses.first { $0.code == "PRCTSEC" }?.prerequisiteCodes, [])
    }

    func testRestoresAVersionOneFile() throws {
        try seed()
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: BackupService.export(context, defaults: defaults)) as? [String: Any])
        XCTAssertEqual(file["version"] as? Int, 2)
        file["version"] = 1
        file["courses"] = (file["courses"] as? [[String: Any]])?.map { $0.filter { $0.key != "prerequisiteCodes" && $0.key != "pairedLabCode" } }
        XCTAssertEqual(try BackupService.preview(JSONSerialization.data(withJSONObject: file)).receiptCount, 0)
        try BackupService.restore(JSONSerialization.data(withJSONObject: file), context: context, defaults: defaults)
        XCTAssertEqual(try count(Course.self), 75)
        XCTAssertEqual(try course("THSSEC2").prerequisiteCodes, ["THSSEC1"])
        XCTAssertEqual(try course("PRCTSEC").prerequisiteCodes, ["THSSEC2"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Course>()).filter { !$0.prerequisiteCodes.isEmpty }.count, 2)
        XCTAssertNil(try course("THSSEC2").pairedLabCode)
        XCTAssertNil(try term("Y1 T1").officialReceiptImageData)
    }
}
