import Foundation

extension History {
    static func sample(now: Date = .now, calendar: Calendar = .current) -> History {
        var threads = [
            MailThread(id: "film", title: "The last scene", label: "Film", pinned: true, messages: []),
            MailThread(id: "budget", title: "Location budget", label: "Finance", messages: []),
            MailThread(id: "train", title: "Overnight train", label: "Travel", action: true, messages: []),
            MailThread(id: "photo", title: "Blue hour", label: "Photography", messages: []),
            MailThread(id: "sound", title: "Friday review", label: "Sound", archived: true, messages: [])
        ]
        func add(_ thread: Int, _ days: Int, _ hour: Int, _ minute: Int, _ question: String, _ answer: String) {
            let date = calendar.date(byAdding: .day, value: -days, to: now) ?? now
            let at = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
            let ms = Int64(at.timeIntervalSince1970 * 1000)
            let key = threads[thread].id + "-\(days)"
            threads[thread].messages.append(MailMessage(id: key + "-q", text: question, mine: true, date: ms - 60_000))
            threads[thread].messages.append(MailMessage(id: key, text: answer, mine: false, date: ms))
        }
        add(0, 0, 14, 35, "What goes under the credits?", "Let the projector run for four beats after the cut to black.")
        add(1, 0, 9, 12, "Can we afford a second night?", "We’d be $80 short. Ask the crew about a half night.")
        add(1, 1, 17, 20, "What is left after permits?", "The pier permit leaves $320 for the rest of the shoot.")
        add(0, 1, 15, 8, "What if we never show the lighthouse?", "Let the beam sweep across her face. The audience will know where she is before she does.")
        add(2, 2, 20, 40, "What’s left to pack for the night train?", "Earplugs and a paper copy of the ticket. Your camera bag is ready.")
        add(3, 2, 16, 50, "When should we arrive?", "Set up at the pier before sunset and wait for the first ferry lights.")
        add(4, 3, 18, 4, "Where does the foghorn go?", "Try a single blast just after the beam passes.")
        add(0, 3, 14, 16, "What can she see from the pier?", "Only the white line where the waves hit the rocks.")
        add(3, 4, 16, 18, "How wide should we go?", "Keep the full pier in frame and leave room for the ferry lights.")
        add(1, 5, 13, 2, "What’s the biggest unknown?", "The night permit. Check whether it covers the whole pier.")
        add(2, 9, 19, 24, "Where can I keep the tripod?", "Book a lower berth and slide the case underneath.")
        add(4, 10, 9, 30, "How should we review the two cuts?", "Watch the silent cut first. Then try it with the foghorn.")
        add(3, 35, 12, 30, "Which lens for our test?", "Bring the 35 mm and a small tripod. Leave the zoom behind.")
        add(1, 52, 11, 50, "What’s our first booking?", "Start with the pier permit. It sets the hours for everything else.")
        add(0, 380, 16, 0, "How does our story start?", "She waits at the end of the pier with a train ticket in her hand.")
        for i in threads.indices { threads[i].messages.sort { $0.date < $1.date } }
        return History(threads: threads)
    }
}
