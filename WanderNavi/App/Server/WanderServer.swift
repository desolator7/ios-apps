import Foundation
import Combine
import CryptoKit
import Security

// Only Django's session cookie survives a restart. No password, OIDC token or IdP cookie is stored.
private struct LoginTicket: Codable {
    let origin: URL
    let userID: Int
    let value: String
    let expiry: Date

    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "WanderNavi.Session",
        kSecAttrAccount as String: "Django"
    ]

    static func read() -> LoginTicket? {
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func clear() { SecItemDelete(key as CFDictionary) }

    func store() throws {
        var item = Self.key
        item[kSecValueData as String] = try JSONEncoder().encode(self)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        Self.clear()
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw WanderError.keychain }
    }

    // Let Foundation restore the host-only and HttpOnly attributes as on the original response.
    func cookie(for config: ServerConfiguration, sessionOnly: Bool = false) -> HTTPCookie? {
        guard origin == config.origin, expiry > Date(), !value.isEmpty,
              value.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else { return nil }
        var header = "sessionid=\(value); Path=/; Secure; HttpOnly; SameSite=Lax"
        if !sessionOnly {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
            header += "; Expires=" + formatter.string(from: expiry)
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: origin)
        guard let cookie = cookies.first, cookie.isHTTPOnly, cookie.isSecure,
              cookie.domain == origin.host, cookie.path == "/", cookie.value == value,
              (sessionOnly ? cookie.expiresDate == nil : config.djangoCookie(in: cookies) != nil) else { return nil }
        return cookie
    }
}

// Each planner belongs to a single native connection, even if the same user signs in again.
@MainActor
final class PlannerLogin {
    let origin: URL
    let userID: Int
    let cookie: HTTPCookie
    private(set) var valid = true
    var onInvalidation: (() -> Void)?

    fileprivate init(origin: URL, userID: Int, cookie: HTTPCookie) {
        self.origin = origin
        self.userID = userID
        self.cookie = cookie
    }

    fileprivate func invalidate() {
        valid = false
        onInvalidation?()
        onInvalidation = nil
    }
}

private final class BlockRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class Connection {
    let config: ServerConfiguration
    let session: URLSession

    init(_ config: ServerConfiguration, ticket: LoginTicket? = nil) {
        self.config = config
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        if let saved = ticket?.cookie(for: config) {
            configuration.httpCookieStorage?.setCookie(saved)
        }
        session = URLSession(configuration: configuration, delegate: BlockRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func ticket(userID: Int) throws -> LoginTicket {
        guard let cookies = session.configuration.httpCookieStorage?.cookies(for: config.origin),
              let cookie = config.djangoCookie(in: cookies),
              let expiry = cookie.expiresDate else { throw WanderError.authentication }
        return LoginTicket(origin: config.origin, userID: userID, value: cookie.value, expiry: expiry)
    }

    private struct Failure: Decodable { let error: String }

    func data(_ request: URLRequest, thumbnail: Bool = false) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WanderError.invalidResponse }
        if (300...399).contains(http.statusCode) { throw WanderError.redirect }
        if http.statusCode == 401, request.url?.path != "/api/login" { throw WanderError.authentication }
        if http.statusCode == 404, request.url?.path == "/api/live/update" || request.url?.path == "/api/live/stop" {
            throw WanderError.inactiveShare
        }
        if thumbnail {
            if http.statusCode == 503 { throw TourThumbnailCache.Failure.pending }
            guard http.url == request.url, http.statusCode == 200, http.mimeType == "image/webp",
                  data.count <= TourThumbnailCache.maximumImageBytes else { throw WanderError.invalidResponse }
        }
        guard (200...299).contains(http.statusCode) else {
            let text = try? JSONDecoder().decode(Failure.self, from: data).error
            throw WanderError.http(http.statusCode, text ?? "Serverfehler (\(http.statusCode)).")
        }
        return data
    }

    func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let bytes = try await data(request)
        do { return try JSONDecoder().decode(T.self, from: bytes) }
        catch { throw WanderError.invalidResponse }
    }
}

@MainActor
final class WanderServer: ObservableObject, RecordingUploadService {
    @Published private(set) var config: ServerConfiguration?
    @Published private(set) var userID: Int?
    @Published private(set) var session: WanderSession?
    @Published private(set) var tours: [Tour] = []

    var origin: URL? { config?.origin }
    var scope: String? { origin.map { $0.absoluteString + "#" + (userID.map(String.init) ?? "guest") } }
    var userName: String? { session?.user?.name }
    var signedIn: Bool { session?.user != nil }
    var groups: [WanderGroup] { session?.groups ?? [] }

    private weak var planner: PlannerLogin?
    private var listVersion = UUID()
    private var connection: Connection? {
        willSet {
            if connection !== newValue { planner?.invalidate() }
        }
    }
    private static let preferenceKey = "WanderNavi.Server"
    private struct Settings: Codable { let origin: URL; let userID: Int? }
    private struct Acknowledgment: Decodable { let ok: Bool }

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.preferenceKey)
            .flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        let origin = saved?.origin.absoluteString ?? Bundle.main.object(forInfoDictionaryKey: "WanderOrigin") as? String ?? ""
        guard let configuration = try? ServerConfiguration(origin: origin) else { return }
        config = configuration
        userID = saved?.userID
        let ticket = LoginTicket.read()
        connection = Connection(configuration, ticket: ticket?.userID == saved?.userID ? ticket : nil)
    }

    private func persist() {
        guard let config else { return }
        let saved = Settings(origin: config.origin, userID: userID)
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.preferenceKey)
    }

    private func reset(_ configuration: ServerConfiguration) {
        connection?.session.invalidateAndCancel()
        LoginTicket.clear()
        connection = Connection(configuration)
        session = nil
        tours = []
        userID = nil
        config = configuration
        persist()
    }

    func configure(_ configuration: ServerConfiguration) async throws {
        if config != configuration {
            guard userID == nil else { throw WanderError.message("Melde dich zuerst vom bisherigen Server ab.") }
            reset(configuration)
        }
        try await refresh()
    }

    // Never let an old request populate another account's tour list or offline store.
    private func send<T: Decodable>(_ request: URLRequest, on client: Connection) async throws -> T {
        try await checked(on: client) { try await client.send(request) }
    }

    private func checked<T>(on client: Connection, operation: () async throws -> T) async throws -> T {
        do {
            let response = try await operation()
            guard connection === client else { throw CancellationError() }
            return response
        } catch WanderError.authentication {
            if connection === client { expire(client) }
            throw WanderError.authentication
        }
    }

    private func expire(_ client: Connection) {
        client.session.invalidateAndCancel()
        LoginTicket.clear()
        connection = Connection(client.config)
        session = nil
        tours = []
    }

    private func refreshSession(on client: Connection) async throws -> WanderSession {
        let info: WanderSession = try await send(client.config.request("/api/session"), on: client)
        guard client === connection else { throw CancellationError() }
        if info.user?.id != userID {
            // Keep the last offline scope until explicit logout or successful reauthentication.
            expire(client)
            if info.user == nil { session = info }
            throw WanderError.authentication
        }
        session = info
        return info
    }

    func plannerLogin() async throws -> PlannerLogin {
        guard let client = connection, let userID, signedIn else { throw WanderError.authentication }
        _ = try await refreshSession(on: client)
        try Task.checkCancellation()
        guard client === connection, userID == session?.user?.id,
              let cookie = try client.ticket(userID: userID).cookie(for: client.config, sessionOnly: true)
        else { throw WanderError.authentication }
        planner?.invalidate()
        let login = PlannerLogin(origin: client.config.origin, userID: userID, cookie: cookie)
        planner = login
        return login
    }

    func refresh() async throws {
        guard let client = connection else { throw WanderError.origin }
        let info = try await refreshSession(on: client)
        guard client === connection else { throw CancellationError() }
        guard info.user != nil || info.publicRead == true else { tours = []; return }
        let version = listVersion
        let result: [Tour] = try await send(client.config.request("/api/tours"), on: client)
        // A photo or visit update that completed during this request is newer.
        guard version == listVersion else { return }
        tours = result
    }

    func applyPhotoUpdate(_ tour: Tour) {
        guard session?.permitsPhotoRequest(account: userID, writing: false) == true, tour.isDetail else { return }
        listVersion = UUID()
        if let index = tours.firstIndex(where: { $0.id == tour.id }) {
            tours[index] = tour.asSummary()
        } else {
            // A saved package can open before the first successful list refresh.
            tours.append(tour.asSummary())
        }
    }

    func detail(_ id: Int) async throws -> Tour {
        guard let client = connection, signedIn || userID == nil else { throw WanderError.authentication }
        let tour: Tour = try await send(client.config.request("/api/tours/\(id)"), on: client)
        guard tour.isDetail, tour.id == id else { throw WanderError.invalidResponse }
        return tour
    }

    func positions() async throws -> [GroupPosition] {
        guard let client = connection, signedIn else { throw WanderError.authentication }
        return try await send(client.config.request("/api/live/positions"), on: client)
    }

    func query<T: Decodable>(_ path: String) async throws -> T {
        guard let client = connection, signedIn || userID == nil else { throw WanderError.authentication }
        return try await send(client.config.request(path), on: client)
    }

    func post<Response: Decodable>(_ path: String, data: [String: Any]) async throws -> Response {
        guard let client = connection, let session, session.user != nil, session.user?.id == userID
        else { throw WanderError.authentication }
        guard JSONSerialization.isValidJSONObject(data) else {
            throw WanderError.message("Diese Daten können nicht an WanderNavi gesendet werden.")
        }
        let body = try JSONSerialization.data(withJSONObject: data)
        return try await send(client.config.request(path, body: body, csrf: session.csrf), on: client)
    }

    func upload(gpx: Data, recordingID: UUID, assignment: RecordingUpload) async throws {
        guard let client = connection, let session, session.user != nil, session.user?.id == userID,
              scope == assignment.target.scope
        else { throw WanderError.authentication }
        guard session.recordingUpload == true else {
            throw WanderError.message("Für die sichere GPX-Übertragung ist ein Serverupdate nötig.")
        }
        let request = try client.config.upload(gpx: gpx, recordingID: recordingID,
                                               assignment: assignment, csrf: session.csrf)
        let updated: Tour = try await send(request, on: client)
        guard updated.id == assignment.target.id, updated.isDetail else { throw WanderError.invalidResponse }
        if let i = tours.firstIndex(where: { $0.id == updated.id }) {
            listVersion = UUID()
            tours[i] = updated.asSummary()
        }
    }

    func login(username: String, password: String) async throws {
        guard let previous = connection, !signedIn, session?.auth == .local else { throw WanderError.authentication }
        let client = Connection(previous.config)
        let initial: WanderSession = try await client.send(client.config.request("/api/session"))
        guard initial.auth == .local, connection === previous else { throw WanderError.authentication }
        let body = try JSONEncoder().encode(["username": username, "password": password])
        let accepted: Acknowledgment = try await client.send(client.config.request("/api/login", body: body, csrf: initial.csrf))
        guard accepted.ok else { throw WanderError.authentication }
        try await finishLogin(client, replacing: previous)
    }

    func loginWithAuthentik(using authenticate: @MainActor (URL) async throws -> URL) async throws {
        guard let previous = connection, !signedIn, session?.auth == .oidc, session?.appLogin == true
        else { throw WanderError.authentication }
        let attempt = AppLoginAttempt()
        let challenge = SHA256.hash(data: Data(attempt.verifier.utf8)).map { String(format: "%02x", $0) }.joined()
        let start = try attempt.loginURL(on: previous.config, challenge: challenge)
        let callback = try await authenticate(start)
        guard connection === previous, !signedIn else { throw CancellationError() }
        let code = try attempt.code(from: callback)

        // The system browser keeps its own cookies. Establish a separate Django session for the app.
        let client = Connection(previous.config)
        let initial: WanderSession = try await client.send(client.config.request("/api/session"))
        guard connection === previous, !signedIn else { throw CancellationError() }
        guard initial.auth == .oidc, initial.appLogin == true, initial.user == nil
        else { throw WanderError.authentication }
        let request = try attempt.exchangeRequest(on: client.config, code: code, csrf: initial.csrf)
        let accepted: Acknowledgment = try await client.send(request)
        guard connection === previous else { throw CancellationError() }
        guard accepted.ok else { throw WanderError.authentication }
        try await finishLogin(client, replacing: previous)
    }

    private func finishLogin(_ client: Connection, replacing previous: Connection) async throws {
        // Django rotates both session and CSRF cookies after authentication.
        let info: WanderSession = try await client.send(client.config.request("/api/session"))
        guard connection === previous else { throw CancellationError() }
        guard let user = info.user else {
            if let message = info.loginError, !message.isEmpty { throw WanderError.message(message) }
            throw WanderError.authentication
        }
        try client.ticket(userID: user.id).store()
        previous.session.invalidateAndCancel()
        connection = client
        tours = []
        userID = user.id
        session = info
        persist()
        let result: [Tour] = try await send(client.config.request("/api/tours"), on: client)
        tours = result
    }

    func logout() async throws {
        guard let client = connection else { return }
        let csrf = signedIn ? session?.csrf : nil
        let previousID = userID
        // Discard local credentials even if the server is unreachable.
        LoginTicket.clear()
        connection = Connection(client.config)
        session = nil
        tours = []
        userID = nil
        persist()
        do {
            let logoutCSRF: String
            if let csrf {
                logoutCSRF = csrf
            } else {
                let info: WanderSession = try await client.send(client.config.request("/api/session"))
                guard let user = info.user, user.id == previousID else { return }
                logoutCSRF = info.csrf
            }
            let _: Acknowledgment = try await client.send(client.config.request("/api/logout", body: Data("{}".utf8), csrf: logoutCSRF))
        } catch {
            throw WanderError.message("Auf dem iPhone abgemeldet. Die Abmeldung auf dem Server konnte nicht bestätigt werden.")
        }
    }

    func thumbnail(_ cover: TourCover, scope: String) async throws -> Data {
        guard self.scope == scope, let client = connection,
              session?.permitsPhotoRequest(account: userID, writing: false) == true else {
            throw WanderError.authentication
        }
        var request = try client.config.request(cover.path)
        request.setValue("image/webp", forHTTPHeaderField: "Accept")
        return try await checked(on: client) { [request] in try await client.data(request, thumbnail: true) }
    }

    func photoRequest(_ path: String, body: Data? = nil, contentType: String = "application/json") async throws -> Data {
        guard let client = connection, let session else { throw WanderError.authentication }
        guard session.permitsPhotoRequest(account: userID, writing: body != nil) else {
            throw WanderError.authentication
        }
        var request = try client.config.request(path, body: body, csrf: session.csrf, contentType: contentType)
        if body == nil { request.setValue("*/*", forHTTPHeaderField: "Accept") }
        return try await checked(on: client) { [request] in try await client.data(request) }
    }
}
