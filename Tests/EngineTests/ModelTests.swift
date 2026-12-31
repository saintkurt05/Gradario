import XCTest
@testable import KurtsTracker

final class ModelTests: XCTestCase {
    func testGradePoints() {
        XCTAssertEqual(GradeValue.g35.points, 3.5)
        XCTAssertNil(GradeValue.pass.points)
        XCTAssertEqual(GradeValue(points: 4), .g40)
    }
}
