import XCTest
@testable import History

final class ThreadMapTests: XCTestCase {
    private let workspace = UUID()
    private func note(_ id: String) -> WindowLink { WindowLink(workspace: workspace, id: id) }
    private func stack(_ id: String) -> WindowLink { WindowLink(workspace: workspace, id: id, stack: true) }

    private func index(_ mail: History, _ links: [WindowLink]) -> ThreadMap {
        ThreadMap(workspace: workspace, mail: mail, timeline: Timeline(mail.threads),
                  placements: links.map { Placement(link: $0, pin: .wall(UUID())) })
    }

    func testChronologicalOrderSurvivesMovesAndTrackingLoss() throws {
        var mail = History.sample()
        let older = note("budget-5"), permit = note("budget-1"), today = note("budget-0")
        mail.notes = [today.id, permit.id, older.id]
        let items = [today, older, permit]
        let map = index(mail, items)
        XCTAssertEqual(map.links(for: "budget"), [older, permit, today])
        XCTAssertEqual(map, index(mail, items.reversed()))
        XCTAssertEqual(map.paths(visible: Set(items)), [
            ThreadPath(threadID: "budget", from: older, to: permit),
            ThreadPath(threadID: "budget", from: permit, to: today)
        ])
        XCTAssertEqual(map.paths(visible: [older, today]), [
            ThreadPath(threadID: "budget", from: older, to: today)
        ])
        XCTAssertTrue(map.paths(visible: [permit]).isEmpty)

        var room = Workspace(id: workspace, mode: .demo, mail: mail)
        try room.place(older, at: .wall(UUID()))
        try room.place(permit, at: .image(ImageTarget(id: UUID(), name: "Print", width: 0.2, data: Data())))
        try room.place(today, at: .table(UUID()))
        let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(room))
        XCTAssertEqual(map, ThreadMap(workspace: restored.id, mail: restored.mail,
                                     timeline: Timeline(restored.mail.threads), placements: restored.placements ?? []))
    }

    func testStackPreservesItsTopicOrderAndParticipatesOncePerConversation() {
        var mail = History.sample()
        let day = stack("day"), permit = note("budget-1"), film = note("film-0"), today = note("budget-0")
        mail.stacks = [DayStack(id: day.id, date: 0, messages: ["film-1", "budget-1", "budget-1-q", "train-2"])]
        mail.notes = [permit.id, film.id, today.id]
        let items = [day, film, today, permit, day]
        let map = index(mail, items)
        XCTAssertEqual(map.threads(at: day), ["film", "budget", "train"])
        XCTAssertEqual(map.links(for: "train"), [day])
        XCTAssertEqual(map.paths(visible: Set(items)), [
            ThreadPath(threadID: "budget", from: day, to: permit),
            ThreadPath(threadID: "budget", from: permit, to: today),
            ThreadPath(threadID: "film", from: day, to: film)
        ])
    }

    func testQuestionAndAnswerShareCardButKeepTheirOriginalOrder() {
        let question = note("z"), answer = note("a"), day = stack("day")
        let thread = MailThread(id: "t", title: "Dots", archived: true, messages: [
            MailMessage(id: question.id, text: "Question", mine: true, date: 100),
            MailMessage(id: answer.id, text: "Answer", mine: false, date: 100)
        ])
        let other = MailThread(id: "unrelated", title: thread.title, messages: [
            MailMessage(id: "b", text: "Answer", mine: false, date: 100)
        ])
        let mail = History(threads: [thread, other], notes: [answer.id, question.id, "b"],
                           stacks: [DayStack(id: day.id, date: 0, messages: [answer.id])])
        let items = [day, answer, note("b"), question]
        let map = index(mail, items)
        XCTAssertEqual(map.threads(at: question), ["t"])
        XCTAssertEqual(map.threads(at: note("b")), ["unrelated"])
        XCTAssertEqual(map.paths(visible: Set(items)), [
            ThreadPath(threadID: "t", from: question, to: answer),
            ThreadPath(threadID: "t", from: answer, to: day)
        ])
    }

    func testStalePlacementsAreExcluded() {
        var mail = History.sample()
        let pinned = note("budget-1"), removed = note("budget-0"), missing = note("gone")
        let foreign = WindowLink(workspace: UUID(), id: pinned.id)
        mail.notes = [pinned.id, missing.id]
        let items = [pinned, removed, missing, foreign, stack("removed")]
        let map = index(mail, items)
        XCTAssertTrue(map.paths(visible: Set(items)).isEmpty)
        XCTAssertEqual(map.links(for: "budget"), [pinned])
        for link in items.dropFirst() { XCTAssertTrue(map.threads(at: link).isEmpty) }
        XCTAssertTrue(index(mail, []).threads(at: pinned).isEmpty)
    }
}
