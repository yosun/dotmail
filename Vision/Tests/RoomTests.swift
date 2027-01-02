import XCTest
import simd
@testable import History

final class RoomTests: XCTestCase {
    let sample = History.sample(now: Date(timeIntervalSince1970: 1_800_000_000))

    private func restart(_ workspace: Workspace) throws -> Workspace {
        try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
    }

    func testPeelRestoreMoveAndTakeDown() throws {
        var room = Workspace(mode: .demo, mail: sample)
        let yesterday = Timeline(room.mail.threads).sections(.day)[1]
        let answer = try XCTUnwrap(yesterday.cards.first { $0.thread.name == "Location budget" })
        room.mail.peel(answer.id)
        let note = WindowLink(workspace: room.id, id: answer.id)
        let day = room.mail.peelDay(yesterday.id, messages: yesterday.cards.map(\.id))
        let stack = WindowLink(workspace: room.id, id: day, stack: true)
        let wall = UUID(), table = UUID()
        try room.place(note, at: .wall(wall))
        try room.place(stack, at: .table(table))

        room = try restart(room)
        XCTAssertEqual(room.placement(for: note)?.pin, .wall(wall))
        XCTAssertEqual(room.placement(for: stack)?.pin, .table(table))
        XCTAssertEqual(room.mail.stacks.first?.messages, ["budget-1", "film-1"])
        let original = try XCTUnwrap(Timeline(room.mail.threads).sources[note.id])
        XCTAssertTrue(original.answer.contains("$320"))
        XCTAssertTrue(original.hasLater)

        let newSpot = UUID()
        try room.place(note, at: .table(newSpot))
        room = try restart(room)
        XCTAssertEqual(room.placement(for: note)?.pin, .table(newSpot))
        XCTAssertEqual(room.placements?.compactMap(\.pin.anchorID).count, 2)
        room.unplace(note)
        room = try restart(room)
        XCTAssertNil(room.placement(for: note))
        XCTAssertTrue(room.contains(note))
        try room.place(note, at: .wall(UUID()))
        room.remove(note)
        XCTAssertTrue(room.contains(stack))
        room.remove(stack)
        room = try restart(room)
        XCTAssertTrue(room.placements?.isEmpty == true)
        XCTAssertEqual(room.mail, sample)
        XCTAssertThrowsError(try room.place(note, at: .wall(UUID()))) {
            XCTAssertEqual($0 as? PlacementError, .missing)
        }
    }

    func testImageTargetRoundTripAndIsolation() throws {
        var room = Workspace(mode: .demo, mail: sample)
        let a = WindowLink(workspace: room.id, id: "budget-1")
        let b = WindowLink(workspace: room.id, id: "film-1")
        room.mail.peel(a.id)
        room.mail.peel(b.id)
        let target = ImageTarget(id: UUID(), name: "Pier print", width: 0.24, data: Data("pixels".utf8))
        let wall = UUID()
        try room.place(a, at: .image(target))
        try room.place(b, at: .wall(wall))
        room = try restart(room)
        XCTAssertEqual(room.placement(for: a)?.pin.image, target)
        let copy = ImageTarget(id: UUID(), name: "Other name", width: 0.1, data: target.data)
        XCTAssertThrowsError(try room.place(b, at: .image(copy))) {
            XCTAssertEqual($0 as? PlacementError, .duplicate)
        }
        XCTAssertEqual(room.placement(for: b)?.pin, .wall(wall))

        let snapshot = try JSONEncoder().encode(room.mail)
        let text = String(decoding: snapshot, as: UTF8.self)
        for privateValue in ["placements", wall.uuidString, room.id.uuidString, target.id.uuidString,
                             target.name, target.data.base64EncodedString()] {
            XCTAssertFalse(text.contains(privateValue))
        }

        var imported = Workspace(mode: .snapshot, mail: try History.decode(snapshot))
        XCTAssertEqual(imported.mail.notes, room.mail.notes)
        XCTAssertFalse(imported.contains(a))
        XCTAssertThrowsError(try imported.place(a, at: .wall(UUID())))
        imported.remove(a)
        XCTAssertTrue(imported.mail.notes.contains(a.id))
        XCTAssertNil(imported.placements)
        room.unplace(a)
        try room.place(b, at: .image(copy))
        XCTAssertEqual(try restart(room).placement(for: b)?.pin, .image(copy))
    }

    func testImageLimitAllowsReplacingAnExistingTarget() throws {
        var room = Workspace(mode: .demo, mail: sample)
        func image(_ n: Int) -> Pin {
            .image(ImageTarget(id: UUID(), name: "Print \(n)", width: 0.2, data: Data([UInt8(n)])))
        }
        let notes = Timeline(sample.threads).cards.map { WindowLink(workspace: room.id, id: $0.id) }
        for (i, note) in notes.prefix(8).enumerated() {
            room.mail.peel(note.id)
            try room.place(note, at: image(i))
        }
        room.mail.peel(notes[8].id)
        XCTAssertThrowsError(try room.place(notes[8], at: image(8))) {
            XCTAssertEqual($0 as? PlacementError, .limit)
        }
        try room.place(notes[0], at: image(8))
        XCTAssertEqual(room.placements?.count, 8)
    }

    func testWorkspaceBeforeRoomSupport() throws {
        let legacy = """
        {"id":"BD3217B5-298B-4E9B-8D3E-123CBB81BBF2","mode":"Sample",
         "mail":{"v":1,"format":"dotmail-history","threads":[],"notes":[],"stacks":[]}}
        """
        let room = try JSONDecoder().decode(Workspace.self, from: Data(legacy.utf8))
        XCTAssertNil(room.placements)
        XCTAssertEqual(room.mail, History())
    }

    func testRelocalizationAndStaleImageRemoval() {
        let wall = UUID(), printID = UUID(), first = UUID(), second = UUID()
        var locations = RoomLocations()
        XCTAssertNil(locations[wall])
        locations.update(wall, anchor: wall, pose: matrix_identity_float4x4)
        XCTAssertNotNil(locations[wall])
        locations.update(wall, anchor: wall, pose: nil)
        XCTAssertNil(locations[wall])
        let pose = RoomPose.image(matrix_identity_float4x4)
        locations.update(printID, anchor: first, pose: pose)
        var moved = pose
        moved.columns.3.x += 1
        locations.update(printID, anchor: second, pose: moved)
        locations.update(printID, anchor: first, pose: nil)
        XCTAssertEqual(locations[printID]?.columns.3.x, 1)
        locations.update(printID, anchor: second, pose: nil)
        XCTAssertNil(locations[printID])
    }

    func testPaperAxesAndContact() {
        let point: SIMD3<Float> = [1, 1, -2]
        let x: SIMD3<Float> = [1, 0, 0], y: SIMD3<Float> = [0, 1, 0], z: SIMD3<Float> = [0, 0, 1]
        func check(_ m: simd_float4x4, top: SIMD3<Float>, front: SIMD3<Float>, line: UInt = #line) {
            XCTAssertEqual(m.columns.0, SIMD4(cross(top, front), 0), line: line)
            XCTAssertEqual(m.columns.1, SIMD4(top, 0), line: line)
            XCTAssertEqual(m.columns.2, SIMD4(front, 0), line: line)
            XCTAssertEqual(m.columns.3, SIMD4(point + front * 0.002, 1), line: line)
        }
        check(RoomPose.surface(point, normal: -z, viewer: point + z, wall: true), top: y, front: z)
        check(RoomPose.surface(point, normal: x, viewer: point - x, wall: true), top: y, front: -x)
        check(RoomPose.surface(point, normal: -y, viewer: point + z, wall: false), top: -z, front: y)
        check(RoomPose.surface(point, normal: y, viewer: point - x, wall: false), top: x, front: y)
        check(RoomPose.surface(point, normal: y, viewer: point + y, wall: false), top: -z, front: y)
        // Rotate the same print from a tabletop to a vertical surface.
        var printPose = matrix_identity_float4x4
        printPose.columns.3 = SIMD4(point, 1)
        check(RoomPose.image(printPose), top: -z, front: y)
        printPose.columns.1 = SIMD4(z, 0)
        printPose.columns.2 = SIMD4(-y, 0)
        check(RoomPose.image(printPose), top: y, front: z)
    }
}
