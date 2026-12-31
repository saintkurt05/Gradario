import SwiftData
import XCTest
@testable import KurtsTracker

@MainActor
final class TermServiceTests: EngineTestCase {
    func testFinishTerm() throws {
        try seed()
        let old = try term("Y1 T2")
        let stt = try course("STT101A")
        let pe = try course("PE1CRDO")
        pe.grade = nil
        let task = addTask(to: stt, component: stt.sortedComponents[0], raw: 9, total: 10)

        let next = try TermService.finishTerm(old, finalGrades: [stt.id: .g40], context: context)
        XCTAssertEqual(next.code, "Y1 T3")
        try assertOneActive("Y1 T3")
        XCTAssertEqual(old.status, .archived)
        XCTAssertNotNil(old.finishedAt)
        XCTAssertEqual(stt.grade, .g40) // was 3.5
        XCTAssertEqual(stt.gradeStatus, .final)
        XCTAssertEqual(try course("SCORARC").grade, .g30)
        XCTAssertEqual(try course("SCORARC").gradeStatus, .final)
        XCTAssertNil(pe.grade)
        XCTAssertEqual(pe.gradeStatusRaw, GradeStatus.none.rawValue)
        XCTAssertEqual(old.slots.count, 12)
        XCTAssertEqual(old.tasks.map(\.id), [task.id])
        XCTAssertFalse(task.isDone)
        XCTAssertEqual(task.component?.id, stt.sortedComponents[0].id)
        XCTAssertEqual(next.sortedCourses.prefix(3).map(\.code), ["SCDATAM", "SCPROG2", "SCNET01"])
        XCTAssertFalse(context.hasChanges)
    }

    func testOnlyTheActiveTermCanFinish() throws {
        try seed()
        for code in ["Y1 T1", "Y1 T3"] {
            XCTAssertThrowsError(try TermService.finishTerm(term(code), finalGrades: [:], context: context)) {
                XCTAssertEqual($0 as? TermServiceError, .notActive)
            }
        }
        try assertOneActive("Y1 T2")
    }

    func testEveryTermThroughGraduationAndBeyond() throws {
        try seed()
        var visited: [String] = []
        for _ in 0..<13 {
            let current = try XCTUnwrap(TermService.activeTerm(in: terms()))
            let next = try TermService.finishTerm(current, finalGrades: [:], context: context)
            try assertOneActive(next.code)
            visited.append(next.code)
        }
        XCTAssertEqual(visited, ["Y1 T3", "Y2 T1", "Y2 T2", "Y2 T3", "Y3 T1", "Y3 T2", "Y3 T3", "Y4 T1", "Y4 T2", "Y4 T3", "Y5 T1", "Y5 T2", "Y5 T3"])
        XCTAssertEqual(try count(Term.self), 15)
        XCTAssertEqual(try count(Course.self), 75)
        XCTAssertEqual(try count(ScheduleSlot.self), 12)
        XCTAssertEqual(GradeEngine.summary(terms: try terms()).cgpa, 3.258)
    }

    func testFinishingReopenedTermReturnsToWhereYouWere() throws {
        try seed()
        while try term("Y2 T1").status != .active {
            try TermService.finishTerm(XCTUnwrap(TermService.activeTerm(in: terms())), finalGrades: [:], context: context)
        }
        let first = try term("Y1 T1")
        try TermService.reactivate(first, context: context)
        XCTAssertEqual(try term("Y2 T1").status, .planned)
        XCTAssertEqual(TermService.nextTerm(after: first, in: try terms())?.code, "Y2 T1")
        XCTAssertEqual(try TermService.finishTerm(first, finalGrades: [:], context: context).code, "Y2 T1")
        try assertOneActive("Y2 T1")
        XCTAssertEqual(try term("Y1 T2").status, .archived)
        XCTAssertEqual(try term("Y1 T3").status, .archived)
    }

    func testRepeatedReopeningKeepsFinishedTermsArchived() throws {
        try seed()
        let t1 = try term("Y1 T1"), t2 = try term("Y1 T2"), t3 = try term("Y1 T3")
        func statuses() -> [TermStatus] { [t1.status, t2.status, t3.status] }
        for _ in 0..<2 {
            try TermService.finishTerm(t2, finalGrades: [:], context: context)
            XCTAssertEqual(statuses(), [.archived, .archived, .active])
            try TermService.reactivate(t1, context: context)
            XCTAssertEqual(statuses(), [.active, .archived, .planned])
            try TermService.reactivate(t2, context: context)
            XCTAssertEqual(statuses(), [.archived, .active, .planned])
        }
        try TermService.reactivate(t1, context: context)
        XCTAssertEqual(try TermService.finishTerm(t1, finalGrades: [:], context: context).code, "Y1 T3")
        XCTAssertEqual(statuses(), [.archived, .archived, .active])
        try assertOneActive("Y1 T3")
    }

    func testFinishTermNeverLocksAGradeOfTheWrongKind() throws {
        try seed()
        let stt = try course("STT101A"), lasare = try course("LASARE1"), scprog = try course("SCPROG1")
        lasare.grade = .g40
        try TermService.finishTerm(term("Y1 T2"), finalGrades: [stt.id: .pass], context: context)
        for course in [stt, lasare] {
            XCTAssertNil(course.grade)
            XCTAssertEqual(course.gradeStatusRaw, GradeStatus.none.rawValue)
        }
        XCTAssertEqual(scprog.gradeStatus, .final)
        XCTAssertEqual(try course("NSTPLT1").grade, .pass)
    }

    func testSetInGPA() throws {
        try seed()
        let stt = try course("STT101A")
        XCTAssertFalse(TermService.setInGPA(true, for: stt))
        XCTAssertEqual(stt.grade, .g35)
        XCTAssertEqual(stt.gradeStatus, .provisional)
        XCTAssertTrue(TermService.setInGPA(false, for: stt))
        XCTAssertFalse(stt.inGPA)
        XCTAssertNil(stt.grade)
        XCTAssertEqual(stt.gradeStatusRaw, GradeStatus.none.rawValue)
        XCTAssertFalse(TermService.setInGPA(true, for: stt))
        XCTAssertTrue(TermService.setInGPA(true, for: try course("LASARE1")))
    }

    func testNewTermFollowsTheLastOneWhenAllLaterTermsAreArchived() throws {
        try seed()
        let current = try term("Y1 T2")
        for later in try terms() where later.sortIndex > current.sortIndex { later.status = .archived }
        XCTAssertNil(TermService.nextTerm(after: current, in: try terms()))
        XCTAssertEqual(try TermService.finishTerm(current, finalGrades: [:], context: context).code, "Y5 T1")
        XCTAssertEqual(try count(Term.self), 13)
        try assertOneActive("Y5 T1")
    }

    func testDeleteEmptyTerm() throws {
        try seed()
        let extra = try TermService.addTerm(year: 5, number: 1, context: context)
        let task = TaskItem(title: "Plan")
        context.insert(task)
        task.term = extra
        let active = try term("Y1 T2")
        let archived = try TermService.addTerm(year: 5, number: 2, context: context)
        archived.status = .archived
        for blocked in [extra, active, archived, try term("Y4 T3")] {
            XCTAssertThrowsError(try TermService.deleteEmptyTerm(blocked, context: context)) {
                XCTAssertEqual($0 as? TermServiceError, .termNotEmpty)
            }
        }
        XCTAssertEqual(try count(Term.self), 14)
        task.term = active
        try TermService.deleteEmptyTerm(extra, context: context)
        XCTAssertEqual(try count(Term.self), 13)
        XCTAssertEqual(try count(TaskItem.self), 1)
        try assertOneActive("Y1 T2")
    }

    func testReactivate() throws {
        try seed()
        let old = try term("Y1 T2")
        try TermService.finishTerm(old, finalGrades: [:], context: context)
        try TermService.reactivate(old, context: context)
        try assertOneActive("Y1 T2")
        XCTAssertEqual(try term("Y1 T3").status, .planned)
        XCTAssertEqual(try TermService.finishTerm(old, finalGrades: [:], context: context).code, "Y1 T3")
    }

    func testAddTerm() throws {
        try seed()
        XCTAssertEqual(try TermService.addTerm(year: 5, number: 1, context: context).status, .planned)
        XCTAssertThrowsError(try TermService.addTerm(year: 5, number: 1, context: context)) {
            XCTAssertEqual($0 as? TermServiceError, .termExists("Y5 T1"))
            XCTAssertEqual($0.localizedDescription, "Y5 T1 already exists.")
        }
        for (year, number) in [(0, 1), (5, 0), (5, 4)] {
            XCTAssertThrowsError(try TermService.addTerm(year: year, number: number, context: context)) {
                XCTAssertEqual($0 as? TermServiceError, .invalidTerm)
            }
        }
        XCTAssertEqual(try count(Term.self), 13)
        try assertOneActive("Y1 T2")
    }

    func testAddCourse() throws {
        try seed()
        let t3 = try term("Y1 T3")
        let added = try TermService.addCourse(code: "  NEWCRS \n", units: 3, inGPA: true, to: t3, context: context)
        XCTAssertEqual(added.code, "NEWCRS")
        XCTAssertEqual(t3.sortedCourses.last?.id, added.id)
        XCTAssertEqual(added.sortedCutoffs.map(\.minimum), CourseEngine.standardCutoffs.map(\.minimum))
        XCTAssertThrowsError(try TermService.addCourse(code: "  ", units: 3, inGPA: true, to: t3, context: context)) {
            XCTAssertEqual($0 as? TermServiceError, .emptyCode)
        }
        XCTAssertEqual(try count(Course.self), 76)
    }

    func testRetake() throws {
        try seed()
        let stt = try course("STT101A")
        addTask(to: stt)
        let retake = try TermService.addRetake(of: stt, in: term("Y1 T3"), context: context)
        XCTAssertTrue(retake.isRetake)
        XCTAssertFalse(stt.isRetake)
        XCTAssertNil(retake.grade)
        XCTAssertEqual(retake.gradeStatus, .none)
        XCTAssertEqual(retake.term?.code, "Y1 T3")
        XCTAssertEqual(retake.sortedComponents.map(\.weight), [0.6, 0.2, 0.2])
        XCTAssertEqual(retake.sortedCutoffs.map(\.minimum), stt.sortedCutoffs.map(\.minimum))
        XCTAssertTrue(retake.slots.isEmpty && retake.tasks.isEmpty)
        XCTAssertEqual(stt.components.count, 3)
        XCTAssertEqual(stt.cutoffs.count, 8)
    }

    func testMoveCourseTakesTasksAlong() throws {
        try seed()
        let stt = try course("STT101A")
        let task = addTask(to: stt)
        let t3 = try term("Y1 T3")
        try TermService.moveCourse(stt, to: t3, context: context)
        XCTAssertEqual(stt.term?.code, "Y1 T3")
        XCTAssertEqual(task.term?.code, "Y1 T3")
        XCTAssertEqual(t3.sortedCourses.last?.id, stt.id)
        XCTAssertEqual(try term("Y1 T2").courses.count, 7)
        XCTAssertTrue(try term("Y1 T2").tasks.isEmpty)
        XCTAssertEqual(stt.slots.count, 2)
    }

    func testDeleteCourseKeepsTasks() throws {
        try seed()
        let stt = try course("STT101A")
        let task = addTask(to: stt, component: stt.sortedComponents[0])
        try TermService.deleteCourse(stt, context: context)
        XCTAssertEqual(try count(Course.self), 74)
        XCTAssertEqual(try count(GradeComponent.self), 0)
        XCTAssertEqual(try count(ScheduleSlot.self), 10)
        XCTAssertEqual(try count(TaskItem.self), 1)
        XCTAssertNil(task.course)
        XCTAssertNil(task.component)
        XCTAssertEqual(task.term?.code, "Y1 T2")
    }

    func testApplyStandardCutoffs() throws {
        try seed()
        let stt = try course("STT101A")
        try TermService.applyStandardCutoffs(to: stt, context: context)
        XCTAssertEqual(stt.sortedCutoffs.map(\.grade), CourseEngine.standardCutoffs.map(\.grade))
        XCTAssertEqual(stt.sortedCutoffs.map(\.minimum), CourseEngine.standardCutoffs.map(\.minimum))
        XCTAssertEqual(try count(GradeCutoff.self), 75 * 8)
    }

    func testCommitUndoesOnlyItsOwnChanges() throws {
        try seed()
        let stt = try course("STT101A")
        stt.instructor = "Typed earlier"
        struct Boom: Error {}
        XCTAssertThrowsError(try context.commit {
            stt.grade = .g00
            stt.term = nil
            context.insert(Term(year: 9, number: 1))
            throw Boom()
        })
        XCTAssertEqual(stt.instructor, "Typed earlier")
        XCTAssertEqual(stt.grade, .g35)
        XCTAssertEqual(stt.term?.code, "Y1 T2")
        XCTAssertEqual(try count(Term.self), 12)
    }

    /// Seeded finished terms have no finish date, so reopening one must not invent today's.
    func testReopeningNeverInventsAFinishDate() throws {
        try seed()
        let first = try term("Y1 T1"), current = try term("Y1 T2")
        XCTAssertNil(first.finishedAt)
        try TermService.reactivate(first, context: context)
        XCTAssertEqual(first.finishedAt, TermService.unknownFinish)
        try TermService.reactivate(current, context: context)
        XCTAssertEqual(first.status, .archived)
        XCTAssertEqual(first.finishedAt, TermService.unknownFinish)
        try TermService.reactivate(first, context: context)
        try TermService.finishTerm(first, finalGrades: [:], context: context)
        XCTAssertGreaterThan(try XCTUnwrap(first.finishedAt), .now.addingTimeInterval(-60))
    }
}
