import AuthenticationServices
import CryptoKit
import Security
import SwiftUI

struct Failure: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Access: Codable {
    let credential, subject, username: String
}

enum Secure {
    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "TandoorVorrat",
         kSecAttrAccount as String: id]
    }

    static func load<T: Decodable>(_ type: T.Type, _ id: String) -> T? {
        var request = query(id)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let bytes = item as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: bytes)
    }

    static func save<T: Encodable>(_ value: T, _ id: String) throws {
        var request = query(id)
        let fields: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(value),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            request.merge(fields) { $1 }
            if SecItemAdd(request as CFDictionary, nil) == errSecSuccess { return }
        }
        guard status == errSecSuccess else { throw Failure("Schlüsselbund nicht verfügbar.") }
    }

    static func delete(_ id: String) { SecItemDelete(query(id) as CFDictionary) }
}

final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct API {
    enum Problem: Error { case expired, invalid(String) }
    static let session = URLSession(configuration: .ephemeral, delegate: RedirectGuard(), delegateQueue: nil)
    var origin: URL
    var access: Access?
    static func address(_ input: String) throws -> URL {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var url = URLComponents(string: text.contains("://") ? text : "https://" + text),
              url.scheme == "https", !(url.host ?? "").isEmpty, url.user == nil, nil == url.password,
              url.query == nil, url.fragment == nil, ["", "/"].contains(url.path) else {
            throw Failure("Bitte die HTTPS-Adresse des Vorratsdienstes ohne Pfad eingeben.")
        }
        url.path = ""
        guard let value = url.url else { throw Failure("Ungültige Adresse.") }
        return value
    }

    func request(_ path: String, data: Data? = nil) -> URLRequest {
        var req = URLRequest(url: origin.appending(path: "mobile").appending(path: path))
        req.timeoutInterval = 30
        if let access { req.setValue("Bearer " + access.credential, forHTTPHeaderField: "Authorization") }
        if let data {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
        }
        return req
    }

    func check(_ response: URLResponse, _ body: Data = Data()) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if [401,403].contains(status) { throw Problem.expired }
        if (400...499).contains(status) && status != 429 {
            let payload = try? JSONDecoder().decode([String:String].self, from: body)
            throw Problem.invalid(payload?["detail"] ?? "Anfrage abgelehnt.")
        }
        guard status == 200 else { throw Failure("Vorratsdienst nicht erreichbar.") }
    }

    func call<T: Decodable>(_ path: String, body: Data? = nil) async throws -> T {
        let (bytes, response) = try await Self.session.data(for: request(path, data: body))
        try check(response, bytes)
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    func send(_ command: Command) async throws -> Job {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try await call("commands", body: encoder.encode(command))
    }

    func events(after: Int) async throws -> URLSession.AsyncBytes {
        var req = request("events")
        req.url = req.url?.appending(queryItems: [URLQueryItem(name: "after", value: String(after))])
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 95
        let (bytes, response) = try await Self.session.bytes(for: req)
        try check(response)
        return bytes
    }
}

@MainActor final class Login: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var browser: ASWebAuthenticationSession?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
    }

    func start(_ origin: URL) async throws -> Access {
        let verifier = UUID().uuidString + UUID().uuidString
        let state = UUID().uuidString
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let url = origin.appending(path: "mobile/login").appending(queryItems: [
            URLQueryItem(name: "state", value: state), URLQueryItem(name: "challenge", value: challenge)])
        defer { browser = nil }
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "tandoorvorrat") { url, _ in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: Failure("Anmeldung abgebrochen.")) }
            }
            session.presentationContextProvider = self
            browser = session
            if !session.start() { continuation.resume(throwing: Failure("Anmeldung nicht verfügbar.")) }
        }
        guard callback.host == "auth", callback.path == "/complete",
              let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              query.first(where: { $0.name == "state" })?.value == state,
              let code = query.first(where: { $0.name == "code" })?.value else { throw Failure("Anmeldung nicht gültig.") }
        return try await API(origin: origin).call("exchange", body: JSONEncoder().encode(["code":code,"verifier":verifier]))
    }
}
