import Foundation

/// Ephemeral transport. Never follow redirects with a token or an outgoing message.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct GoogleTransport: Sendable {
    typealias Load = @Sendable (URLRequest) async throws -> (Data, Int)
    let load: Load

    static let live: Self = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        return Self { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse, data.count < 4_000_000
            else { throw GmailError.unavailable }
            return (data, response.statusCode)
        }
    }()

    func fetch<T: Decodable>(_ request: URLRequest, sending: Bool = false) async throws -> T {
        let response: (Data, Int)
        do { response = try await load(request) }
        catch { throw sending ? GmailError.uncertain : GmailError.unavailable }
        switch response.1 {
        case 200: break
        case 400 where request.url?.host == "oauth2.googleapis.com": throw GmailError.permission
        case 401, 403: throw GmailError.permission
        case 404: throw GmailError.thread
        case 400, 429: throw sending ? GmailError.rejected : GmailError.unavailable
        default: throw sending ? GmailError.uncertain : GmailError.unavailable
        }
        guard let value = try? JSONDecoder().decode(T.self, from: response.0)
        else { throw sending ? GmailError.uncertain : GmailError.unavailable }
        return value
    }
}

struct GmailAPI: Sendable {
    let pair: GmailPair
    let access: String
    let transport: GoogleTransport

    private func request(_ path: String, _ query: [String: String] = [:]) -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "gmail.googleapis.com"
        components.path = "/gmail/v1/users/me/" + path
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        return request
    }

    func verifyProfile() async throws {
        struct Profile: Decodable { let emailAddress: String }
        let profile: Profile = try await transport.fetch(request("profile"))
        guard profile.emailAddress.lowercased() == pair.owner else { throw GmailError.profile }
    }

    private struct Entry {
        let threadID: String
        let title: String
        let message: GmailMessage
    }

    private func retrieve(_ id: String) async throws -> Entry? {
        guard GmailPair.validID(id) else { return nil }
        let path = "messages/" + id
        let meta: GmailResource
        let full: GmailResource
        do {
            meta = try await transport.fetch(request(path, ["format": "metadata"]))
            guard meta.id == id, pair.envelope(meta) != nil else { return nil }
            full = try await transport.fetch(request(path, ["format": "full"]))
        } catch GmailError.thread { return nil } // Removed between listing and loading.
        guard full.id == id, full.threadId == meta.threadId, let info = pair.envelope(full)
        else { return nil }
        let text = full.payload?.plainText() ?? "[No UTF-8 plain text. View this message in Gmail.]"
        return Entry(threadID: full.threadId, title: info.title,
                     message: GmailMessage(id: id, text: text, mine: info.mine, date: info.date))
    }

    func sync(page: String?) async throws -> GmailPage {
        struct List: Decodable {
            struct Hit: Decodable { let id: String }
            let messages: [Hit]?
            let nextPageToken: String?
        }
        try await verifyProfile()
        let search = "{(from:\(pair.dot) to:\(pair.owner)) (from:\(pair.owner) to:\(pair.dot))}"
        var query = ["q": search, "maxResults": "15"]
        query["pageToken"] = page
        let list: List = try await transport.fetch(request("messages", query))
        let ids = (list.messages ?? []).map(\.id)
        var entries: [Entry] = []
        // Keep the number of simultaneous message bodies bounded.
        for start in stride(from: 0, to: ids.count, by: 3) {
            try await withThrowingTaskGroup(of: Entry?.self) { group in
                for id in ids[start...].prefix(3) { group.addTask { try await retrieve(id) } }
                for try await entry in group {
                    if let entry { entries.append(entry) }
                }
            }
        }
        entries.sort { ($0.message.date, $0.message.id) < ($1.message.date, $1.message.id) }
        let groups = Dictionary(grouping: entries, by: \.threadID)
        let threads = groups.map { id, entries in
            GmailThread(id: id, title: entries[0].title, messages: entries.map(\.message))
        }.sorted { ($0.messages.last?.date ?? 0) > ($1.messages.last?.date ?? 0) }
        return GmailPage(threads: threads, next: list.nextPageToken)
    }

    private func replyParent(_ id: String) async throws -> GmailPair.Envelope {
        guard GmailPair.validID(id) else { throw GmailError.thread }
        struct Thread: Decodable { let id: String; let messages: [GmailResource] }
        let thread: Thread = try await transport.fetch(request("threads/" + id, ["format": "metadata"]))
        guard thread.id == id, !thread.messages.isEmpty else { throw GmailError.thread }
        // Never trust reply headers supplied by an imported file or an old local cache.
        let messages = try thread.messages.map { message in
            guard message.threadId == id, let info = pair.envelope(message) else { throw GmailError.thread }
            return info
        }
        return messages.max { $0.date < $1.date }!
    }

    func send(title: String, body: String, replyTo: String?) async throws -> GmailThread {
        try await verifyProfile()
        let parent: GmailPair.Envelope?
        if let replyTo { parent = try await replyParent(replyTo) } else { parent = nil }
        let raw = try pair.outgoing(title: title, body: body, parent: parent)
        var payload = ["raw": raw]
        payload["threadId"] = replyTo
        var send = request("messages/send")
        send.httpMethod = "POST"
        send.httpBody = try JSONEncoder().encode(payload)
        send.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try Task.checkCancellation()
        // One submission only. A timeout or malformed receipt may still mean it arrived.
        let receipt: GmailResource = try await transport.fetch(send, sending: true)
        guard GmailPair.validID(receipt.id), GmailPair.validID(receipt.threadId),
              replyTo == nil || receipt.threadId == replyTo else { throw GmailError.uncertain }
        let date = receipt.internalDate.flatMap(Int64.init) ?? Int64(Date().timeIntervalSince1970 * 1_000)
        return GmailThread(id: receipt.threadId, title: title,
                           messages: [GmailMessage(id: receipt.id, text: body, mine: true, date: date)])
    }
}
