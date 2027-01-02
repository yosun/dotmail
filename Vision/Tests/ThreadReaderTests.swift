import XCTest
@testable import History

final class ThreadReaderTests: XCTestCase {
    func testPeelOpensAtOriginalWithUnpeeledHistoryAndLaterReply() throws {
        var mail = History.sample(now: Date(timeIntervalSince1970: 1_800_000_000))
        mail.peel("budget-1")
        let timeline = Timeline(mail.threads)
        let reader = try XCTUnwrap(ThreadReader(timeline: timeline, threadID: "budget", messageID: "budget-1-q"))
        XCTAssertEqual(reader.cards.map(\.id), ["budget-52", "budget-5", "budget-1", "budget-0"])
        XCTAssertTrue(reader.current.answer.contains("$320"))
        XCTAssertEqual(reader.cards[reader.index + 1].headline, "Can we afford a second night?")
        XCTAssertEqual(mail.notes, ["budget-1"])
    }

    func testPinnedQuestionPicksUpReplyAndRetainsPositionAfterBackfill() throws {
        let question = MailMessage(id: "q", text: "How much?", mine: true, date: 12_000)
        let reply = MailMessage(id: "r", text: "$320", mine: false, date: 14_000)
        let older = MailMessage(id: "old", text: "Deposit", mine: false, date: 10_000)
        var mail = History(threads: [MailThread(id: "a", title: "Budget", messages: [question])])
        mail.peel(question.id)
        let pin = WindowLink(workspace: UUID(), id: question.id)
        var selection = ThreadSelection(link: pin, threadID: "a", messageID: question.id)
        func reader() throws -> ThreadReader {
            try XCTUnwrap(ThreadReader(timeline: Timeline(mail.threads), threadID: selection.threadID,
                                       messageID: selection.messageID))
        }
        XCTAssertEqual(try reader().current.id, "q")
        mail.merge([MailThread(id: "a", title: "Budget", messages: [reply])])
        XCTAssertEqual(try reader().cards.map(\.id), ["r"])
        mail.merge([MailThread(id: "a", title: "Budget", messages: [older, question])])
        XCTAssertEqual(try reader().index, 1)
        XCTAssertEqual(try reader().current.question?.id, "q")
        selection.messageID = older.id
        XCTAssertEqual(try reader().index, 0)
        XCTAssertEqual(selection.link, pin)
    }

    func testOvernightPairAndUnansweredQuestionsInSourceOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let messages = [
            MailMessage(id: "q", text: "Question", mine: true, date: 86_399_000),
            MailMessage(id: "a", text: "Answer", mine: false, date: 86_401_000),
            MailMessage(id: "z", text: "And?", mine: true, date: 86_402_000),
            MailMessage(id: "b", text: "When?", mine: true, date: 86_402_000)
        ]
        let thread = MailThread(id: "t", title: "Trip", archived: true, messages: messages)
        let timeline = Timeline([thread], calendar: calendar)
        for (index, message) in messages.enumerated() {
            let reader = try XCTUnwrap(ThreadReader(timeline: timeline, threadID: thread.id, messageID: message.id))
            XCTAssertEqual(reader.cards.map(\.id), messages.map(\.id))
            XCTAssertEqual(reader.index, index)
        }
    }

    func testMatchingTitlesCannotJoinUnrelatedThreads() throws {
        let timeline = Timeline(["one", "two"].map { id in
            MailThread(id: id, title: "Budget", messages: [
                MailMessage(id: id, text: "Details", mine: false, date: 0)
            ])
        })
        XCTAssertNil(ThreadReader(timeline: timeline, threadID: "one", messageID: "two"))
        XCTAssertNil(ThreadReader(timeline: timeline, threadID: "one", messageID: "missing"))
        let reader = try XCTUnwrap(ThreadReader(timeline: timeline, threadID: "one", messageID: "one"))
        XCTAssertEqual(reader.cards.map(\.id), ["one"])
    }
}
