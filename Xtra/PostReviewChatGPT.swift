import CryptoKit
import Foundation
import Security
import SwiftUI
import UIKit
import WebKit

// ChatGPT subscription sign-in for Post Reviews, based on Twidget's public-client OAuth:
// PKCE, state, nonce, and a loopback redirect. The in-app browser catches
// `http://127.0.0.1:<port>/auth/callback` itself, because iOS Safari often cannot reach
// a listener on this device.

enum ChatGPTAuthError: Error {
    case cancelled
    case timedOut
    case failed(String)
    
    var message: String {
        switch self {
        case .cancelled: "ChatGPT sign-in was cancelled."
        case .timedOut: "ChatGPT sign-in timed out. Try again."
        case .failed(let detail): detail
        }
    }
}

struct ChatGPTSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var clientID: String
    var subject: String
    var email: String?
    var scope: String?
}

enum ChatGPTAuth {
    private static let hostKey = "com.xtra.chatgpt.host"
    private static let sessionAccount = "chatgptSession"
    
    static var session: ChatGPTSession? {
        get {
            guard let raw = PostReviewSecrets.read(sessionAccount),
                  let data = raw.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(ChatGPTSession.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue),
               let raw = String(data: data, encoding: .utf8) {
                PostReviewSecrets.write(sessionAccount, raw)
            } else {
                PostReviewSecrets.write(sessionAccount, "")
            }
        }
    }
    
    static var isSignedIn: Bool {
        !(session?.refreshToken ?? "").isEmpty
    }
    
    static var signedInEmail: String? {
        session?.email?.nilIfBlank
    }
    
    static func signOut() async {
        let current = session
        session = nil
        guard let current else { return }
        do {
            let discovery = try await jsonGET("https://auth.openai.com/.well-known/openid-configuration")
            guard let endpoint = discovery["revocation_endpoint"] as? String,
                  endpoint.hasPrefix("https://auth.openai.com/") else { return }
            _ = try await formPOST(endpoint, [
                "token": current.refreshToken,
                "token_type_hint": "refresh_token",
                "client_id": current.clientID
            ])
        } catch {
            // Local sign-out still stands if OpenAI cannot be reached.
        }
    }
    
    static func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard var current = session, !current.refreshToken.isEmpty else {
            throw TweetReviewError.missingKey
        }
        if !forceRefresh, current.expiresAt.timeIntervalSinceNow > 60, !current.accessToken.isEmpty {
            return current.accessToken
        }
        let tokens = try await tokenRequest([
            "grant_type": "refresh_token",
            "client_id": current.clientID,
            "refresh_token": current.refreshToken,
            "resource": "https://api.openai.com/v1"
        ])
        guard let access = tokens["access_token"] as? String, !access.isEmpty else {
            session = nil
            throw TweetReviewError.authentication
        }
        if let scope = tokens["scope"] as? String,
           !scope.split(separator: " ").contains("chatgpt.tokens.use.direct") {
            session = nil
            throw TweetReviewError.authentication
        }
        current.accessToken = access
        if let refresh = tokens["refresh_token"] as? String, !refresh.isEmpty {
            current.refreshToken = refresh
        }
        if let expires = tokens["expires_in"] as? Int {
            current.expiresAt = Date().addingTimeInterval(TimeInterval(expires))
        } else if let expires = tokens["expires_in"] as? Double {
            current.expiresAt = Date().addingTimeInterval(expires)
        }
        if let scope = tokens["scope"] as? String { current.scope = scope }
        session = current
        return access
    }
    
    @MainActor
    static func signIn(present: @escaping (URL) -> Void, dismiss: @escaping () -> Void) async throws {
        let previous = session
        let host = persistedHost()
        let state = randomToken()
        let nonce = randomToken()
        let verifier = randomToken()
        let port = UInt16.random(in: 49152...65535)
        let redirect = "http://127.0.0.1:\(port)/auth/callback"
        expectedRedirect = redirect
        expectedState = state
        defer {
            expectedRedirect = ""
            expectedState = ""
            finishBrowser(.failure(ChatGPTAuthError.cancelled))
        }
        var params: [(String, String)] = [
            ("client_id", previous?.clientID ?? "dynamic_agent_client"),
            ("ext_agent_host_id", host),
            ("response_type", "code"),
            ("redirect_uri", redirect),
            ("scope", "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"),
            ("resource", "https://api.openai.com/v1"),
            ("state", state),
            ("nonce", nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", sha256Base64URL(verifier))
        ]
        if previous == nil {
            params.append(("agent_name_hint", "Xtra"))
        }
        guard var components = URLComponents(string: "https://auth.openai.com/api/accounts/authorize") else {
            throw ChatGPTAuthError.failed("Couldn't start ChatGPT sign-in.")
        }
        components.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let authorizeURL = components.url else {
            throw ChatGPTAuthError.failed("Couldn't start ChatGPT sign-in.")
        }
        present(authorizeURL)
        let callback: URL
        do {
            callback = try await waitForBrowserCallback(timeout: 180)
        } catch {
            dismiss()
            throw error
        }
        dismiss()
        if callback.queryValue("state") != state {
            throw ChatGPTAuthError.failed("ChatGPT sign-in returned an unexpected response.")
        }
        if callback.queryValue("error") != nil {
            throw ChatGPTAuthError.cancelled
        }
        let client = callback.queryValue("client_id") ?? previous?.clientID
        guard let client, !client.isEmpty, client != "dynamic_agent_client" else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in didn't return a client.")
        }
        if let previous, client != previous.clientID {
            throw ChatGPTAuthError.failed("ChatGPT sign-in returned a different account.")
        }
        guard let code = callback.queryValue("code"), !code.isEmpty else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in didn't return a code.")
        }
        let tokens = try await tokenRequest([
            "grant_type": "authorization_code",
            "client_id": client,
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": redirect,
            "resource": "https://api.openai.com/v1"
        ])
        let scope = tokens["scope"] as? String ?? ""
        guard scope.split(separator: " ").contains("chatgpt.tokens.use.direct") else {
            throw ChatGPTAuthError.failed("This ChatGPT plan can't be used for reviews.")
        }
        guard let idToken = tokens["id_token"] as? String else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in didn't return an identity token.")
        }
        let identity = try await validateIdentity(idToken, client: client, nonce: nonce)
        if let previous, identity.subject != previous.subject {
            throw ChatGPTAuthError.failed("Sign in with the same ChatGPT account, or sign out first.")
        }
        guard let access = tokens["access_token"] as? String, !access.isEmpty,
              let refresh = tokens["refresh_token"] as? String, !refresh.isEmpty else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in didn't return a session.")
        }
        let expires: TimeInterval
        if let value = tokens["expires_in"] as? Int {
            expires = TimeInterval(value)
        } else if let value = tokens["expires_in"] as? Double {
            expires = value
        } else {
            expires = 3600
        }
        session = ChatGPTSession(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(expires),
            clientID: client,
            subject: identity.subject,
            email: identity.email,
            scope: scope
        )
    }
    
    @MainActor
    static func finishBrowser(_ result: Result<URL, Error>) {
        guard let waiter = browserWaiter else { return }
        browserWaiter = nil
        waiter.resume(with: result)
    }
    
    @MainActor
    static func handleBrowserURL(_ url: URL) -> Bool {
        guard isLoopbackCallback(url) else { return false }
        finishBrowser(.success(url))
        return true
    }
    
    @MainActor
    private static var browserWaiter: CheckedContinuation<URL, Error>?
    @MainActor
    private static var expectedRedirect = ""
    @MainActor
    private static var expectedState = ""
    
    @MainActor
    private static func waitForBrowserCallback(timeout: TimeInterval) async throws -> URL {
        try await withThrowingTaskGroup(of: URL.self) { group in
            group.addTask { @MainActor in
                try await withCheckedThrowingContinuation { continuation in
                    browserWaiter = continuation
                }
            }
            group.addTask { @MainActor in
                try await Task.sleep(for: .seconds(timeout))
                finishBrowser(.failure(ChatGPTAuthError.timedOut))
                throw ChatGPTAuthError.timedOut
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
    
    private static func isLoopbackCallback(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        guard host == "127.0.0.1" || host == "localhost" else { return false }
        guard url.path == "/auth/callback" else { return false }
        if expectedRedirect.isEmpty { return true }
        return url.port == URL(string: expectedRedirect)?.port || url.port == nil
    }
    
    private static func persistedHost() -> String {
        if let saved = UserDefaults.standard.string(forKey: hostKey), !saved.isEmpty {
            return saved
        }
        let host = "urn:uuid:\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(host, forKey: hostKey)
        return host
    }
    
    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }
    
    private static func sha256Base64URL(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64URLEncodedString()
    }
    
    private static func tokenRequest(_ values: [String: String]) async throws -> [String: Any] {
        let (data, status) = try await formPOST("https://auth.openai.com/api/accounts/oauth/token", values)
        if values["grant_type"] == "refresh_token", status == 401 || (status == 400 && invalidGrant(data)) {
            session = nil
            throw TweetReviewError.authentication
        }
        guard (200...299).contains(status),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChatGPTAuthError.failed("OpenAI couldn't finish ChatGPT sign-in.")
        }
        return root
    }
    
    private static func invalidGrant(_ data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if let error = root["error"] as? [String: Any], (error["code"] as? String) == "invalid_grant" {
            return true
        }
        return (root["error"] as? String) == "invalid_grant"
    }
    
    private static func validateIdentity(_ token: String, client: String, nonce: String) async throws -> (subject: String, email: String?) {
        let parts = token.split(separator: ".").map(String.init)
        guard parts.count == 3,
              let headerData = Data(base64URLEncoded: parts[0]),
              let claimsData = Data(base64URLEncoded: parts[1]),
              let signature = Data(base64URLEncoded: parts[2]),
              let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let claims = try? JSONSerialization.jsonObject(with: claimsData) as? [String: Any] else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in returned an unreadable identity token.")
        }
        guard (header["alg"] as? String) == "RS256", let kid = header["kid"] as? String else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in used an unexpected signing method.")
        }
        let discovery = try await jsonGET("https://auth.openai.com/.well-known/openid-configuration")
        guard let issuer = discovery["issuer"] as? String,
              let jwksURI = discovery["jwks_uri"] as? String,
              jwksURI.hasPrefix("https://auth.openai.com/") else {
            throw ChatGPTAuthError.failed("Couldn't load OpenAI's signing keys.")
        }
        let jwks = try await jsonGET(jwksURI)
        guard let keys = jwks["keys"] as? [[String: Any]],
              let key = keys.first(where: { ($0["kid"] as? String) == kid && ($0["kty"] as? String) == "RSA" }),
              let n = key["n"] as? String, let e = key["e"] as? String,
              let modulus = Data(base64URLEncoded: n), let exponent = Data(base64URLEncoded: e),
              let publicKey = rsaPublicKey(modulus: modulus, exponent: exponent) else {
            throw ChatGPTAuthError.failed("Couldn't verify the ChatGPT identity token.")
        }
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        var error: Unmanaged<CFError>?
        let ok = SecKeyVerifySignature(
            publicKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            signed as CFData,
            signature as CFData,
            &error
        )
        guard ok else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in identity check failed.")
        }
        guard (claims["iss"] as? String) == "https://auth.openai.com",
              (claims["iss"] as? String) == issuer,
              (claims["nonce"] as? String) == nonce,
              let subject = claims["sub"] as? String, !subject.isEmpty else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in identity check failed.")
        }
        let audiences: [String]
        if let list = claims["aud"] as? [String] {
            audiences = list
        } else if let one = claims["aud"] as? String {
            audiences = [one]
        } else {
            audiences = []
        }
        guard audiences.contains(client), audiences.count == 1 || (claims["azp"] as? String) == client else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in identity check failed.")
        }
        let exp: TimeInterval
        if let value = claims["exp"] as? Int { exp = TimeInterval(value) }
        else if let value = claims["exp"] as? Double { exp = value }
        else { throw ChatGPTAuthError.failed("ChatGPT sign-in identity check failed.") }
        guard exp > Date().timeIntervalSince1970 else {
            throw ChatGPTAuthError.failed("ChatGPT sign-in expired. Try again.")
        }
        return (subject, claims["email"] as? String)
    }
    
    private static func jsonGET(_ url: String) async throws -> [String: Any] {
        guard let endpoint = URL(string: url) else {
            throw ChatGPTAuthError.failed("Couldn't reach OpenAI.")
        }
        let (data, response) = try await URLSession.shared.data(from: endpoint)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChatGPTAuthError.failed("Couldn't reach OpenAI.")
        }
        return root
    }
    
    private static func formPOST(_ url: String, _ values: [String: String]) async throws -> (Data, Int) {
        guard let endpoint = URL(string: url) else {
            throw ChatGPTAuthError.failed("Couldn't reach OpenAI.")
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = values
            .map { "\($0.key.formEncoded)=\($0.value.formEncoded)" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    
    private static func rsaPublicKey(modulus: Data, exponent: Data) -> SecKey? {
        let body = derInteger(modulus) + derInteger(exponent)
        let pkcs1 = derSequence(body)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        return SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, nil)
    }
    
    private static func derSequence(_ body: Data) -> Data {
        der(tag: 0x30, body: body)
    }
    
    private static func derInteger(_ value: Data) -> Data {
        var bytes = value
        while bytes.count > 1, bytes.first == 0 { bytes.removeFirst() }
        if let first = bytes.first, first & 0x80 != 0 {
            bytes.insert(0, at: 0)
        }
        return der(tag: 0x02, body: bytes)
    }
    
    private static func der(tag: UInt8, body: Data) -> Data {
        var out = Data([tag])
        if body.count < 128 {
            out.append(UInt8(body.count))
        } else if body.count < 256 {
            out.append(contentsOf: [0x81, UInt8(body.count)])
        } else {
            out.append(contentsOf: [0x82, UInt8(body.count >> 8), UInt8(body.count & 0xff)])
        }
        out.append(body)
        return out
    }
}

struct ChatGPTSignInBrowser: View {
    let url: URL
    let onClose: () -> Void
    
    var body: some View {
        NavigationStack {
            ChatGPTSignInWebView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("ChatGPT")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            ChatGPTAuth.finishBrowser(.failure(ChatGPTAuthError.cancelled))
                            onClose()
                        }
                    }
                }
        }
    }
}

private struct ChatGPTSignInWebView: UIViewRepresentable {
    let url: URL
    
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        webView.load(URLRequest(url: url))
        return webView
    }
    
    func updateUIView(_ webView: WKWebView, context: Context) {}
    
    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url, ChatGPTAuth.handleBrowserURL(url) {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
        
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if let url = webView.url, ChatGPTAuth.handleBrowserURL(url) { return }
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
            if let failing = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
               ChatGPTAuth.handleBrowserURL(failing) {
                return
            }
        }
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    
    init?(base64URLEncoded value: String) {
        var base64 = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        self.init(base64Encoded: base64)
    }
}

private extension String {
    var formEncoded: String {
        addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+"))) ?? self
    }
    
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private extension URL {
    func queryValue(_ name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }
}
