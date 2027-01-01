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
    let removable: Bool?
    let distance: Int?
    var url: String { "/api/assets/\(id)" }
    var assignmentsPath: String { url + "/assignments" }
    var hasExactPosition: Bool { position?.source == "gps" || position?.source == "manual" }
    fileprivate var validIDs: Bool { id > 0 && photoID > 0 }

    private enum CodingKeys: String, CodingKey {
        case id, own, position, assigned, removable, distance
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

struct PhotoAssignments: Decodable {
    struct Item: Decodable, Hashable {
        let kind, name, visibility: String
    }

    let items: [Item]
    // Hidden assignments also count, so this cannot be inferred from items.count.
    let last: Bool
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

    fileprivate var validIDs: Bool {
        switch self {
        case let .tour(id), let .place(id): return id > 0
        case let .waypoint(tour, id), let .visit(tour, id): return tour > 0 && id > 0
        }
    }

    fileprivate var fields: [String: Int] {
        switch self {
        case let .waypoint(_, id): return ["waypoint_id": id]
        case let .visit(_, id): return ["visit_id": id]
        case .tour, .place: return [:]
        }
    }

    func library(_ filter: PhotoFilter, radius: Int, source: Int?, offset: Int) throws -> String {
        guard validIDs, (0...Int(Int32.max)).contains(offset) else { throw WanderError.invalidResponse }
        switch (self, filter) {
        case (.place, .route), (.tour, .nearby), (.visit, .nearby): throw WanderError.invalidResponse
        default: break
        }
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
        guard validIDs, (1...100).contains(photos.count),
              photos.allSatisfy({ $0.validIDs && $0.assigned != true }),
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
        guard validIDs else { throw WanderError.invalidResponse }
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
    let parentEditable: Bool
    let paths: [String]
    let photoInfo: [String: PhotoInfo]
    let thumbnailPhoto: Int?
    let center: RoutePoint?
    let route: [[RoutePoint]]

    // Only the signed-in user's own visits are returned, even on a read-only tour.
    var editable: Bool {
        guard id.validIDs else { return false }
        if case .visit = id { return true }
        return parentEditable
    }

    private init(id: PhotoTarget, name: String, visibility: String, parentEditable: Bool,
                 paths: [String], photoInfo: [String: PhotoInfo], thumbnailPhoto: Int?,
                 center: RoutePoint?, route: [[RoutePoint]]) {
        self.id = id
        self.name = name
        self.visibility = visibility
        self.parentEditable = parentEditable
        self.paths = paths
        self.thumbnailPhoto = thumbnailPhoto
        self.center = center
        self.route = route
        // A tour's metadata dictionary also contains links from other albums.
        self.photoInfo = paths.reduce(into: [:]) { result, path in
            if let photo = photoInfo[path], photo.validIDs, photo.url == path { result[path] = photo }
        }
    }

    static func place(id: Int, name: String, visibility: String, editable: Bool,
                      latitude: Double, longitude: Double, photos: [String],
                      photoInfo: [String: PhotoInfo] = [:]) -> PhotoAlbum {
        PhotoAlbum(id: .place(id), name: name, visibility: visibility, parentEditable: editable,
                   paths: photos, photoInfo: photoInfo, thumbnailPhoto: nil,
                   center: RoutePoint(latitude: latitude, longitude: longitude), route: [])
    }

    static func albums(for tour: Tour) -> [PhotoAlbum] {
        var route = tour.lines.filter { !$0.isEmpty }
        if route.isEmpty, let first = tour.waypoints.first {
            route = [[RoutePoint(latitude: first.latitude, longitude: first.longitude)]]
        }
        func album(_ id: PhotoTarget, _ name: String, _ paths: [String], center: RoutePoint? = nil) -> PhotoAlbum {
            PhotoAlbum(id: id, name: name, visibility: tour.visibility, parentEditable: tour.editable,
                       paths: paths, photoInfo: tour.photoInfo, thumbnailPhoto: tour.thumbnailPhoto,
                       center: center, route: route)
        }
        var albums = [album(.tour(tour.id), tour.name, tour.photos)]
        for (index, point) in tour.waypoints.enumerated() where point.id > 0 && point.role != "shape" {
            let name = point.name.isEmpty ? "Wegpunkt \(index + 1)" : point.name
            albums.append(album(.waypoint(tour: tour.id, id: point.id), "\(name) · \(tour.name)", point.photos,
                                center: RoutePoint(latitude: point.latitude, longitude: point.longitude)))
        }
        for visit in tour.visits where visit.id > 0 {
            let date = visit.date?.split(separator: "-").reversed().joined(separator: ".")
            albums.append(album(.visit(tour: tour.id, id: visit.id),
                                "\(date ?? "Ohne Datum") · #\(visit.id) · \(tour.name)", visit.photos))
        }
        return albums
    }

    private func canManage(_ photo: PhotoInfo) -> Bool {
        editable && photoInfo[photo.url] == photo
    }

    func canUseAsCover(_ photo: PhotoInfo) -> Bool {
        switch id {
        case .tour, .visit: return parentEditable && canManage(photo)
        case .waypoint, .place: return false
        }
    }

    func canRemove(_ photo: PhotoInfo) -> Bool {
        guard canManage(photo) else { return false }
        // A visit photo can appear in the main gallery without a direct tour assignment.
        if case .tour = id { return photo.removable != false }
        return true
    }

    func canEditPosition(_ photo: PhotoInfo) -> Bool { photo.own && canManage(photo) }

    func canAttach(_ photo: PhotoInfo) -> Bool { parentEditable && canManage(photo) }

    func coverBody(_ photo: PhotoInfo) throws -> Data {
        guard canUseAsCover(photo) else { throw WanderError.invalidResponse }
        // Even when selected in a visit, the cover belongs to the tour.
        var body: [String: Any] = ["action": "thumbnail", "photo": photo.id]
        if thumbnailPhoto == photo.id { body["photo"] = NSNull() }
        return try JSONSerialization.data(withJSONObject: body)
    }

    func deletionBody(_ photo: PhotoInfo, expectedLast: Bool) throws -> Data {
        guard canRemove(photo) else { throw WanderError.invalidResponse }
        var body: [String: Any] = id.fields
        body["action"] = "delete"
        body["photo"] = photo.id
        body["expected_last"] = expectedLast
        return try JSONSerialization.data(withJSONObject: body)
    }

    func positionBody(_ photo: PhotoInfo, point: RoutePoint?) throws -> Data {
        guard canEditPosition(photo) else { throw WanderError.invalidResponse }
        var body: [String: Any] = id.fields
        body["action"] = "position"
        body["photo"] = photo.id
        if let point {
            guard (-90...90).contains(point.latitude), (-180...180).contains(point.longitude) else {
                throw WanderError.message("Bitte wähle einen gültigen Aufnahmeort.")
            }
            body["position"] = ["lat": point.latitude, "lon": point.longitude]
        } else {
            guard photo.hasExactPosition else { throw WanderError.invalidResponse }
            body["position"] = NSNull()
        }
        return try JSONSerialization.data(withJSONObject: body)
    }

    // A cached album can predate a change of name, access or editing rights.
    func editableSnapshot(from data: Data) throws -> PhotoAlbum? {
        guard let latest = try updated(from: data).first(where: { $0.id == id }),
              latest.name == name, latest.visibility == visibility, latest.editable,
              ["private", "group", "public"].contains(visibility) else { return nil }
        return latest
    }

    func updated(from data: Data) throws -> [PhotoAlbum] {
        guard id.validIDs else { throw WanderError.invalidResponse }
        switch id {
        case let .place(expected):
            let place = try JSONDecoder().decode(MapPlace.self, from: data)
            guard place.id == expected else { throw WanderError.invalidResponse }
            return [.place(id: place.id, name: place.name, visibility: place.visibility, editable: place.editable,
                           latitude: place.lat, longitude: place.lon, photos: place.photos, photoInfo: place.photoInfo)]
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
