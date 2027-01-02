import Foundation
import Observation

enum Tab: String, CaseIterable, Identifiable {
    case inbox = "Inbox", days = "Days", desktop = "Desktop"
    var id: Self { self }
}

/// Window references include the workspace ID so restored windows cannot accidentally
/// open a message from a different account or imported history.
@MainActor @Observable
final class Mailbox {
    private let service = GmailService()
    private var workspace = Workspace(mode: .demo, mail: .sample())
    private(set) var timeline = Timeline([])
    private(set) var threadMap = ThreadMap()
    private(set) var busy = false
    private(set) var canRetireAnchors = true
    var warning: String?
    var tab = Tab.days
    var focus: String?

    var mode: Mode { workspace.mode }
    var id: UUID { workspace.id }
    var mail: History { workspace.mail }
    var configured: Bool { service.configured }
    var owner: String? { workspace.owner }
    var dot: String? { workspace.dot }
    var hasOlder: Bool { workspace.next != nil }
    var connected: Bool {
        mode == .live && owner != nil && dot != nil && owner == service.owner && dot == service.dot
    }

    private let file = URL.applicationSupportDirectory.appending(path: "Dotmail.workspace")
    init() {
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                workspace = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            } catch {
                // A transient read failure must never delete the owner's ARKit anchors.
                canRetireAnchors = false
                warning = "Couldn’t read your saved mail. Showing the sample. Changes will replace local data."
            }
        }
        if let owner = service.owner, let dot = service.dot,
           owner != workspace.owner || dot != workspace.dot || mode != .live {
            workspace = Workspace(mode: .live, mail: History(), owner: owner, dot: dot)
        }
        timeline = Timeline(mail.threads)
        updateThreads()
    }

    private func updateThreads() {
        let index = ThreadMap(workspace: id, mail: mail, timeline: timeline, placements: placements)
        if index != threadMap { threadMap = index }
    }

    func source(on link: WindowLink, threadID: String) -> Exchange? {
        guard contains(link) else { return nil }
        if link.stack {
            let ids = mail.stacks.first { $0.id == link.id }?.messages ?? []
            for id in ids {
                if let exchange = timeline.sources[id], exchange.thread.id == threadID { return exchange }
            }
        } else if let exchange = timeline.sources[link.id], exchange.thread.id == threadID {
            return exchange
        }
        return nil
    }

    func link(_ id: String, stack: Bool = false) -> WindowLink {
        WindowLink(workspace: self.id, id: id, stack: stack)
    }

    func show(_ message: String) {
        focus = message
        if let source = timeline.sources[message], source.thread.unread {
            change(source.thread.id) { $0.unread = false }
        }
    }

    @discardableResult
    private func persist(reindex: Bool = true) -> Bool {
        if reindex {
            timeline = Timeline(mail.threads)
            updateThreads()
        }
        do {
            var parent = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try parent.setResourceValues(attributes)
            try JSONEncoder().encode(workspace).write(to: file, options: [.atomic, .completeFileProtection])
            canRetireAnchors = true
            return true
        } catch {
            warning = "Couldn’t save this change on the device. It may be lost when Dotmail closes."
            return false
        }
    }

    func change(_ id: String, _ update: (inout MailThread) -> Void) {
        guard let index = workspace.mail.threads.firstIndex(where: { $0.id == id }) else { return }
        update(&workspace.mail.threads[index])
        persist()
    }

    func peel(_ id: String) -> WindowLink {
        workspace.mail.peel(id)
        persist(reindex: false)
        return link(id)
    }

    func peelDay(_ day: Period) -> WindowLink {
        let key = workspace.mail.peelDay(day.id, messages: day.cards.map(\.id))
        persist(reindex: false)
        return link(key, stack: true)
    }

    var placements: [Placement] { workspace.placements ?? [] }

    func contains(_ link: WindowLink) -> Bool { workspace.contains(link) }
    func placement(for link: WindowLink) -> Placement? { workspace.placement(for: link) }

    // Preserve the previous pin until its replacement is safely on disk.
    func place(_ link: WindowLink, at pin: Pin?) throws {
        guard contains(link) else { throw PlacementError.missing }
        let old = workspace
        if let pin { try workspace.place(link, at: pin) }
        else { workspace.unplace(link) }
        guard persist(reindex: false) else {
            workspace = old
            throw PlacementError.save
        }
        updateThreads()
    }

    func remove(_ key: WindowLink) {
        guard contains(key) else { return }
        let old = workspace
        workspace.remove(key)
        if !persist(reindex: false) { workspace = old }
        updateThreads()
    }

    func replace(_ snapshot: History?) {
        guard !busy && mode != .live else { return }
        focus = nil
        tab = .days
        workspace = Workspace(mode: snapshot == nil ? .demo : .snapshot, mail: snapshot ?? .sample())
        persist()
    }

    func connect(_ address: String, _ recipient: String) async throws {
        guard !busy else { throw GmailError.busy }
        busy = true
        defer { busy = false }
        try await service.connect(owner: address, dot: recipient)
        guard let owner = service.owner, let dot = service.dot else { throw GmailError.profile }
        if mode != .live || owner != self.owner || dot != self.dot {
            focus = nil
            tab = .days
            workspace = Workspace(mode: .live, mail: History(), owner: owner, dot: dot)
            persist()
        }
    }

    func disconnect() throws {
        guard !busy else { throw GmailError.busy }
        try service.disconnect()
        focus = nil
        tab = .days
        workspace = Workspace(mode: .demo, mail: .sample())
        try? FileManager.default.removeItem(at: file)
        persist()
    }

    func sync(older: Bool = false) async {
        guard connected && !busy, !older || hasOlder else { return }
        busy = true
        defer { busy = false }
        do {
            let page = try await service.sync(page: older ? workspace.next : nil)
            let previous = timeline.sources
            let overlaps = page.threads.contains { thread in
                thread.messages.contains { previous[$0.id] != nil }
            }
            // Keep the historical cursor when refreshing a page we have already reached.
            // If the entire page is new, continue from it to avoid gaps in the timeline.
            if older || !overlaps { workspace.next = page.next }
            workspace.mail.merge(page.threads.map(MailThread.init))
            persist()
        } catch {
            warning = error.localizedDescription
        }
    }

    func send(title: String, text: String, replyTo: String?) async throws {
        guard connected && !busy else { throw GmailError.busy }
        busy = true
        defer { busy = false }
        let thread = try await service.send(title: title, body: text, replyTo: replyTo)
        workspace.mail.merge([MailThread(thread)])
        if let i = workspace.mail.threads.firstIndex(where: { $0.id == thread.id }) {
            workspace.mail.threads[i].archived = false
        }
        persist()
        focus = thread.messages.last?.id
    }
}

private extension MailThread {
    init(_ thread: GmailThread) {
        self.init(id: thread.id, title: thread.title, unread: thread.messages.last?.mine == false,
                  messages: thread.messages.map {
                      MailMessage(id: $0.id, text: $0.text, mine: $0.mine, date: $0.date)
                  })
    }
}

enum Snapshot {
    static func read(_ url: URL) async throws -> History {
        try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { throw HistoryError.invalid }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: History.limit + 1) ?? Data()
            return try History.decode(data)
        }.value
    }
}
