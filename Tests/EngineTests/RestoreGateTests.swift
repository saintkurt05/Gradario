import XCTest
@testable import KurtsTracker

@MainActor
final class RestoreGateTests: XCTestCase {
    func testClosesForTheWorkAndReopens() async throws {
        let gate = RestoreGate()
        var wasClosed = false
        try await gate.whileClosed { wasClosed = gate.isClosed }
        XCTAssertTrue(wasClosed)
        XCTAssertFalse(gate.isClosed)
    }

    func testReopensAfterAFailedRestore() async {
        let gate = RestoreGate()
        do {
            try await gate.whileClosed { throw BackupError.unreadable }
            XCTFail("The error has to reach the screen")
        } catch { XCTAssertEqual(error as? BackupError, .unreadable) }
        XCTAssertFalse(gate.isClosed)
    }
}
