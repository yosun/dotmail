import Foundation

struct GmailPage: Sendable {
    let threads: [GmailThread]
    let next: String?
}

struct GmailThread: Sendable {
    let id: String
    let title: String
    let messages: [GmailMessage]
}

struct GmailMessage: Sendable {
    let id: String
    let text: String
    let mine: Bool
    let date: Int64
}

enum GmailError: LocalizedError {
    case configuration, address, busy, cancelled, permission, profile, keychain
    case message, thread, unavailable, rejected, uncertain

    var errorDescription: String? {
        switch self {
        case .configuration: "Configure the Google iOS client ID and its reversed URL scheme in Xcode."
        case .address: "Enter your primary Gmail or Workspace address and your Dot’s @dotmail.com address."
        case .busy: "Finish the current Gmail operation first."
        case .cancelled: "Google sign-in was cancelled or expired."
        case .permission: "Reconnect to Google and allow both Gmail read and send permissions."
        case .profile: "The signed-in Google account does not match your primary address."
        case .keychain: "Unlock the device and check the app’s Keychain access."
        case .message: "Use a single-line subject (up to 200 characters) and a message (up to 50,000 characters)."
        case .thread: "Couldn’t verify this conversation and its participants. Refresh or check Gmail."
        case .unavailable: "Gmail is unavailable. Check your connection and try again later."
        case .rejected: "Gmail declined to send the message. Check permissions and account limits."
        case .uncertain: "Delivery is uncertain. Check Gmail Sent before sending again. Dotmail won’t retry."
        }
    }
}

extension Data {
    var gmailBase64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(gmailBase64: String) {
        let data = gmailBase64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: data + String(repeating: "=", count: (4 - data.utf8.count % 4) % 4))
    }
}

/// Gmail parses MIME for us. Ignore attachments, HTML and forwarded message parts.
struct GmailResource: Decodable {
    struct Part: Decodable {
        struct Header: Decodable { let name, value: String }
        struct Body: Decodable { let data: String? }
        let headers: [Header]?
        let mimeType, filename: String?
        let body: Body?
        let parts: [Part]?

        func values(_ key: String) -> [String] {
            (headers ?? []).filter { $0.name.lowercased() == key }.map {
                $0.value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        func single(_ key: String) -> String? {
            let matches = values(key)
            return matches.count == 1 ? matches[0] : nil
        }

        func plainText() -> String? {
            guard (filename ?? "").isEmpty,
                  !values("content-disposition").contains(where: { $0.lowercased().hasPrefix("attachment") })
            else { return nil }
            let type = mimeType?.lowercased() ?? ""
            if type.hasPrefix("multipart/") {
                for part in parts ?? [] {
                    if let text = part.plainText() { return text }
                }
            }
            guard type == "text/plain", let data = body?.data,
                  let bytes = Data(gmailBase64: data), let text = String(data: bytes, encoding: .utf8)
            else { return nil }
            return String(text.prefix(50_000))
        }
    }

    let id, threadId: String
    let labelIds: [String]?
    let internalDate: String?
    let sizeEstimate: Int?
    let payload: Part?
}

struct GmailPair: Sendable {
    let owner, dot: String

    init(owner: String, dot: String) throws {
        self.owner = owner.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.dot = dot.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let address = #"^[a-z0-9_+-][a-z0-9._+-]{0,63}@[a-z0-9][a-z0-9.-]*\.[a-z]{2,63}\z"#
        guard [self.owner, self.dot].allSatisfy({
            $0.utf8.count <= 254 && !$0.contains("..") && $0.range(of: address, options: .regularExpression) != nil
        }), self.dot.hasSuffix("@dotmail.com"), !self.owner.hasSuffix("@dotmail.com")
        else { throw GmailError.address }
    }

    static func validID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9_-]{1,200}\z"#, options: .regularExpression) != nil
    }

    private func address(_ value: String?) -> String? {
        guard let text = value?.lowercased() else { return nil }
        // A single, unambiguous mailbox. Reject groups, comments and extra addresses.
        if text == owner || text == dot { return text }
        guard let start = text.firstIndex(of: "<"), text.hasSuffix(">"),
              text[..<start].rangeOfCharacter(from: CharacterSet(charactersIn: ",:;()<>@\r\n")) == nil
        else { return nil }
        let mailbox = String(text[start...].dropFirst().dropLast())
        return mailbox == owner || mailbox == dot ? mailbox : nil
    }

    struct Envelope: Sendable {
        let title, mid: String
        let references: [String]
        let mine: Bool
        let date: Int64
    }

    private func validMID(_ value: String) -> Bool {
        value.range(of: #"^<[A-Za-z0-9._+=%-]{1,255}@[A-Za-z0-9.-]{1,255}>\z"#, options: .regularExpression) != nil
    }

    private func subjectText(_ raw: String) -> String {
        let unfolded = raw.replacingOccurrences(of: #"\r?\n[ \t]+"#, with: " ", options: .regularExpression)
        // Some Gmail payloads preserve our encoded words in the Subject field.
        let words = unfolded.split(separator: " ")
        guard !words.isEmpty else { return unfolded }
        var text = ""
        for word in words {
            guard word.uppercased().hasPrefix("=?UTF-8?B?"), word.hasSuffix("?="),
                  let bytes = Data(base64Encoded: String(word.dropFirst(10).dropLast(2))),
                  let chunk = String(data: bytes, encoding: .utf8),
                  chunk.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            else { return unfolded }
            text += chunk
        }
        return text
    }

    func envelope(_ item: GmailResource) -> Envelope? {
        let labels = Set(item.labelIds ?? [])
        guard Self.validID(item.id), Self.validID(item.threadId),
              (item.sizeEstimate ?? 0) <= 2_000_000,
              let date = item.internalDate.flatMap(Int64.init), date > 0,
              labels.isDisjoint(with: ["DRAFT", "SPAM", "TRASH"]),
              let h = item.payload, ["cc", "bcc", "resent-from", "resent-to", "resent-cc", "resent-bcc"]
                .allSatisfy({ h.values($0).isEmpty }),
              let from = address(h.single("from")), let to = address(h.single("to")), from != to,
              ["reply-to", "sender"].allSatisfy({ h.values($0).isEmpty || address(h.single($0)) == from }),
              let mid = h.single("message-id"), validMID(mid)
        else { return nil }
        if from == owner {
            guard labels.contains("SENT") else { return nil }
        } else {
            // Use only the first receiving verdict, never a later forwarded header.
            guard let auth = h.values("authentication-results").first?.lowercased() else { return nil }
            let verdicts = auth.components(separatedBy: ";").map {
                $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            let passed = #"^dmarc=pass(?: \([^()]*\))? header\.from=dotmail\.com(?: |\z)"#
            guard verdicts.first == "mx.google.com", verdicts.dropFirst().contains(where: {
                $0.range(of: passed, options: .regularExpression) != nil
            }) else { return nil }
        }
        let refs = (h.single("references") ?? "").split(whereSeparator: \.isWhitespace)
            .map(String.init).filter(validMID)
        let title = subjectText(h.single("subject") ?? "")
        return Envelope(title: title, mid: mid, references: refs, mine: from == owner, date: date)
    }

    /// Each encoded word fits on one RFC 2047 line and ends at a UTF-8 scalar boundary.
    private func subject(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) { return text }
        var words: [String] = []
        var chunk = Data()
        for scalar in text.unicodeScalars {
            let bytes = String(scalar).utf8
            if chunk.count + bytes.count > 42 {
                words.append("=?UTF-8?B?" + chunk.base64EncodedString() + "?=")
                chunk.removeAll()
            }
            chunk.append(contentsOf: bytes)
        }
        words.append("=?UTF-8?B?" + chunk.base64EncodedString() + "?=")
        return words.joined(separator: "\r\n ")
    }

    func outgoing(title: String, body: String, parent: Envelope?) throws -> String {
        guard (1...200).contains(title.unicodeScalars.count),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              (1...50_000).contains(body.unicodeScalars.count),
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw GmailError.message }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .gmt
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let domain = owner.split(separator: "@")[1]
        var headers = [
            "From: \(owner)", "To: \(dot)", "Date: \(format.string(from: Date()))",
            "Message-ID: <\(UUID().uuidString)@\(domain)>", "Subject: \(subject(title))"
        ]
        if let parent {
            func base(_ value: String) -> String {
                value.replacingOccurrences(of: #"^(?:[Rr][Ee]:[ \t]*)+"#, with: "", options: .regularExpression)
            }
            guard base(parent.title) == base(title), validMID(parent.mid) else { throw GmailError.thread }
            let refs = (parent.references.filter(validMID) + [parent.mid]).suffix(40)
            headers.append("In-Reply-To: \(parent.mid)")
            headers.append("References: " + refs.joined(separator: "\r\n "))
        }
        headers += ["MIME-Version: 1.0", "Content-Type: text/plain; charset=UTF-8", "Content-Transfer-Encoding: base64"]
        let text = body.replacingOccurrences(of: #"\r\n|\r|\n"#, with: "\r\n", options: .regularExpression)
        let encoded = Data(text.utf8).base64EncodedString(options: .lineLength76Characters)
        return Data((headers.joined(separator: "\r\n") + "\r\n\r\n" + encoded + "\r\n").utf8).gmailBase64
    }
}
