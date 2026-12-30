import Foundation

struct PhotoPosition: Codable, Hashable {
    let lat, lon: Double
    let source: String
}

struct PhotoInfo: Codable, Hashable, Identifiable {
    // An asset identifies an authorized gallery assignment, not the underlying photo.
    let id: Int
    let photoID: Int
    let own: Bool
    let takenAt: String?
    let position: PhotoPosition?
    let assigned: Bool?
    let distance: Int?
    var url: String { "/api/assets/\(id)" }

    private enum CodingKeys: String, CodingKey {
        case id, own, position, assigned, distance
        case photoID = "photo_id", takenAt = "taken_at"
    }

    static func preview(_ path: String, size: Int) throws -> String {
        guard let id = Int(path.dropFirst("/api/assets/".count)), id > 0,
              path == "/api/assets/\(id)", (32...2048).contains(size) else {
            throw WanderError.invalidResponse
        }
        return path + "?size=\(size)"
    }
}

struct PhotoPage: Decodable {
    let items: [PhotoInfo]
    let next: Int?
}

enum PhotoFilter: String, CaseIterable {
    case nearby, route, all, mine, tour, place

    static let radii = [50, 250, 1000, 5000]
    var spatial: Bool { self == .nearby || self == .route }
    var needsSource: Bool { self == .tour || self == .place }
}

enum PhotoTarget: Hashable {
    case tour(Int)
    case waypoint(tour: Int, id: Int)
    case visit(tour: Int, id: Int)
    case place(Int)

    var resource: String {
        switch self {
        case let .place(id): return "/api/pois/\(id)"
        case let .tour(id), let .waypoint(id, _), let .visit(id, _): return "/api/tours/\(id)"
        }
    }

    var endpoint: String { resource + "/photos" }

    private var fields: [String: Int] {
        switch self {
        case let .waypoint(_, id): return ["waypoint_id": id]
        case let .visit(_, id): return ["visit_id": id]
        case .tour, .place: return [:]
        }
    }

    func library(_ filter: PhotoFilter, radius: Int, source: Int?, offset: Int) throws -> String {
        var params = fields
        switch self {
        case let .place(id): params["poi_id"] = id
        case let .tour(id), let .waypoint(id, _), let .visit(id, _): params["tour_id"] = id
        }
        if filter.spatial {
            guard PhotoFilter.radii.contains(radius) else { throw WanderError.invalidResponse }
            params["radius"] = radius
        }
        if filter.needsSource {
            guard let source, source > 0 else { throw WanderError.invalidResponse }
            params["source_id"] = source
        }
        params["offset"] = offset
        return "/api/photos?mode=\(filter.rawValue)" + params.sorted { $0.key < $1.key }
            .map { "&\($0.key)=\($0.value)" }.joined()
    }

    func attachment(_ photos: [PhotoInfo]) throws -> Data {
        guard (1...100).contains(photos.count),
              photos.allSatisfy({ $0.id > 0 && $0.photoID > 0 && $0.assigned != true }),
              Set(photos.map(\.id)).count == photos.count,
              Set(photos.map(\.photoID)).count == photos.count else {
            throw WanderError.message("Prüfe deine Fotoauswahl.")
        }
        var payload: [String: Any] = fields
        payload["action"] = "attach"
        payload["photos"] = photos.map(\.id)
        return try JSONSerialization.data(withJSONObject: payload)
    }

    // Send one JPEG per request so a large selection never occupies memory as one batch.
    func upload(_ jpeg: Data) throws -> (body: Data, contentType: String) {
        guard !jpeg.isEmpty, jpeg.count <= 20 * 1024 * 1024 else {
            throw WanderError.message("Das Foto ist leer oder größer als 20 MiB.")
        }
        let boundary = "WanderNavi-\(UUID().uuidString)"
        var body = Data()
        for (key, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"photos\"; filename=\"Foto.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpeg)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return (body, "multipart/form-data; boundary=\(boundary)")
    }
}

struct PhotoAlbum: Identifiable {
    let id: PhotoTarget
    let name: String
    let visibility: String
    let editable: Bool
    let paths: [String]
    let center: RoutePoint?
    let route: [[RoutePoint]]

    static func place(id: Int, name: String, visibility: String, editable: Bool,
                      latitude: Double, longitude: Double, photos: [String]) -> PhotoAlbum {
        PhotoAlbum(id: .place(id), name: name, visibility: visibility, editable: editable, paths: photos,
                   center: RoutePoint(latitude: latitude, longitude: longitude), route: [])
    }

    static func albums(for tour: Tour) -> [PhotoAlbum] {
        var route = tour.lines.filter { !$0.isEmpty }
        if route.isEmpty, let first = tour.waypoints.first {
            route = [[RoutePoint(latitude: first.latitude, longitude: first.longitude)]]
        }
        var albums = [PhotoAlbum(id: .tour(tour.id), name: tour.name, visibility: tour.visibility,
                                 editable: tour.editable, paths: tour.photos, center: nil, route: route)]
        for (index, point) in tour.waypoints.enumerated() where point.id > 0 && point.role != "shape" {
            let name = point.name.isEmpty ? "Wegpunkt \(index + 1)" : point.name
            albums.append(PhotoAlbum(id: .waypoint(tour: tour.id, id: point.id), name: "\(name) · \(tour.name)",
                                     visibility: tour.visibility, editable: tour.editable, paths: point.photos,
                                     center: RoutePoint(latitude: point.latitude, longitude: point.longitude),
                                     route: route))
        }
        // The API includes the signed-in user's own visits only, even on shared, read-only tours.
        for visit in tour.visits where visit.id > 0 {
            let date = visit.date?.split(separator: "-").reversed().joined(separator: ".")
            albums.append(PhotoAlbum(id: .visit(tour: tour.id, id: visit.id),
                                     name: "\(date ?? "Ohne Datum") · #\(visit.id) · \(tour.name)", visibility: tour.visibility,
                                     editable: true, paths: visit.photos, center: nil, route: route))
        }
        return albums
    }

    func updated(from data: Data) throws -> [PhotoAlbum] {
        switch id {
        case let .place(expected):
            let place = try JSONDecoder().decode(MapPlace.self, from: data)
            guard place.id == expected else { throw WanderError.invalidResponse }
            return [.place(id: place.id, name: place.name, visibility: place.visibility, editable: place.editable,
                           latitude: place.lat, longitude: place.lon, photos: place.photos)]
        case let .tour(expected), let .visit(expected, _), let .waypoint(expected, _):
            let tour = try JSONDecoder().decode(Tour.self, from: data)
            guard tour.id == expected else { throw WanderError.invalidResponse }
            return Self.albums(for: tour)
        }
    }
}

/// Short sections let a local photo search skip distant parts of a long hike.
/// Each route segment is indexed separately to avoid connecting gaps.
struct PhotoSearchArea {
    private struct Section {
        let origin: RoutePoint
        let course: Course
        let south, north, west, east: Double

        init(_ points: ArraySlice<RoutePoint>, radius: Double) {
            let line = Array(points)
            origin = line[0]
            course = Course([line])
            let margin = radius / 110_000
            let latitudes = line.map(\.latitude)
            let longitudes = line.map(\.longitude)
            south = (latitudes.min() ?? 0) - margin
            north = (latitudes.max() ?? 0) + margin
            let latitude = min(90, max(abs(north), abs(south)))
            let width = margin / max(0.000001, cos(latitude * .pi / 180))
            west = (longitudes.min() ?? 0) - width
            east = (longitudes.max() ?? 0) + width
        }

        func distance(lat: Double, lon: Double) -> Double? {
            guard lat >= south, lat <= north else { return nil }
            let span = east - west
            guard span >= 180 || abs((lon - (east + west) / 2).remainder(dividingBy: 360)) <= span / 2 else { return nil }
            if let match = course.project(lat: lat, lon: lon, previous: nil) { return match.offset }
            // A place, waypoint or single-point segment has no projected edge.
            let dx = (lon - origin.longitude).remainder(dividingBy: 360) * cos((origin.latitude + lat) * .pi / 360)
            return hypot(dx, lat - origin.latitude) * 111_195.08
        }
    }

    private let sections: [Section]
    private let radius: Double

    init(lines: [[RoutePoint]], radius: Int) {
        self.radius = Double(radius)
        var result: [Section] = []
        for line in lines where !line.isEmpty {
            for start in stride(from: 0, to: max(1, line.count - 1), by: 64) {
                let end = min(start + 65, line.count)
                result.append(Section(line[start..<end], radius: Double(radius)))
            }
        }
        sections = result
    }

    func distance(lat: Double, lon: Double) -> Int? {
        var best: Double?
        for section in sections {
            if let d = section.distance(lat: lat, lon: lon), d <= radius { best = min(best ?? d, d) }
        }
        return best.map { Int($0.rounded()) }
    }
}
