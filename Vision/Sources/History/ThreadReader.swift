/// Keep the pinned source and browsing position separate. The position survives
/// a history refresh by message ID even when new exchanges shift its index.
struct ThreadSelection: Equatable {
    let link: WindowLink
    let threadID: String
    var messageID: String
}

struct ThreadReader {
    let cards: [Exchange]
    let index: Int
    var current: Exchange { cards[index] }

    init?(timeline: Timeline, threadID: String, messageID: String) {
        guard let selected = timeline.sources[messageID], selected.thread.id == threadID else { return nil }

        // History keeps each conversation in delivery order. A same-day pair
        // shares an exchange, while an overnight question has its own card.
        let exchanges = selected.thread.messages.compactMap { message -> Exchange? in
            guard let card = timeline.sources[message.id], card.thread.id == threadID,
                  card.id == message.id else { return nil }
            return card
        }
        guard let position = exchanges.firstIndex(where: { $0.id == selected.id }) else { return nil }
        cards = exchanges
        index = position
    }
}
