import Foundation
import Observation

enum Mode: String, Codable {
    case demo = "Sample"
    case snapshot = "Snapshot"
    case live = "Gmail"
}

struct Workspace: Codable {
    var id = UUID()
    var mode: Mode
    var mail: History
    var owner: String?
    var dot: String?
    var next: String?
}

struct WindowLink: Hashable, Codable {
    let workspace: UUID
    let id: String
    var stack = false
}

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
    private(set) var busy = false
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
                warning = "Couldn’t read your saved mail. Showing the sample. Changes will replace local data."
            }
        }
        if let owner = service.owner, let dot = service.dot,
           owner != workspace.owner || dot != workspace.dot || mode != .live {
            workspace = Workspace(mode: .live, mail: History(), owner: owner, dot: dot)
        }
        timeline = Timeline(mail.threads)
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

    private func persist(reindex: Bool = true) {
        if reindex { timeline = Timeline(mail.threads) }
        do {
            var parent = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try parent.setResourceValues(attributes)
            try JSONEncoder().encode(workspace).write(to: file, options: [.atomic, .completeFileProtection])
        } catch {
            warning = "Couldn’t save this change on the device. It may be lost when Dotmail closes."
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

    func remove(_ key: WindowLink) {
        guard key.workspace == id else { return }
        if key.stack { workspace.mail.stacks.removeAll { $0.id == key.id } }
        else { workspace.mail.notes.removeAll { $0 == key.id } }
        persist(reindex: false)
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
