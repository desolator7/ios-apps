import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// WanderNavi segments use [longitude, latitude, altitude, elapsed seconds].
struct RoutePoint: Codable, Hashable {
    let latitude: Double
    let longitude: Double
    let elevation: Double?
    let elapsed: Double?

    init(latitude: Double, longitude: Double, elevation: Double? = nil, elapsed: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.elevation = elevation
        self.elapsed = elapsed
    }

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        longitude = try list.decode(Double.self)
        latitude = try list.decode(Double.self)
        elevation = list.isAtEnd ? nil : try list.decodeIfPresent(Double.self)
        elapsed = list.isAtEnd ? nil : try list.decodeIfPresent(Double.self)
        guard (-180...180).contains(longitude), (-90...90).contains(latitude) else {
            throw WanderError.invalidResponse
        }
    }

    func encode(to encoder: Encoder) throws {
        var list = encoder.unkeyedContainer()
        try list.encode(longitude)
        try list.encode(latitude)
        try list.encode(elevation)
        try list.encode(elapsed)
    }
}

struct TourWaypoint: Identifiable, Codable, Hashable {
    var id: Int
    let placeID: Int?
    let name: String
    let description: String
    let latitude: Double
    let longitude: Double
    let role: String
    let photos: [String]

    private enum CodingKeys: String, CodingKey {
        case id, name, description, role, photos, latitude = "lat", longitude = "lon", placeID = "poi_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        placeID = try c.decodeIfPresent(Int.self, forKey: .placeID)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "via"
        photos = try c.decodeIfPresent([String].self, forKey: .photos) ?? []
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        guard (-180...180).contains(longitude), (-90...90).contains(latitude) else {
            throw WanderError.invalidResponse
        }
    }
}

struct TourVisit: Identifiable, Codable, Hashable {
    let id: Int
    let date: String?
    let track: String?
    let photos: [String]

    private enum CodingKeys: String, CodingKey { case id, date, track, photos }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        track = try c.decodeIfPresent(String.self, forKey: .track)
        photos = try c.decodeIfPresent([String].self, forKey: .photos) ?? []
    }
}

struct Tour: Identifiable, Codable, Hashable {
    let id: Int
    let revision: Int
    let name: String
    let location: String
    let description: String
    let activity: String
    let distance: Double
    let duration: Double
    let ascent: Double
    let descent: Double
    let planned: Bool
    let completed: Int
    let visibility: String
    let editable: Bool
    let owner: Bool
    let createdAt: String?
    let updatedAt: String?
    let lastVisit: String?
    let isLoop: Bool?
    let openStage: Bool
    let cover: String?
    let thumbnailPhoto: Int?
    let plannedDate: String?
    let visitYears: [Int]
    private(set) var photos: [String]
    private(set) var photoInfo: [String: PhotoInfo]
    private(set) var waypoints: [TourWaypoint]
    private(set) var visits: [TourVisit]
    private var line: [[RoutePoint]]
    private var segments: [Segment]?
    private struct Segment: Codable, Hashable {
        let points: [RoutePoint]
        let mode: String?
        let duration: Double?
    }

    var segmentDurations: [Double?] { segments?.map(\.duration) ?? [] }
    func isStraight(_ index: Int) -> Bool { segments?[index].mode == "straight" }

    var overview: [[RoutePoint]] { line.isEmpty ? lines : line }
    var isDetail: Bool { segments != nil }
    var lines: [[RoutePoint]] { segments?.map(\.points) ?? line }

    /// Keep the latest list metadata and versioned cover without retaining the open galleries.
    func asSummary() -> Tour {
        var copy = self
        copy.line = overview
        copy.segments = nil
        copy.waypoints = []
        copy.visits = []
        copy.photos = []
        copy.photoInfo = [:]
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case id, revision, name, location, description, activity, distance, duration,
             ascent, descent, planned, waypoints, visits, line, segments
        case completed, visibility, editable, owner, photos, cover, photoInfo = "photo_info", thumbnailPhoto = "thumbnail_photo"
        case updatedAt = "updated_at", lastVisit = "last_visit", isLoop = "is_loop", openStage = "open_stage"
        case plannedDate = "planned_date", createdAt = "created_at", visitYears = "visit_years"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        revision = try c.decode(Int.self, forKey: .revision)
        name = try c.decode(String.self, forKey: .name)
        location = try c.decodeIfPresent(String.self, forKey: .location) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        activity = try c.decodeIfPresent(String.self, forKey: .activity) ?? "hike"
        distance = try c.decodeIfPresent(Double.self, forKey: .distance) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        ascent = try c.decodeIfPresent(Double.self, forKey: .ascent) ?? 0
        descent = try c.decodeIfPresent(Double.self, forKey: .descent) ?? 0
        guard [distance, duration, ascent, descent].allSatisfy({ (0..<Double(Int.max)).contains($0) }) else {
            throw WanderError.invalidResponse
        }
        planned = try c.decodeIfPresent(Bool.self, forKey: .planned) ?? false
        completed = try c.decodeIfPresent(Int.self, forKey: .completed) ?? 0
        editable = try c.decodeIfPresent(Bool.self, forKey: .editable) ?? false
        owner = try c.decodeIfPresent(Bool.self, forKey: .owner) ?? false
        visibility = try c.decodeIfPresent(String.self, forKey: .visibility) ?? "private"
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
        lastVisit = try c.decodeIfPresent(String.self, forKey: .lastVisit)
        isLoop = try c.decodeIfPresent(Bool.self, forKey: .isLoop)
        openStage = try c.decodeIfPresent(Bool.self, forKey: .openStage) ?? false
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        thumbnailPhoto = try c.decodeIfPresent(Int.self, forKey: .thumbnailPhoto)
        plannedDate = try c.decodeIfPresent(String.self, forKey: .plannedDate)
        visitYears = try c.decodeIfPresent([Int].self, forKey: .visitYears) ?? []
        photos = try c.decodeIfPresent([String].self, forKey: .photos) ?? []
        photoInfo = try c.decodeIfPresent([String: PhotoInfo].self, forKey: .photoInfo) ?? [:]
        visits = try c.decodeIfPresent([TourVisit].self, forKey: .visits) ?? []
        line = try c.decodeIfPresent([[RoutePoint]].self, forKey: .line) ?? []
        segments = try c.decodeIfPresent([Segment].self, forKey: .segments)
        var stops = try c.decodeIfPresent([TourWaypoint].self, forKey: .waypoints) ?? []
        // Django generates temporary anchors with id 0 for imported tracks.
        for index in stops.indices where stops[index].id == 0 { stops[index].id = -1 - index }
        waypoints = stops
    }
}

struct WanderGroup: Identifiable, Decodable, Hashable { let id: Int; let name: String }

struct WanderSession: Decodable {
    enum Mode: String, Decodable { case oidc, local }
    struct User: Decodable { let id: Int; let name: String }
    let user: User?
    let csrf: String
    let auth: Mode
    let appLogin: Bool?
    let recordingUpload: Bool?
    let loginError: String?
    let publicRead: Bool?
    let groups: [WanderGroup]?

    func permitsPhotoRequest(account: Int?, writing: Bool) -> Bool {
        if let user { return account == user.id }
        guard account == nil, !writing else { return false }
        return publicRead == true
    }

    private enum CodingKeys: String, CodingKey {
        case user, csrf, auth, appLogin, recordingUpload, loginError, groups, publicRead = "public"
    }
}

enum WanderError: LocalizedError {
    case origin, invalidResponse, authentication, keychain, redirect, invalidCallback, message(String)
    case http(Int, String)
    case inactiveShare

    var errorDescription: String? {
        switch self {
        case .origin: return "Bitte eine HTTPS-Domain ohne Pfad oder Zugangsdaten eintragen."
        case .invalidResponse: return "Der Server hat keine gültige WanderNavi-Antwort gesendet."
        case .authentication: return "Bitte melde dich erneut bei WanderNavi an."
        case .inactiveShare: return "Die Standortfreigabe ist nicht mehr aktiv."
        case .keychain: return "Der Schlüsselbund für die Anmeldung ist nicht verfügbar."
        case .redirect: return "Weiterleitung blockiert. Prüfe die Hauptadresse von WanderNavi."
        case .invalidCallback: return "Die Antwort passt nicht zu deiner Anmeldung. Bitte starte die Anmeldung erneut."
        case .message(let text), .http(_, let text): return text
        }
    }
}

// Keep the verifier on the device until the browser has returned a matching one-time code.
struct AppLoginAttempt {
    static let scheme = "wandernavi"
    let state = AppLoginAttempt.randomHex(bytes: 16)
    let verifier = AppLoginAttempt.randomHex(bytes: 32)

    private static func randomHex(bytes: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<bytes).map { _ in
            String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator))
        }.joined()
    }

    func loginURL(on server: ServerConfiguration, challenge: String) throws -> URL {
        var components = URLComponents(url: server.origin, resolvingAgainstBaseURL: false)
        components?.path = "/auth/login/"
        components?.queryItems = [URLQueryItem(name: "app_state", value: state),
                                  URLQueryItem(name: "app_challenge", value: challenge)]
        guard let url = components?.url else { throw WanderError.origin }
        return url
    }

    func code(from callback: URL) throws -> String {
        guard callback.absoluteString.hasPrefix("\(Self.scheme)://auth/complete?"),
              !callback.absoluteString.contains("%"), callback.fragment == nil,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 2, items.contains(URLQueryItem(name: "state", value: state)),
              let result = items.first(where: { $0.name != "state" }), let value = result.value
        else { throw WanderError.invalidCallback }
        switch (result.name, value) {
        case ("code", _):
            guard value.utf8.count == 64,
                  value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw WanderError.invalidCallback }
            return value
        case ("error", "denied"):
            throw WanderError.message("Für dieses Konto fehlt die Freigabe für WanderNavi.")
        case ("error", "unavailable"):
            throw WanderError.message("Authentik ist gerade nicht erreichbar. Bitte versuche es später erneut.")
        case ("error", "failed"):
            throw WanderError.message("Die Anmeldung ist fehlgeschlagen. Bitte melde dich erneut an.")
        default:
            throw WanderError.invalidCallback
        }
    }

    func exchangeRequest(on server: ServerConfiguration, code: String, csrf: String) throws -> URLRequest {
        let body = try JSONEncoder().encode(["code": code, "verifier": verifier])
        return try server.request("/api/auth/exchange", body: body, csrf: csrf)
    }
}

struct ServerConfiguration: Equatable {
    let origin: URL

    init(origin: String) throws {
        self.origin = try Self.parse(origin)
    }

    private static func parse(_ text: String) throws -> URL {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = input.contains("://") ? input : "https://" + input
        guard let c = URLComponents(string: raw), c.scheme?.lowercased() == "https",
              nil == c.user, nil == c.password, c.query == nil, c.fragment == nil,
              c.path.isEmpty || c.path == "/",
              let host = c.host?.lowercased(), !host.isEmpty,
              host.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*$"#, options: .regularExpression) != nil,
              !raw.contains("%"), !raw.contains("\\"),
              (1...65535).contains(c.port ?? 443),
              let url = URL(string: "https://" + host + (c.port.map { $0 == 443 ? "" : ":\($0)" } ?? ""))
        else { throw WanderError.origin }
        return url
    }

    private func matches(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && nil == url.user && nil == url.password &&
            url.host?.lowercased() == origin.host?.lowercased() && (url.port ?? 443) == (origin.port ?? 443)
    }

    func djangoCookie(in cookies: [HTTPCookie]) -> HTTPCookie? {
        cookies.first {
            $0.name == "sessionid" && $0.domain == origin.host && $0.path == "/" &&
            $0.isSecure && $0.isHTTPOnly && ($0.expiresDate ?? .distantPast) > Date()
        }
    }

    func request(_ path: String, body: Data? = nil, csrf: String? = nil,
                 contentType: String = "application/json") throws -> URLRequest {
        guard path.hasPrefix("/api/"), !path.contains(".."), !path.contains("\\"),
              let url = URL(string: origin.absoluteString + path), matches(url)
        else { throw WanderError.origin }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            guard let csrf, !csrf.isEmpty else { throw WanderError.authentication }
            request.httpMethod = "POST"
            request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
            request.setValue(csrf, forHTTPHeaderField: "X-CSRFToken")
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    func upload(gpx: Data, recordingID: UUID, assignment: RecordingUpload, csrf: String) throws -> URLRequest {
        let target = assignment.target
        guard target.scope.hasPrefix(origin.absoluteString + "#"), assignment.status == .pending
        else { throw WanderError.authentication }
        let boundary = "WanderNavi-\(UUID().uuidString)"
        var body = Data()
        let path: String
        var fields = [("recording_id", recordingID.uuidString), ("revision", String(target.revision))]
        if let visitID = assignment.visitID {
            path = "/api/visits/\(visitID)/track"
            fields.append(("tour_id", String(target.id)))
        } else {
            path = "/api/tours/\(target.id)/visits"
            fields.append(("date", assignment.day))
        }
        for (field, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"track\"; filename=\"Tour.gpx\"\r\nContent-Type: application/gpx+xml\r\n\r\n".utf8))
        body.append(gpx)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return try request(path, body: body, csrf: csrf, contentType: "multipart/form-data; boundary=\(boundary)")
    }
}
