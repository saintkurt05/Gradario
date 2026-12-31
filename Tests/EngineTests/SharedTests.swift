import XCTest
@testable import KurtsTracker

/// Logic in Sources/Shared that the views rely on.
final class SharedTests: XCTestCase {
    func testGradeKinds() {
        XCTAssertTrue(GradeValue.numeric.allSatisfy { $0.fits(inGPA: true) && !$0.fits(inGPA: false) })
        XCTAssertTrue(GradeValue.passFail.allSatisfy { $0.fits(inGPA: false) && !$0.fits(inGPA: true) })
    }

    func testNumbers() {
        XCTAssertEqual(Fmt.gpa(3.5), "3.500")
        XCTAssertEqual(Fmt.gpa(nil), "–")
        XCTAssertEqual(Fmt.percent(0.8765), "87.7%")
        XCTAssertEqual(Fmt.percent(0.6), "60%")
        XCTAssertEqual(Fmt.units(1.5), "1.5")
        XCTAssertEqual(Fmt.units(3), "3")
    }

    func testLinks() {
        XCTAssertEqual(Fmt.webURL(" canvas.example.edu/x ")?.absoluteString, "https://canvas.example.edu/x")
        XCTAssertNil(Fmt.webURL("javascript://alert"))
        XCTAssertNil(Fmt.webURL("two words"))
        XCTAssertEqual(Fmt.mailURL("a@example.edu")?.absoluteString, "mailto:a@example.edu")
        XCTAssertNil(Fmt.mailURL("Staff"))
    }

    func testDueUrgency() throws {
        let calendar = Calendar.current
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12)))
        func due(days: Int, hours: Int = 0, hasTime: Bool = false) throws -> DueUrgency {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: days, to: noon))
            return DueUrgency(day.addingTimeInterval(Double(hours) * 3600), hasTime: hasTime, now: noon)
        }
        XCTAssertEqual(DueUrgency(nil), .none)
        XCTAssertEqual(try due(days: -1), .overdue)
        XCTAssertEqual(try due(days: 0, hours: -2), .today)
        XCTAssertEqual(try due(days: 0, hours: -2, hasTime: true), .overdue)
        XCTAssertEqual(try due(days: 1).label, "Tomorrow")
        XCTAssertTrue(try due(days: 7).isWithinWeek)
        XCTAssertFalse(try due(days: 8).isWithinWeek)
        XCTAssertFalse(try due(days: -1).isWithinWeek)
    }
}
