import Foundation

// Standalone offline checks. This file is excluded from the app target.
private let owner = "crew+dot@example.org"
private let dot = "fiction@dotmail.com"
private let auth = "mx.google.com;\r\n dkim=pass; dmarc=pass (p=REJECT sp=REJECT dis=NONE) header.from=dotmail.com"

private func fixture(_ change: [String: String] = [:], labels: [String] = ["INBOX"],
                     id: String = "in123", more: [[String: String]] = []) -> [String: Any] {
    let headers = [
        "From": "Dot <\(dot)>", "To": owner, "Subject": "Re: Location budget",
        "Message-ID": "<test@example.org>", "References": "<original@example.org>",
        "Authentication-Results": auth
    ].merging(change) { _, value in value }.map { ["name": $0.key, "value": $0.value] } + more
    return [
        "id": id, "threadId": "abc", "internalDate": "1720000000000", "sizeEstimate": 1024, "labelIds": labels,
        "payload": [
            "headers": headers, "mimeType": "multipart/mixed",
            "parts": [
                ["mimeType": "text/plain", "filename": "attachment.txt",
                 "body": ["data": Data("Not the message".utf8).gmailBase64]],
                ["mimeType": "multipart/alternative", "parts": [
                    ["mimeType": "text/html", "body": ["data": Data("<b>HTML</b>".utf8).gmailBase64]],
                    ["mimeType": "text/plain", "body": ["data": Data("$320 left 🎥".utf8).gmailBase64]]
                ]]
            ]
        ]
    ]
}

private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
private func resource(_ object: Any) -> GmailResource { try! JSONDecoder().decode(GmailResource.self, from: json(object)) }

private actor FakeGoogle {
    enum Scenario { case normal, wrongProfile, mixedThread, noReceipt }
    let scenario: Scenario
    var submissions = 0
    init(_ scenario: Scenario) { self.scenario = scenario }

    func reply(_ request: URLRequest) throws -> (Data, Int) {
        guard let url = request.url, url.scheme == "https", url.host == "gmail.googleapis.com",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer imaginary"
        else { fatalError("Invalid request") }
        switch url.lastPathComponent {
        case "profile": return (json(["emailAddress": scenario == .wrongProfile ? "other@example.org" : owner]), 200)
        case "messages":
            precondition(url.absoluteString.contains("crew%2Bdot"))
            return (json(["messages": [["id": "in123"], ["id": "other"]], "nextPageToken": "another"]), 200)
        case "other":
            precondition(url.query == "format=metadata", "Unrelated mail body must not be fetched")
            return (json(fixture(["To": "other@example.org"], id: "other")), 200)
        case "in123": return (json(fixture()), 200)
        case "abc":
            precondition(url.query == "format=metadata")
            var messages = [fixture()]
            if scenario == .mixedThread { messages.append(fixture(["Cc": "other@example.org"])) }
            return (json(["id": "abc", "messages": messages]), 200)
        case "send":
            submissions += 1
            precondition(request.httpMethod == "POST")
            let payload = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
            let raw = String(decoding: Data(gmailBase64: payload["raw"]!)!, as: UTF8.self)
            precondition(payload["threadId"] == "abc")
            precondition(raw.contains("From: \(owner)\r\nTo: \(dot)\r\n"))
            precondition(raw.contains("Subject: Location budget\r\nIn-Reply-To: <test@example.org>"))
            precondition(raw.contains("References: <original@example.org>\r\n <test@example.org>"))
            precondition(!raw.contains("Bcc:") && raw.contains("Content-Transfer-Encoding: base64"))
            if scenario == .noReceipt { throw URLError(.timedOut) }
            return (json(["id": "sent1", "threadId": "abc"]), 200)
        default: fatalError("Unexpected Gmail route")
        }
    }
}

@main
struct GmailChecks {
    static func main() async throws {
        let pair = try GmailPair(owner: owner, dot: dot)
        precondition((try? GmailPair(owner: owner, dot: "other@example.org")) == nil)
        precondition((try? GmailPair(owner: owner, dot: "a@dotmail.com\r\nBcc:b@dotmail.com")) == nil)
        precondition((try? GmailPair(owner: dot, dot: dot)) == nil)
        let message = resource(fixture())
        precondition(pair.envelope(message)?.mine == false)
        precondition(message.payload?.plainText() == "$320 left 🎥")
        for changed in [
            ["From": owner], ["To": "elsewhere@example.org"], ["Cc": "friend@example.org"], ["Bcc": ""],
            ["From": "\(dot), Friend <\(dot)>"], ["Message-ID": "missing"], ["Reply-To": "other@example.org"],
            ["Resent-From": "other@example.org"], ["Sender": "other@example.org"],
            ["Authentication-Results": "evil.example; dmarc=pass header.from=dotmail.com"],
            ["Authentication-Results": auth + ".evil"], ["Authentication-Results": "mx.google.com; dmarc=fail"]
        ] { precondition(pair.envelope(resource(fixture(changed))) == nil) }
        let duplicate = fixture(more: [["name": "From", "value": dot]])
        precondition(pair.envelope(resource(duplicate)) == nil)
        precondition(pair.envelope(resource(fixture(labels: ["TRASH"]))) == nil)
        precondition(pair.envelope(resource(fixture(labels: []))) != nil)
        let sent = ["To": dot, "From": owner]
        precondition(pair.envelope(resource(fixture(sent))) == nil)
        precondition(pair.envelope(resource(fixture(sent, labels: ["SENT"])))?.mine == true)
        for bad in ["", "Budget\r\nBcc: friend@example.org", String(repeating: "a", count: 201)] {
            precondition((try? pair.outgoing(title: bad, body: "Hello", parent: nil)) == nil)
        }
        precondition((try? pair.outgoing(title: "Changed", body: "Hi", parent: pair.envelope(message))) == nil)
        let title = String(repeating: "Lights 💡 ", count: 12)
        let encoded = try pair.outgoing(title: title, body: "Okay", parent: nil)
        let mime = String(decoding: Data(gmailBase64: encoded)!, as: UTF8.self)
        let subject = mime.components(separatedBy: "Subject: ")[1].components(separatedBy: "\r\nMIME-Version:")[0]
        precondition(pair.envelope(resource(fixture(["Subject": subject])))?.title == title)
        precondition(!mime.contains("In-Reply-To:"))
        for scenario in [FakeGoogle.Scenario.normal, .mixedThread, .wrongProfile, .noReceipt] {
            let server = FakeGoogle(scenario)
            let api = GmailAPI(pair: pair, access: "imaginary", transport: GoogleTransport { try await server.reply($0) })
            if scenario == .normal {
                let page = try await api.sync(page: nil)
                precondition(page.threads.count == 1 && page.threads[0].messages[0].text == "$320 left 🎥")
                precondition(page.next == "another")
            }
            do {
                let result = try await api.send(title: "Location budget", body: "Hi\r\nBcc: body text", replyTo: "abc")
                precondition(scenario == .normal && result.messages[0].id == "sent1")
            } catch GmailError.profile { precondition(scenario == .wrongProfile) }
            catch GmailError.thread { precondition(scenario == .mixedThread) }
            catch GmailError.uncertain { precondition(scenario == .noReceipt) }
            let count = await server.submissions
            precondition(count == (scenario == .normal || scenario == .noReceipt ? 1 : 0))
        }
        print("Gmail checks passed using only fictional data and in-memory HTTP responses.")
    }
}
