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

    mutating func fit(_ lines: [[RoutePoint]], pins: [TourWaypoint] = []) {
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
        zoom = min(15, max(1, log2(scale / 512)))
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
    var osmZoom = 12, placeZoom = 0, tourZoom = 0
    var placeNames = 13, tourNames = 20, osmNames = 20

    func matches(_ tour: Tour, currentYear: Int) -> Bool {
        if !tourQuery.isEmpty && ![tour.name, tour.location, tour.description].contains(where: {
            $0.localizedStandardContains(tourQuery)
        }) { return false }
        if !activity.isEmpty && tour.activity != activity || !visibility.isEmpty && tour.visibility != visibility { return false }
        switch status {
        case "Geplant": if !tour.planned { return false }
        case "Absolviert": if tour.completed == 0 { return false }
        case "Meine": if !tour.owner { return false }
        default: break
        }
        if year == 0 { return true }
        let years = tour.years(plansOnly: status == "Geplant")
        return years.isEmpty || years.contains { year == -1 ? ($0 == currentYear || $0 == currentYear - 1) : $0 == year }
    }
}

extension Tour {
    func years(plansOnly: Bool) -> [Int] {
        if !plansOnly && !visitYears.isEmpty { return visitYears }
        if planned, let date = plannedDate, let year = Int(date.prefix(4)) { return [year] }
        if let date = createdAt, let year = Int(date.prefix(4)) { return [year] }
        return []
    }
}
