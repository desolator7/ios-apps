import CoreGraphics
import Foundation

enum MapBase: String, CaseIterable, Identifiable, Codable {
    case apple = "Apple Karten"
    case satellite = "Satellit"
    case hybrid = "Hybrid"
    case open = "OpenFreeMap"
    case topo = "Offline-Topokarte"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .apple: return "map"
        case .satellite: return "globe.europe.africa"
        case .hybrid: return "square.3.layers.3d"
        case .open: return "globe"
        case .topo: return "mountain.2"
        }
    }
}

struct MapPlace: Identifiable, Decodable, Hashable {
    let id: Int
    let name, description, location, category, color, icon: String
    let lat, lon: Double
    let categoryID: Int
    let visibility: String
    let editable: Bool
    let photos: [String]
    let photoInfo: [String: PhotoInfo]
    let primary: String?
    let version: Int
    let collected: Bool?
    let goal: String

    enum Goal: Hashable {
        case named(category: Int, code: String)
        case site(category: Int, id: Int)
    }

    var stampGoal: Goal {
        goal.isEmpty ? .site(category: categoryID, id: id) : .named(category: categoryID, code: goal)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, location, category, color, icon, lat, lon, categoryID = "category_id"
        case visibility, editable, photos, photoInfo = "photo_info", primary, version, values, goal, categoryIcon = "category_icon"
    }

    private struct Field: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decode(String.self, forKey: .description)
        location = try c.decode(String.self, forKey: .location)
        category = try c.decode(String.self, forKey: .category)
        categoryID = try c.decode(Int.self, forKey: .categoryID)
        color = try c.decode(String.self, forKey: .color)
        let symbol = try c.decode(String.self, forKey: .icon)
        icon = try symbol.isEmpty ? c.decode(String.self, forKey: .categoryIcon) : symbol
        lat = try c.decode(Double.self, forKey: .lat)
        lon = try c.decode(Double.self, forKey: .lon)
        guard (-90...90).contains(lat), (-180...180).contains(lon) else { throw WanderError.invalidResponse }
        visibility = try c.decode(String.self, forKey: .visibility)
        editable = try c.decode(Bool.self, forKey: .editable)
        photos = try c.decode([String].self, forKey: .photos)
        photoInfo = try c.decode([String: PhotoInfo].self, forKey: .photoInfo)
        goal = try c.decodeIfPresent(String.self, forKey: .goal) ?? ""
        primary = try c.decodeIfPresent(String.self, forKey: .primary)
        version = try c.decode(Int.self, forKey: .version)
        if let key = primary {
            let values = try c.nestedContainer(keyedBy: Field.self, forKey: .values)
            collected = try values.decodeIfPresent(Bool.self, forKey: Field(stringValue: key)) ?? false
        } else { collected = nil }
    }

    var symbol: String {
        ["star":"star.fill", "utensils":"fork.knife", "coffee":"cup.and.saucer.fill", "mountain":"mountain.2.fill",
         "trees":"tree.fill", "camera":"camera.fill", "stamp":"checkmark.seal", "flag":"flag.fill",
         "house":"house.fill", "house-crack":"building.columns", "landmark":"building.columns.fill"][icon] ?? "mappin"
    }
}

struct MapLocation: Hashable, Decodable, Identifiable {
    let name: String
    let lat, lon: Double
    var category: String? = nil
    var id: String { "\(lat)/\(lon)/\(name)/\(category ?? "")" }
    var valid: Bool { (-90...90).contains(lat) && (-180...180).contains(lon) }
}

struct WaypointMarker {
    let point: RoutePoint
    let symbol, title: String
    let stop: TourWaypoint?
    let endpoint: Bool
}

private extension RoutePoint {
    func near(_ other: RoutePoint?) -> Bool {
        guard let other else { return false }
        return abs(longitude - other.longitude) + abs(latitude - other.latitude) < 0.00015
    }
}

extension Tour {
    var hasNavigableRoute: Bool { lines.contains { $0.count > 1 } }

    private var roundTrip: Bool {
        isLoop ?? (lines.first?.first?.near(lines.last?.last) == true)
    }

    // Map numbers retain the original index, including hidden shaping points.
    var waypointMarkers: [WaypointMarker] {
        let start = lines.first?.first, end = lines.last?.last, loop = roundTrip
        var first = waypoints.firstIndex { $0.role != "note" }
        var last = waypoints.lastIndex { $0.role != "note" }
        if let index = first, index == last {
            let stop = waypoints[index]
            let point = RoutePoint(latitude: stop.latitude, longitude: stop.longitude)
            if start != nil && !point.near(start) { first = nil }
            if first == last || !point.near(end) { last = nil }
        }
        var markers: [WaypointMarker] = []
        if let start, first == nil {
            markers.append(.init(point: start, symbol: loop ? "S/Z" : "S",
                                 title: loop ? "Start und Ziel" : "Start", stop: nil, endpoint: true))
        }
        if let end, last == nil, !loop {
            markers.append(.init(point: end, symbol: "Z", title: "Ziel", stop: nil, endpoint: true))
        }
        for (i, stop) in waypoints.enumerated() {
            let endpoint = i == first || i == last
            if (stop.role == "shape" && !endpoint) || (loop && i == last && first != nil) { continue }
            let symbol = endpoint ? (loop ? "S/Z" : (i == first ? "S" : "Z")) : String(i + 1)
            let point = RoutePoint(latitude: stop.latitude, longitude: stop.longitude)
            markers.append(.init(point: point, symbol: symbol, title: stop.name.isEmpty ? "Wegpunkt \(i + 1)" : stop.name,
                                 stop: stop, endpoint: endpoint))
        }
        return markers
    }

    // The list numbers visible rows. Keep a return stop with its own information.
    var waypointRows: [TourWaypoint] {
        let visible = waypoints.filter { $0.role != "shape" }
        guard roundTrip else { return visible }
        let route = waypoints.filter { $0.role != "note" }
        guard route.count > 2, let start = route.first, let end = route.last, start.role != "shape",
              start.latitude == end.latitude, start.longitude == end.longitude else { return visible }
        let name = end.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholder = name.range(of: #"(?i)^((Wegpunkt|Formpunkt)\s+\d+|-?\d{1,3}\.\d+,\s*-?\d{1,3}\.\d+)$"#,
                                     options: .regularExpression) != nil
        let details = (!name.isEmpty && name != start.name && name != "Ziel" && (end.placeID != nil || !placeholder))
            || (!end.description.isEmpty && end.description != start.description)
            || (end.placeID != nil && end.placeID != start.placeID) || !end.photos.isEmpty
        return details ? visible : visible.filter { $0.id != end.id }
    }
}

/// The first photo anchors its group. Grid cells only limit the distance checks.
struct PhotoMarkers {
    private struct Location: Hashable {
        let photo: Int
        let longitude, latitude: Double
    }

    static func distinct(_ photos: some Sequence<PhotoInfo>) -> [PhotoInfo] {
        var seen = Set<Location>()
        return photos.sorted { $0.id < $1.id }.filter { photo in
            guard let position = photo.position else { return false }
            return seen.insert(Location(photo: photo.photoID, longitude: position.lon, latitude: position.lat)).inserted
        }
    }

    private let radius: CGFloat = 40
    private let searchBounds: CGRect
    private var cells: [SIMD2<Int>: [Int]] = [:]
    private(set) var groups: [(point: CGPoint, paths: [String])] = []

    init(bounds: CGRect) {
        let padding = radius + 20
        searchBounds = bounds.insetBy(dx: -padding, dy: -padding)
    }

    mutating func add(_ path: String, at point: CGPoint) {
        guard searchBounds.contains(point) else { return }
        let col = Int(floor(point.x / radius)), row = Int(floor(point.y / radius))
        var first = groups.count
        for x in (col - 1)...(col + 1) {
            for y in (row - 1)...(row + 1) {
                guard let indices = cells[SIMD2(x, y)] else { continue }
                for index in indices where index < first {
                    let anchor = groups[index].point
                    if hypot(anchor.x - point.x, anchor.y - point.y) < radius { first = index }
                }
            }
        }
        if first == groups.count {
            cells[SIMD2(col, row), default: []].append(first)
            groups.append((point, [path]))
        } else {
            groups[first].paths.append(path)
        }
    }
}

/// A north-up view in normalized Web Mercator space, independent of the map engine.
struct MapWindow: Equatable, Codable {
    var latitude = 51.2
    var longitude = 10.4
    var zoom = 5.0
    var width = 375.0
    var height = 480.0

    static func y(_ latitude: Double) -> Double {
        (1 - asinh(tan(min(85.05112878, max(-85.05112878, latitude)) * .pi / 180)) / .pi) / 2
    }

    static func latitude(_ y: Double) -> Double {
        atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi
    }

    var world: Double { 512 * pow(2, zoom) }
    var bounds: [Double] {
        let h = height / (2 * world), w = width * 180 / world, y = Self.y(latitude)
        return [max(-180, longitude - w), Self.latitude(y + h), min(180, longitude + w), Self.latitude(y - h)]
    }

    func contains(lat: Double, lon: Double) -> Bool {
        let b = bounds
        return lat >= b[1] && lat <= b[3] && lon >= b[0] && lon <= b[2]
    }

    // Test line crossings as well as vertices. A long segment may cross a small viewport.
    func contains(_ tour: Tour) -> Bool {
        let b = bounds
        for line in tour.overview {
            var last: RoutePoint?
            for p in line {
                if p.longitude >= b[0], p.longitude <= b[2], p.latitude >= b[1], p.latitude <= b[3] { return true }
                defer { last = p }
                guard let a = last else { continue }
                var lo = 0.0, hi = 1.0
                for (x, y, lower, upper) in [(a.longitude,p.longitude,b[0],b[2]), (a.latitude,p.latitude,b[1],b[3])] {
                    if x == y {
                        if x < lower || x > upper { hi = -1 }
                    } else {
                        let u = (lower - x) / (y - x), v = (upper - x) / (y - x)
                        lo = max(lo, min(u,v))
                        hi = min(hi, max(u,v))
                    }
                }
                if lo <= hi { return true }
            }
        }
        return false
    }

    mutating func fit(_ lines: [[RoutePoint]], pins: [TourWaypoint] = [], maximumZoom: Double = 15) {
        var west = 180.0, east = -180.0, top = 1.0, bottom = 0.0
        func add(_ lat: Double, _ lon: Double) {
            let y = Self.y(lat)
            west = min(west, lon); east = max(east, lon)
            top = min(top, y); bottom = max(bottom, y)
        }
        for line in lines { for p in line { add(p.latitude, p.longitude) } }
        for p in pins { add(p.latitude, p.longitude) }
        guard east >= west else { return }
        latitude = Self.latitude((top + bottom) / 2)
        longitude = (west + east) / 2
        let scale = min(max(80, width - 94) / max(0.000001, (east - west) / 360),
                        max(80, height - 122) / max(0.000001, bottom - top))
        zoom = min(maximumZoom, max(1, log2(scale / 512)))
    }
}

struct ExplorerSettings: Codable, Equatable {
    var base = MapBase.apple
    var tours = true, places = false, photos = false, route = true, track = true, group = false
    var osm = Set<String>()
    var year = -1
    var category = 0
    var tourArea = false, placeArea = false
    var status = "Alle", activity = "", visibility = "", stamps = "Alle"
    var tourQuery = "", placeQuery = ""
    var tourOrder: [TourCriterion]?
    var osmZoom = 12, placeZoom = 0, tourZoom = 0
    var placeNames = 13, tourNames = 20, osmNames = 20

    func matchingPlaces(_ places: [MapPlace]) -> [MapPlace] {
        // A collected alternative may lie outside the current search or viewport.
        let done: Set<MapPlace.Goal> = stamps == "Offen" ? Set(places.lazy.filter { $0.collected == true }.map(\.stampGoal)) : []
        return places.filter { place in
            guard category == 0 || place.categoryID == category else { return false }
            switch stamps {
            case "Offen": guard place.collected == false, !done.contains(place.stampGoal) else { return false }
            case "Offene Standorte": guard place.collected == false else { return false }
            case "Gesammelt": guard place.collected == true else { return false }
            default: break
            }
            return placeQuery.isEmpty || [place.name, place.category, place.description, place.location]
                .contains { $0.localizedStandardContains(placeQuery) }
        }
    }

    var hasTourFilters: Bool {
        !tourQuery.isEmpty || tourArea || year != -1 || status != "Alle" || !activity.isEmpty || !visibility.isEmpty
    }

    mutating func resetTourFilters() {
        tourQuery = ""
        tourArea = false
        year = -1
        status = "Alle"
        activity = ""
        visibility = ""
    }

    func criteria(guest: Bool) -> [TourCriterion] {
        var available = Set(TourSortField.available(guest: guest))
        let order = (tourOrder ?? []).filter { available.remove($0.field) != nil }
        return order.isEmpty ? [TourCriterion(.createdAt)] : order
    }

    func matches(_ tour: Tour, currentYear: Int) -> Bool {
        let query = tourQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty && ![tour.name, tour.location, tour.description].contains(where: {
            $0.localizedStandardContains(query)
        }) { return false }
        if !activity.isEmpty && tour.activity != activity || !visibility.isEmpty && tour.visibility != visibility { return false }
        switch status {
        case "Geplant": if !tour.planned { return false }
        case "Absolviert": if tour.completed == 0 { return false }
        case "Meine": if !tour.owner { return false }
        default: break
        }
        if year == 0 { return true }
        let years = tour.years(plansOnly: status == "Geplant", visitsOnly: status == "Absolviert")
        return years.isEmpty || years.contains { year == -1 ? ($0 == currentYear || $0 == currentYear - 1) : $0 == year }
    }
}

extension Tour {
    // Visits and appointments are calendar days. Server timestamps refer to instants.
    static func instant(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let stamp = raw.count == 10 ? raw + "T00:00:00Z" : raw
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: stamp.contains(".")).parse(stamp)
    }

    static func yearOptions(_ tours: [Tour], currentYear: Int) -> [Int] {
        var years: Set<Int> = [currentYear, currentYear - 1]
        for tour in tours {
            years.formUnion(tour.years(plansOnly: false))
            if tour.planned { years.formUnion(tour.years(plansOnly: true)) }
        }
        return years.sorted(by: >)
    }

    func years(plansOnly: Bool, visitsOnly: Bool = false) -> [Int] {
        if !plansOnly {
            if !visitYears.isEmpty { return visitYears }
            if let date = lastVisit, let year = Int(date.prefix(4)) { return [year] }
        }
        if !visitsOnly, planned, let date = plannedDate, let year = Int(date.prefix(4)) { return [year] }
        if let date = createdAt, date.count == 10, let year = Int(date.prefix(4)) { return [year] }
        if let date = Self.instant(createdAt) { return [Calendar.current.component(.year, from: date)] }
        return []
    }

    static let activities = [("hike", "Wandern"), ("bike", "Radfahren"), ("mtb", "Mountainbike"),
                             ("ebike", "E-Bike"), ("other", "Sonstiges")]

    var activityTitle: String {
        Self.activities.first { $0.0 == activity }?.1 ?? "Sonstiges"
    }
}

enum TourSortField: String, CaseIterable, Codable {
    case createdAt, updatedAt, name, location, distance, ascent, descent, duration, activity, plannedDate, lastVisit, completed

    static func available(guest: Bool) -> [Self] {
        allCases.filter { !guest || ![Self.plannedDate, .lastVisit, .completed].contains($0) }
    }
}

struct TourCriterion: Equatable, Codable {
    let field: TourSortField
    var descending: Bool

    init(_ field: TourSortField, descending: Bool? = nil) {
        self.field = field
        self.descending = descending ?? [.createdAt, .updatedAt, .lastVisit, .completed].contains(field)
    }

    private enum Key {
        case text(String), number(Double), missing
    }

    private func key(_ tour: Tour) -> Key {
        func timestamp(_ raw: String?) -> Key {
            guard let date = Tour.instant(raw) else { return .missing }
            return .number(date.timeIntervalSince1970)
        }
        switch field {
        case .createdAt: return timestamp(tour.createdAt)
        case .updatedAt: return timestamp(tour.updatedAt)
        case .plannedDate: return timestamp(tour.plannedDate)
        case .lastVisit: return timestamp(tour.lastVisit)
        case .name, .location:
            let value = (field == .name ? tour.name : tour.location).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? .missing : .text(value)
        case .activity: return .text(tour.activityTitle)
        case .distance: return .number(tour.distance)
        case .ascent: return .number(tour.ascent)
        case .descent: return .number(tour.descent)
        case .duration: return .number(tour.duration)
        case .completed: return .number(Double(tour.completed))
        }
    }

    static func sorted(_ tours: [Tour], by order: [Self]) -> [Tour] {
        guard tours.count > 1 else { return tours }
        // Parse each date once. Empty regions and missing dates stay last in either direction.
        let keys = tours.map { tour in order.map { $0.key(tour) } }
        let locale = Locale(identifier: "de_DE")
        let indices = tours.indices.sorted { a, b in
            for i in order.indices {
                let descending = order[i].descending
                switch (keys[a][i], keys[b][i]) {
                case (.missing, .missing): continue
                case (.missing, _): return false
                case (_, .missing): return true
                case let (.number(x), .number(y)):
                    if x != y { return descending ? x > y : x < y }
                case let (.text(x), .text(y)):
                    let result = x.compare(y, options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: locale)
                    if result != .orderedSame { return descending ? result == .orderedDescending : result == .orderedAscending }
                default: continue
                }
            }
            return tours[a].id > tours[b].id
        }
        return indices.map { tours[$0] }
    }
}
