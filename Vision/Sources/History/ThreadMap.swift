import Foundation

struct ThreadPath: Hashable {
    let threadID: String
    let from: WindowLink
    let to: WindowLink
}

/// A derived index. Moving a pin or restoring its anchor never changes its source thread.
struct ThreadMap: Equatable {
    private var topics = [WindowLink: [String]]()
    private var chains = [String: [WindowLink]]()
    private var connected = [String]()

    init() {}

    init(workspace: UUID, mail: History, timeline: Timeline, placements: [Placement]) {
        guard !placements.isEmpty else { return }
        let notes = Set(mail.notes)
        let stacks = Dictionary(uniqueKeysWithValues: mail.stacks.map { ($0.id, $0.messages) })
        var byMessage = [String: [WindowLink]]()
        var represented = Set<String>()

        // A separately placed answer and a stack containing it are two physical stops.
        // Resolve ties consistently even when moving a pin changes the placement order.
        let items = Set(placements.lazy.map(\.link).filter { $0.workspace == workspace })
        for link in items.sorted(by: { $0.stack == $1.stack ? $0.id < $1.id : !$0.stack }) {
            let ids: [String]
            if link.stack {
                guard let members = stacks[link.id] else { continue }
                ids = members
            } else {
                guard notes.contains(link.id) else { continue }
                ids = [link.id]
            }
            var seen = Set<String>()
            for id in ids {
                guard let thread = timeline.sources[id]?.thread.id else { continue }
                byMessage[id, default: []].append(link)
                if seen.insert(thread).inserted {
                    topics[link, default: []].append(thread)
                    represented.insert(thread)
                }
            }
        }

        // Use the original message order, including separately peeled questions
        // whose Timeline card is shared with the answer. A stack enters each chain
        // once, at the earliest message from that conversation in the stack.
        for thread in mail.threads where represented.contains(thread.id) {
            var seen = Set<WindowLink>()
            for message in thread.messages {
                guard let links = byMessage[message.id] else { continue }
                for link in links where seen.insert(link).inserted {
                    chains[thread.id, default: []].append(link)
                }
            }
            if seen.count > 1 { connected.append(thread.id) }
        }
        connected.sort()
    }

    func threads(at link: WindowLink) -> [String] { topics[link] ?? [] }
    func links(for threadID: String) -> [WindowLink] { chains[threadID] ?? [] }

    /// Reconnect neighboring tracked items when an intermediate anchor is out of view.
    func paths(visible: Set<WindowLink>) -> [ThreadPath] {
        guard visible.count > 1 else { return [] }
        var result = [ThreadPath]()
        for threadID in connected {
            var previous: WindowLink?
            for link in links(for: threadID) where visible.contains(link) {
                if let previous {
                    result.append(ThreadPath(threadID: threadID, from: previous, to: link))
                }
                previous = link
            }
        }
        return result
    }
}
