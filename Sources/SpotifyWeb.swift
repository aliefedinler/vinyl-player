// Likes: saves and checks songs in the user's Spotify library through the Spotify Web API.
//
// AppleScript cannot like a song, so this part signs in to Spotify. It uses a Client ID from a
// developer app the user makes in their own Spotify dashboard, and the Authorization Code flow
// with PKCE, so no client secret exists anywhere. The sign-in comes back to a one-shot web
// listener on 127.0.0.1. The refresh token is kept in the Keychain; the access token only in memory.

import Cocoa
import CryptoKit
import Network
import Security

final class SpotifyWeb {
    static let port: UInt16 = 43117
    static let redirectURI = "http://127.0.0.1:43117/callback"
    private static let scopes = "user-library-read user-library-modify"
    private static let keychainService = "local.vinyl.player.spotify"

    /// Called on the main queue when the sign-in state changes, or with a message when something fails.
    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?
    /// Opens the consent page; the default browser unless a test swaps it.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    private let defaults = UserDefaults.standard
    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private var listener: NWListener?
    private var pending: (verifier: String, state: String, clientID: String)?
    private lazy var storedRefresh: String? = Self.keychainRead()

    var clientID: String? { defaults.string(forKey: "spotifyClientID") }
    var isConnected: Bool { clientID != nil && refreshToken != nil }

    private var refreshToken: String? {
        get { storedRefresh }
        set { storedRefresh = newValue; Self.keychainWrite(newValue) }
    }

    // MARK: Sign-in

    /// Opens Spotify's consent page in the browser and waits for it to come back.
    func connect(clientID: String) {
        defaults.set(clientID, forKey: "spotifyClientID")
        let verifier = Self.randomURLSafe(48)   // 64 characters, inside PKCE's 43...128
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomURLSafe(16)
        guard startListener() else { return }
        pending = (verifier, state, clientID)
        var url = URLComponents(string: "https://accounts.spotify.com/authorize")!
        url.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: Self.scopes),
        ]
        if let link = url.url { openURL(link) }
    }

    func disconnect() {
        refreshToken = nil
        accessToken = nil
        stopListener()
        onChange?()
    }

    private func startListener() -> Bool {
        stopListener()
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback   // never reachable from the network
        guard let port = NWEndpoint.Port(rawValue: Self.port), let l = try? NWListener(using: params, on: port) else {
            onError?("Port \(Self.port) is in use, so the sign-in cannot come back. Quit what uses it and try again.")
            return false
        }
        l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
        l.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state { self?.onError?("The sign-in listener stopped: \(error.localizedDescription)") }
        }
        l.start(queue: .main)
        listener = l
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self, weak l] in   // give up after 5 minutes
            if let self, let l, self.listener === l { self.pending = nil; self.stopListener() }
        }
        return true
    }

    private func stopListener() {
        listener?.cancel()
        listener = nil
    }

    /// Answers one browser request. Only GET /callback with the expected state is acted on.
    private func handle(_ conn: NWConnection) {
        conn.start(queue: .main)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self else { conn.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let parts = (request.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
            var status = "404 Not Found", text = "Nothing here."
            if parts.count >= 2, parts[0] == "GET",
               let url = URLComponents(string: "http://127.0.0.1" + parts[1]), url.path == "/callback" {
                var query: [String: String] = [:]
                for item in url.queryItems ?? [] where query[item.name] == nil { query[item.name] = item.value }
                if let pending = self.pending, query["state"] == pending.state {
                    status = "200 OK"
                    if let code = query["code"] {
                        text = "Vinyl is connecting to Spotify. You can close this tab."
                        self.exchange(code: code, pending: pending)
                    } else {
                        text = "Spotify sign-in did not finish. You can close this tab and try again from Vinyl."
                        self.onError?("Spotify sign-in was cancelled or refused.")
                    }
                    self.pending = nil
                    self.stopListener()
                } else {
                    status = "400 Bad Request"
                    text = "This sign-in link is out of date. Start again from Vinyl."
                }
            }
            let html = "<!doctype html><meta charset=utf-8><title>Vinyl</title>"
                + "<body style=\"font:16px -apple-system,sans-serif;padding:48px\">\(text)</body>"
            let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\n"
                + "Content-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
            conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    private func exchange(code: String, pending p: (verifier: String, state: String, clientID: String)) {
        tokenRequest([
            "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirectURI,
            "client_id": p.clientID, "code_verifier": p.verifier,
        ]) { [weak self] ok in
            if ok { self?.onChange?() }
            else { self?.onError?("Spotify did not accept the sign-in. Check the Client ID and that the redirect URI is added to your Spotify app.") }
        }
    }

    private func tokenRequest(_ form: [String: String], done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(form.map { "\($0.key)=\(Self.formEscape($0.value))" }.joined(separator: "&").utf8)
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                guard let json, let token = json["access_token"] as? String else {
                    if (json?["error"] as? String) == "invalid_grant", form["grant_type"] == "refresh_token" {
                        self.refreshToken = nil   // expired or revoked: sign in again
                        self.onChange?()
                    }
                    done(false)
                    return
                }
                self.accessToken = token
                self.accessExpiry = Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)
                if let refresh = json["refresh_token"] as? String { self.refreshToken = refresh }   // not always sent
                done(true)
            }
        }.resume()
    }

    private func withToken(_ use: @escaping (String?) -> Void) {
        if let token = accessToken, Date() < accessExpiry { use(token); return }
        guard let refresh = refreshToken, let id = clientID else { use(nil); return }
        tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": id]) { [weak self] ok in
            use(ok ? self?.accessToken : nil)
        }
    }

    // MARK: Library

    /// Whether a song (spotify:track:...) is in Liked Songs; nil when it could not be checked.
    func isSaved(_ uri: String, done: @escaping (Bool?) -> Void) {
        call("GET", path: "/v1/me/library/contains", uri: uri) { data, code in
            let list = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Bool] }
            done(code == 200 ? list?.first : nil)
        }
    }

    func setSaved(_ uri: String, _ saved: Bool, done: @escaping (Bool) -> Void) {
        call(saved ? "PUT" : "DELETE", path: "/v1/me/library", uri: uri) { _, code in done((200..<300).contains(code)) }
    }

    private func call(_ method: String, path: String, uri: String, retried: Bool = false,
                      done: @escaping (Data?, Int) -> Void) {
        withToken { [weak self] token in
            guard let self, let token else { done(nil, 401); return }
            var url = URLComponents(string: "https://api.spotify.com" + path)!
            url.queryItems = [URLQueryItem(name: "uris", value: uri)]
            var req = URLRequest(url: url.url!)
            req.httpMethod = method
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: req) { data, response, _ in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                DispatchQueue.main.async {
                    if code == 401, !retried {   // token went stale early: refresh once and retry
                        self.accessToken = nil
                        self.call(method, path: path, uri: uri, retried: true, done: done)
                        return
                    }
                    if !(200..<300).contains(code) { NSLog("Vinyl: Spotify Web API %@ %@ returned %d", method, path, code) }
                    done(data, code)
                }
            }.resume()
        }
    }

    // MARK: Helpers

    private static func randomURLSafe(_ count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEscape(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "refresh-token"]
    }

    private static func keychainRead() -> String? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func keychainWrite(_ value: String?) {
        SecItemDelete(keychainQuery as CFDictionary)
        guard let value else { return }
        var item = keychainQuery
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { NSLog("Vinyl: could not save the Spotify sign-in to the Keychain (%d)", status) }
    }
}
