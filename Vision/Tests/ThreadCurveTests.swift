import XCTest
import simd
@testable import History

final class ThreadCurveTests: XCTestCase {
    func testFollowingMovingNotesAndStackLanes() throws {
        let eye: SIMD3<Float> = [0, 1.6, 0]
        let desk = RoomPose.surface([-0.92, 1.08, -1.37], normal: [0, 1, 0], viewer: eye, wall: false)
        let wall = RoomPose.surface([1.04, 1.62, -1.48], normal: [-0.6, 0, 1], viewer: eye, wall: true)
        let thread = try XCTUnwrap(ThreadCurve(from: desk, to: wall))
        let other = try XCTUnwrap(ThreadCurve(from: desk, to: wall, lane: 0.038))
        XCTAssertEqual(thread.point(0), thread.start)
        XCTAssertEqual(thread.point(1), thread.end)
        XCTAssertEqual(distance(thread.start, other.start), 0.038, accuracy: 0.001)
        XCTAssertGreaterThan(distance(thread.point(0.5), other.point(0.5)), 0.01)
        let reverse = try XCTUnwrap(ThreadCurve(from: wall, to: desk))
        for step in 0...32 {
            let fraction = Float(step) / 32
            XCTAssertLessThan(distance(thread.point(fraction), reverse.point(1 - fraction)), 0.00001)
        }
        var moved = wall
        moved.columns.3.y += 0.25
        let after = try XCTUnwrap(ThreadCurve(from: desk, to: moved))
        XCTAssertEqual(after.end.y - thread.end.y, 0.25, accuracy: 0.001)
        XCTAssertNil(ThreadCurve(from: wall, to: wall))
    }

    func testConnectionsStayAboveATable() throws {
        let eye: SIMD3<Float> = [0, 1.6, 0]
        let a = RoomPose.surface([-0.5, 1, -1], normal: [0, 1, 0], viewer: eye, wall: false)
        let b = RoomPose.surface([0.5, 1, -1], normal: [0, 1, 0], viewer: eye, wall: false)
        let curve = try XCTUnwrap(ThreadCurve(from: a, to: b))
        for i in 0...32 {
            let p = curve.point(Float(i)/32)
            XCTAssertGreaterThan(p.y, 1)
            XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.z.isFinite)
        }
    }
}
