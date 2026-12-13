import AppKit
import Combine
import CryptoKit
import Network
import Security

@MainActor
final class SpotifyLikes: ObservableObject {
    static let callback = "http://127.0.0.1:53682/sela-spotify"
    private static let keychainService = "dev.widyasa.macnotch.spotify-library"

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private struct Credential: Codable {
        let clientID: String
        let refreshToken: String
    }

    private struct Grant: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
    }

    @Published private(set) var authorized = false
    @Published private(set) var connecting = false
    @Published private(set) var message: String?
    private var credential: Credential?
    private var bearer: (value: String, expiry: Date)?
    private var listener: NWListener?
    private var timeout: Task<Void, Never>?
    private var renewal: Task<String, Error>?
    private var generation = UUID()

    init() {
        var result: CFTypeRef?
        var query = Self.keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data {
            credential = try? JSONDecoder().decode(Credential.self, from: data)
        }
        authorized = credential != nil
    }

    func connect(clientID: String) {
        let clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !connecting, !authorized else { return }
        guard clientID.count == 32, clientID.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }) else {
            message = "Enter a Spotify Developer Client ID."
            return
        }
        let nonce = UUID()
        generation = nonce
        let state = Self.secret()
        let verifier = Self.secret()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var authorize = URLComponents(string: "https://accounts.spotify.com/authorize")!
        authorize.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.callback), .init(name: "state", value: state),
            .init(name: "scope", value: "user-library-read user-library-modify"),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: challenge),
        ]
        guard let url = authorize.url else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 53682)
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            connecting = true
            message = "Finish sign-in in your browser."
            listener.stateUpdateHandler = { [weak self] status in
                Task { @MainActor [weak self] in
                    guard let self, generation == nonce, self.listener != nil else { return }
                    switch status {
                    case .ready:
                        if !NSWorkspace.shared.open(url) { failConnection("Couldn’t open Spotify sign-in.") }
                    case .failed:
                        failConnection("Couldn’t open the local Spotify callback. Check port 53682.")
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                Task { @MainActor [weak self] in
                    guard let self, generation == nonce, self.listener != nil else { connection.cancel(); return }
                    receive(connection, state: state, verifier: verifier, clientID: clientID, generation: nonce)
                }
            }
            listener.start(queue: .main)
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                self?.failConnection("Spotify sign-in expired.")
            }
        } catch {
            failConnection("Couldn’t open the local Spotify callback.")
        }
    }

    func disconnect() {
        generation = UUID()
        renewal?.cancel()
        renewal = nil
        closeListener()
        credential = nil
        bearer = nil
        authorized = false
        connecting = false
        message = nil
        SecItemDelete(Self.keychainQuery as CFDictionary)
    }

    func liked(uri: String) async throws -> Bool {
        let data = try await library(path: "/v1/me/library/contains", method: "GET", uri: uri)
        guard let state = try JSONDecoder().decode([Bool].self, from: data).first else {
            throw Failure("Spotify did not return the track’s Like status.")
        }
        return state
    }

    func setLiked(_ liked: Bool, uri: String) async throws {
        _ = try await library(path: "/v1/me/library", method: liked ? "PUT" : "DELETE", uri: uri)
    }

    private func receive(_ connection: NWConnection, state: String, verifier: String, clientID: String,
                         generation nonce: UUID, received: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] bytes, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self, nonce == generation, listener != nil, error == nil,
                      let bytes, received.count + bytes.count <= 8192 else { connection.cancel(); return }
                let request = received + bytes
                guard let end = request.firstIndex(of: 10) else {
                    if complete { connection.cancel() }
                    else { receive(connection, state: state, verifier: verifier, clientID: clientID, generation: nonce, received: request) }
                    return
                }
                let fields = String(decoding: request[..<end], as: UTF8.self).split(separator: " ")
                guard fields.count == 3, fields[0] == "GET",
                      let callback = URLComponents(string: String(fields[1])), callback.path == "/sela-spotify",
                      callback.queryItems?.first(where: { $0.name == "state" })?.value == state else {
                    reply(connection, status: "400 Bad Request", message: "Invalid Sela sign-in callback.")
                    return
                }
                closeListener()
                guard let code = callback.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
                    reply(connection, status: "200 OK", message: "Sign-in was cancelled. You can return to Sela.")
                    failConnection("Spotify sign-in was cancelled.")
                    return
                }
                reply(connection, status: "200 OK", message: "You can return to Sela to finish connecting Spotify.")
                do {
                    let grant = try await Self.grant([
                        .init(name: "grant_type", value: "authorization_code"),
                        .init(name: "code", value: code), .init(name: "redirect_uri", value: Self.callback),
                        .init(name: "client_id", value: clientID), .init(name: "code_verifier", value: verifier),
                    ])
                    guard nonce == generation else { return }
                    guard let refresh = grant.refresh_token, !refresh.isEmpty else {
                        throw Failure("Spotify did not issue a refresh token.")
                    }
                    try save(Credential(clientID: clientID, refreshToken: refresh))
                    bearer = (grant.access_token, .now.addingTimeInterval(Double(grant.expires_in)))
                    authorized = true
                    connecting = false
                    message = nil
                } catch {
                    if nonce == generation { failConnection(error.localizedDescription) }
                }
            }
        }
    }

    private func closeListener() {
        timeout?.cancel()
        timeout = nil
        listener?.cancel()
        listener = nil
    }

    private func failConnection(_ message: String) {
        closeListener()
        generation = UUID()
        connecting = false
        self.message = message
    }

    private func reply(_ connection: NWConnection, status: String, message: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(message.utf8.count)\r\nConnection: close\r\n\r\n\(message)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func library(path: String, method: String, uri: String) async throws -> Data {
        guard Track.spotifyURI(from: uri) == uri else { throw Failure("This Spotify track cannot be saved.") }
        let nonce = generation
        var url = URLComponents(string: "https://api.spotify.com"+path)!
        url.queryItems = [.init(name: "uris", value: uri)]
        var request = URLRequest(url: url.url!, timeoutInterval: 10)
        request.httpMethod = method
        request.setValue("Bearer " + (try await accessToken()), forHTTPHeaderField: "Authorization")
        try Task.checkCancellation()
        guard nonce == generation else { throw CancellationError() }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard nonce == generation else { throw CancellationError() }
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            bearer = nil
            throw Failure("Spotify authorization expired. Try again or reconnect in Settings.")
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else {
            throw Failure("Spotify couldn’t update your library. Check the connection in Settings.")
        }
        return data
    }

    private func accessToken() async throws -> String {
        if let bearer, bearer.expiry.timeIntervalSinceNow > 30 { return bearer.value }
        if let renewal { return try await renewal.value }
        guard let credential else { throw Failure("Connect Spotify Likes in Settings first.") }
        let nonce = generation
        let task = Task { @MainActor [weak self] () throws -> String in
            guard let self else { throw CancellationError() }
            defer { if nonce == generation { renewal = nil } }
            let grant = try await Self.grant([
                .init(name: "grant_type", value: "refresh_token"),
                .init(name: "refresh_token", value: credential.refreshToken),
                .init(name: "client_id", value: credential.clientID),
            ])
            guard nonce == generation else { throw CancellationError() }
            if let refresh = grant.refresh_token, !refresh.isEmpty, refresh != credential.refreshToken {
                try save(Credential(clientID: credential.clientID, refreshToken: refresh))
            }
            bearer = (grant.access_token, .now.addingTimeInterval(Double(grant.expires_in)))
            return grant.access_token
        }
        renewal = task
        return try await task.value
    }

    private static func grant(_ fields: [URLQueryItem]) async throws -> Grant {
        var form = URLComponents()
        form.queryItems = fields
        let encoded = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = encoded.map { Data($0.utf8) }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure("Spotify couldn’t authorize Sela. Check your app settings or reconnect.")
        }
        return try JSONDecoder().decode(Grant.self, from: data)
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "refresh"]
    }

    private func save(_ credential: Credential) throws {
        let data = try JSONEncoder().encode(credential)
        let values = [kSecValueData as String: data]
        var status = SecItemUpdate(Self.keychainQuery as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.keychainQuery.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure("Couldn’t save Spotify credentials in the Keychain.") }
        self.credential = credential
    }

    private static func secret() -> String {
        var random = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &random) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
