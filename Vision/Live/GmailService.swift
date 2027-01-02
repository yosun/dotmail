import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

/// One device-local profile. No OAuth response or credential is written to the mail archive.
private struct GmailGrant: Codable {
    let clientID, owner, dot, refresh: String

    private static var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.dotmail.vision.gmail.v1",
         kSecAttrAccount as String: "profile"]
    }

    static func read() throws -> Self? {
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw GmailError.keychain }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(self),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var result = SecItemUpdate(Self.key as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            let new = Self.key.merging(attributes) { _, value in value }
            result = SecItemAdd(new as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw GmailError.keychain }
    }

    static func remove() throws {
        let result = SecItemDelete(key as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw GmailError.keychain }
    }
}

@MainActor
private final class GoogleSignInWindow: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: UIWindow
    private var session: ASWebAuthenticationSession?
    private var completion: CheckedContinuation<URL, Error>?

    init(scenes allScenes: Set<UIScene>) throws {
        let scenes = allScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.filter({ $0.activationState == .foregroundActive }).compactMap(\.keyWindow).first
        else { throw GmailError.cancelled }
        self.anchor = window
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }

    func present(_ url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            let browser = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { [self] url, error in
                Task { @MainActor in finish(error == nil ? url : nil) }
            }
            browser.presentationContextProvider = self
            browser.prefersEphemeralWebBrowserSession = true
            session = browser
            if !browser.start() { finish(nil) }
        }
    }

    private func finish(_ url: URL?) {
        session = nil
        if let url { completion?.resume(returning: url) }
        else { completion?.resume(throwing: GmailError.cancelled) }
        completion = nil
    }
}

@MainActor
final class GmailService {
    private let clientID: String
    private let scheme: String
    private let scopes = ["https://www.googleapis.com/auth/gmail.readonly", "https://www.googleapis.com/auth/gmail.send"]
    private var grant: GmailGrant?
    private var cached: (token: String, expiry: Date)?
    private var busy = false

    var configured: Bool { !clientID.isEmpty }
    var owner: String? { grant?.owner }
    var dot: String? { grant?.dot }

    init() {
        let id = Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String ?? ""
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        scheme = id.components(separatedBy: ".").reversed().joined(separator: ".")
        let valid = id.range(of: #"^[a-zA-Z0-9-]{5,180}\.apps\.googleusercontent\.com\z"#, options: .regularExpression)
        clientID = valid != nil && schemes.contains(scheme) ? id : ""
        if configured, let saved = try? GmailGrant.read(), saved.clientID == clientID {
            grant = saved
        }
    }

    private func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess
        else { throw GmailError.unavailable }
        return Data(bytes).gmailBase64
    }

    private func form(_ fields: [String: String]) -> String {
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.percentEncodedQuery!.replacingOccurrences(of: "+", with: "%2B")
    }

    private struct Token: Decodable {
        let access_token: String
        let refresh_token, scope: String?
        let expires_in: Int
    }

    private func token(_ fields: [String: String]) async throws -> Token {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpMethod = "POST"
        request.httpBody = Data(form(fields.merging(["client_id": clientID]) { _, id in id }).utf8)
        let response: Token = try await GoogleTransport.live.fetch(request)
        guard !response.access_token.isEmpty, response.expires_in > 0,
              (response.scope == nil && fields["grant_type"] == "refresh_token") ||
              Set((response.scope ?? "").components(separatedBy: " ")) == Set(scopes)
        else { throw GmailError.permission }
        return response
    }

    private func cache(_ response: Token) {
        cached = (response.access_token, Date().addingTimeInterval(TimeInterval(min(3500, response.expires_in - 90))))
    }

    func connect(owner: String, dot: String) async throws {
        guard configured else { throw GmailError.configuration }
        guard !busy else { throw GmailError.busy }
        busy = true
        defer { busy = false }
        let pair = try GmailPair(owner: owner, dot: dot)
        if let grant, grant.owner != pair.owner || grant.dot != pair.dot { throw GmailError.profile }
        let verifier = try random()
        let state = try random()
        let redirect = scheme + ":/oauth2callback"
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).gmailBase64
        let query = form([
            "client_id": clientID, "response_type": "code", "redirect_uri": redirect,
            "scope": scopes.joined(separator: " "), "login_hint": pair.owner,
            "state": state, "code_challenge": challenge, "code_challenge_method": "S256",
            "access_type": "offline", "prompt": "select_account consent"
        ])
        let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?" + query)!
        let start = ContinuousClock.now
        let callback = try await GoogleSignInWindow(scenes: UIApplication.shared.connectedScenes).present(url, scheme: scheme)
        guard start.duration(to: .now) < .seconds(600),
              callback.scheme == scheme, callback.host == nil, callback.path == "/oauth2callback",
              callback.fragment == nil,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              items.filter({ $0.name == "state" }).map(\.value) == [state],
              !items.contains(where: { $0.name == "error" }),
              items.filter({ $0.name == "code" }).count == 1,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty
        else { throw GmailError.cancelled }
        try Task.checkCancellation()
        let response = try await token(["code": code, "code_verifier": verifier, "redirect_uri": redirect,
                                        "grant_type": "authorization_code"])
        guard let refresh = response.refresh_token, !refresh.isEmpty else { throw GmailError.permission }
        try await GmailAPI(pair: pair, access: response.access_token, transport: .live).verifyProfile()
        let saved = GmailGrant(clientID: clientID, owner: pair.owner, dot: pair.dot, refresh: refresh)
        try saved.save()
        grant = saved
        cache(response)
    }

    func disconnect() throws {
        guard !busy else { throw GmailError.busy }
        try GmailGrant.remove()
        cached = nil
        grant = nil
    }

    private func api() async throws -> GmailAPI {
        guard let grant else { throw GmailError.permission }
        let pair = try GmailPair(owner: grant.owner, dot: grant.dot)
        if let cached, cached.expiry > Date() {
            return GmailAPI(pair: pair, access: cached.token, transport: .live)
        }
        let response = try await token(["grant_type": "refresh_token", "refresh_token": grant.refresh])
        if let rotated = response.refresh_token, !rotated.isEmpty, rotated != grant.refresh {
            let saved = GmailGrant(clientID: clientID, owner: pair.owner, dot: pair.dot, refresh: rotated)
            try saved.save()
            self.grant = saved
        }
        cache(response)
        return GmailAPI(pair: pair, access: response.access_token, transport: .live)
    }

    func sync(page: String? = nil) async throws -> GmailPage {
        guard !busy else { throw GmailError.busy }
        busy = true
        defer { busy = false }
        return try await api().sync(page: page)
    }

    func send(title: String, body: String, replyTo: String? = nil) async throws -> GmailThread {
        guard !busy else { throw GmailError.busy }
        busy = true
        defer { busy = false }
        return try await api().send(title: title, body: body, replyTo: replyTo)
    }
}
