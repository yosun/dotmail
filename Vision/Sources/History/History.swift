import Foundation

struct MailMessage: Codable, Identifiable, Equatable {
    let id: String
    let text: String
    let mine: Bool
    let date: Int64

    var time: Date { Date(timeIntervalSince1970: Double(date) / 1_000) }
    var excerpt: String {
        let lines = text.components(separatedBy: .newlines)
        let prefix = lines.prefix { line in
            !(line.hasPrefix("On ") && line.hasSuffix(" wrote:"))
        }
        return (prefix.isEmpty ? text : prefix.joined(separator: " "))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct MailThread: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var label = ""
    var pinned = false
    var action = false
    var unread = false
    var archived = false
    var messages: [MailMessage]

    var name: String { title.isEmpty ? "Untitled" : title }
    var updated: Int64 { messages.last?.date ?? 0 }
}

struct DayStack: Identifiable, Codable, Equatable {
    let id: String
    let date: Int64
    var messages: [String]
    var time: Date { Date(timeIntervalSince1970: Double(date) / 1_000) }
}

enum HistoryError: LocalizedError {
    case invalid, tooLarge
    var errorDescription: String? {
        switch self {
        case .invalid: "Choose a Dotmail history JSON file with valid messages and Desktop links."
        case .tooLarge: "This history exceeds the 32 MB import limit."
        }
    }
}

struct History: Codable, Equatable {
    var v = 1
    var format = "dotmail-history"
    var threads: [MailThread] = []
    var notes: [String] = []
    var stacks: [DayStack] = []

    static let limit = 32 * 1_024 * 1_024
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= limit else { throw HistoryError.tooLarge }
        guard var result = try? JSONDecoder().decode(Self.self, from: data),
              result.format == "dotmail-history", result.v == 1,
              result.threads.count <= 20_000 else { throw HistoryError.invalid }
        func validID(_ id: String) -> Bool {
            !id.isEmpty && id.utf8.count <= 4096 && !id.contains(where: \.isNewline)
        }
        func validDate(_ date: Int64) -> Bool { (0...253_402_300_799_999).contains(date) }
        var threads = Set<String>(), messages = Set<String>(), stacks = Set<String>()
        for i in result.threads.indices {
            let t = result.threads[i]
            guard validID(t.id), threads.insert(t.id).inserted, t.title.count <= 8192,
                  t.label.count <= 1024 else { throw HistoryError.invalid }
            for m in t.messages {
                guard validID(m.id), messages.insert(m.id).inserted, validDate(m.date),
                      m.text.utf8.count <= 512_000, messages.count <= 100_000
                else { throw HistoryError.invalid }
            }
            result.threads[i].messages.sort { $0.date < $1.date }
        }
        guard Set(result.notes).count == result.notes.count, messages.isSuperset(of: result.notes)
        else { throw HistoryError.invalid }
        for s in result.stacks {
            guard validID(s.id), stacks.insert(s.id).inserted, validDate(s.date),
                  !s.messages.isEmpty, Set(s.messages).count == s.messages.count,
                  messages.isSuperset(of: s.messages) else { throw HistoryError.invalid }
        }
        return result
    }

    /// Merge overlapping Gmail pages without resetting local flags or duplicating a saved note.
    mutating func merge(_ page: [MailThread]) {
        var positions = Dictionary(uniqueKeysWithValues: threads.enumerated().map { ($1.id, $0) })
        for var incoming in page where !incoming.messages.isEmpty {
            if let index = positions[incoming.id] {
                var thread = threads[index]
                var ids = Set(thread.messages.map(\.id))
                for message in incoming.messages where ids.insert(message.id).inserted {
                    if !message.mine && message.date >= thread.updated {
                        thread.archived = false
                        thread.unread = true
                    }
                    thread.messages.append(message)
                }
                thread.messages.sort { $0.date < $1.date }
                threads[index] = thread
            } else {
                positions[incoming.id] = threads.count
                incoming.messages.sort { $0.date < $1.date }
                threads.append(incoming)
            }
        }
    }

    mutating func peel(_ message: String) {
        if !notes.contains(message) { notes.insert(message, at: 0) }
    }

    mutating func peelDay(_ day: Date, messages: [String]) -> String {
        if let stack = stacks.first(where: { $0.messages == messages }) {
            return stack.id
        }
        let stack = DayStack(id: UUID().uuidString, date: Int64(day.timeIntervalSince1970 * 1_000),
                             messages: messages)
        stacks.insert(stack, at: 0)
        return stack.id
    }
}

/// Each card is anchored to a real message. An adjacent question provides context.
/// Index both IDs so saved questions survive replies and imported notes open the right line.
struct Exchange: Identifiable {
    let thread: MailThread
    let message: MailMessage
    let question: MailMessage?
    var id: String { message.id }
    var hasLater: Bool { message.id != thread.messages.last?.id }
    var headline: String { question?.excerpt ?? (message.mine ? message.excerpt : thread.name) }
    var answer: String { message.mine ? "Sent by you" : message.excerpt }
}

struct Timeline {
    var cards: [Exchange] = []
    var sources: [String: Exchange] = [:]

    init(_ threads: [MailThread], calendar: Calendar = .current) {
        for thread in threads {
            var pending: MailMessage?
            for m in thread.messages {
                var question: MailMessage?
                if let previous = pending {
                    if !m.mine { question = previous }
                    if m.mine || !calendar.isDate(previous.time, inSameDayAs: m.time) {
                        cards.append(Exchange(thread: thread, message: previous, question: nil))
                    }
                }
                let card = Exchange(thread: thread, message: m, question: question)
                sources[m.id] = card
                if let question, calendar.isDate(question.time, inSameDayAs: m.time) {
                    sources[question.id] = card
                }
                pending = m.mine ? m : nil
                if !m.mine { cards.append(card) }
            }
            if let pending { cards.append(Exchange(thread: thread, message: pending, question: nil)) }
        }
        cards.sort { $0.message.date > $1.message.date }
    }

    func sections(_ scale: Scale, calendar: Calendar = .dotmail) -> [Period] {
        let grouped = Dictionary(grouping: cards) { card in
            calendar.dateInterval(of: scale.component, for: card.message.time)?.start
                ?? calendar.startOfDay(for: card.message.time)
        }
        return grouped.keys.sorted(by: >).map { Period(id: $0, cards: grouped[$0] ?? []) }
    }
}

extension Calendar {
    static var dotmail: Calendar {
        var value = Calendar.current
        value.firstWeekday = 2
        return value
    }
}

enum Scale: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month", year = "Year"
    var id: Self { self }
    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

struct Period: Identifiable {
    let id: Date
    let cards: [Exchange]
    var topics: [Exchange] {
        var seen = Set<String>()
        return cards.filter { seen.insert($0.thread.id).inserted }
    }

    func title(_ scale: Scale, calendar: Calendar = .current) -> String {
        switch scale {
        case .day:
            if calendar.isDateInToday(id) { return "Today" }
            if calendar.isDateInYesterday(id) { return "Yesterday" }
            return id.formatted(.dateTime.weekday(.wide))
        case .week:
            let end = calendar.date(byAdding: .day, value: 6, to: id) ?? id
            return id.formatted(.dateTime.month().day()) + " – " + end.formatted(.dateTime.month().day())
        case .month: return id.formatted(.dateTime.month(.wide))
        case .year: return id.formatted(.dateTime.year())
        }
    }
}

struct MailHit: Identifiable {
    let thread: MailThread
    let message: MailMessage
    let preview: String
    var id: String { thread.id }
}

extension History {
    func results(_ text: String, archived: Bool) -> [MailHit] {
        let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return threads.compactMap { thread -> MailHit? in
            guard let latest = thread.messages.last,
                  !terms.isEmpty || archived == thread.archived else { return nil }
            let missing = terms.filter { term in
                !thread.title.localizedStandardContains(term) && !thread.label.localizedStandardContains(term)
            }
            let message: MailMessage
            let preview: String
            if !missing.isEmpty {
                // Terms can be split across the question and the reply. Prefer the message
                // matching the most terms, using newest first to break ties.
                var best: (message: MailMessage, term: String, score: Int)?
                var remaining = Set(missing)
                for candidate in thread.messages.reversed() {
                    let hits = missing.filter { candidate.text.localizedStandardContains($0) }
                    remaining.subtract(hits)
                    if let first = hits.first, hits.count > (best?.score ?? 0) {
                        best = (candidate, first, hits.count)
                        if hits.count == missing.count { break }
                    }
                }
                guard remaining.isEmpty, let best,
                      let range = best.message.text.localizedStandardRange(of: best.term)
                else { return nil }
                let match = best.message
                message = match
                let start = match.text.index(range.lowerBound, offsetBy: -42, limitedBy: match.text.startIndex)
                    ?? match.text.startIndex
                preview = (start == match.text.startIndex ? "" : "…") + String(match.text[start...].prefix(300))
            } else {
                message = latest
                preview = String(latest.excerpt.prefix(300))
            }
            return MailHit(thread: thread, message: message, preview: preview)
        }.sorted { a, b in
            if a.thread.pinned != b.thread.pinned { return a.thread.pinned }
            return a.message.date > b.message.date
        }
    }
}
