import XCTest
@testable import History

final class HistoryTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    func testRoundTripIncludesNoteAndStack() throws {
        var mail = History.sample(now: date)
        let days = Timeline(mail.threads).sections(.day)
        let yesterday = days[1]
        XCTAssertEqual(yesterday.cards.first?.id, "budget-1")
        XCTAssertTrue(yesterday.cards.first?.hasLater == true)
        mail.peel("budget-1")
        mail.peel("budget-1")
        let stack = mail.peelDay(yesterday.id, messages: yesterday.cards.map(\.id))
        XCTAssertEqual(mail.peelDay(yesterday.id, messages: yesterday.cards.map(\.id)), stack)
        XCTAssertEqual(mail.notes, ["budget-1"])
        XCTAssertEqual(mail.stacks[0].messages, ["budget-1", "film-1"])
        XCTAssertNotEqual(mail.peelDay(yesterday.id, messages: ["film-1"]), stack)
        let bytes = try JSONEncoder().encode(mail)
        XCTAssertEqual(try History.decode(bytes), mail)
    }

    func testZoomAndArchive() {
        let mail = History.sample(now: date)
        let timeline = Timeline(mail.threads)
        XCTAssertEqual(timeline.cards.count, 15)
        for scale in Scale.allCases {
            XCTAssertEqual(timeline.sections(scale).flatMap(\.cards).map(\.id), timeline.cards.map(\.id))
        }
        XCTAssertEqual(mail.results("permit $320", archived: false).first?.message.id, "budget-1")
        XCTAssertEqual(mail.results("lighthouse beam", archived: false).first?.message.id, "film-1")
        XCTAssertEqual(mail.results("silent cut", archived: false).first?.message.id, "sound-10")
        XCTAssertEqual(mail.results("", archived: true).map(\.id), ["sound"])
        XCTAssertEqual(timeline.sources["budget-1-q"]?.message.id, "budget-1")
    }

    func testMidnightAndUnanswered() {
        let questions = [
            MailMessage(id: "a", text: "A", mine: true, date: 86_399_000),
            MailMessage(id: "b", text: "B", mine: false, date: 86_401_000),
            MailMessage(id: "c", text: "C", mine: true, date: 86_402_000),
            MailMessage(id: "d", text: "D", mine: true, date: 86_403_000)
        ]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let t = Timeline([MailThread(id: "t", title: "Mail", messages: questions)], calendar: calendar)
        XCTAssertEqual(t.sections(.day, calendar: calendar).count, 2)
        XCTAssertEqual(t.cards.map(\.id), ["d", "c", "b", "a"])
        XCTAssertEqual(t.sources["b"]?.question?.id, "a")
        XCTAssertEqual(t.sources["a"]?.id, "a")
    }

    func testMergePreservesNotesAndArchiveForBackfill() {
        var mail = History.sample(now: date)
        let page = mail.threads
        mail.peel("sound-10")
        mail.merge(page)
        XCTAssertEqual(mail.threads, page)
        XCTAssertEqual(mail.notes, ["sound-10"])
        let latest = MailMessage(id: "new", text: "New", mine: false, date: 1_900_000_000_000)
        mail.merge([MailThread(id: "sound", title: "Existing", messages: [latest])])
        XCTAssertTrue(mail.results("", archived: true).isEmpty)
        XCTAssertEqual(mail.threads.last?.messages.last, latest)
    }

    func testRejectsDanglingReferencesAndDuplicateIDs() throws {
        var mail = History.sample(now: date)
        mail.notes = ["orphan"]
        XCTAssertThrowsError(try History.decode(JSONEncoder().encode(mail)))
        mail.notes = []
        let first = mail.threads[0].messages[0]
        mail.threads[1].messages.append(first)
        XCTAssertThrowsError(try History.decode(JSONEncoder().encode(mail)))
        XCTAssertThrowsError(try History.decode(Data("{}".utf8)))
        XCTAssertThrowsError(try History.decode(Data(repeating: 0, count: History.limit + 1)))
    }
}
