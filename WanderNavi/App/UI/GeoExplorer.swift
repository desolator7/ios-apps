import MapKit
import Network
import SwiftUI

struct PlaceLayer: Identifiable {
    let id, title, symbol: String

    init(_ id: String, _ title: String, _ symbol: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }

    static let layers: [Self] = [
        .init("viewpoint", "Aussichtspunkte", "binoculars"),
        .init("summit", "Gipfel", "mountain.2"),
        .init("mountain-pass", "Pässe", "point.topleft.down.to.point.bottomright.curvepath"),
        .init("water", "Trinkwasser", "drop"),
        .init("shelter", "Unterstände", "house"),
        .init("hut", "Hütten", "house.lodge"),
        .init("picnic", "Picknickplätze", "basket"),
        .init("toilets", "Toiletten", "toilet"),
        .init("food-drinks", "Einkehr", "fork.knife"),
        .init("bakery", "Bäckereien", "birthday.cake"),
        .init("grocery-store", "Lebensmittel", "cart"),
        .init("hotel", "Unterkünfte", "bed.double"),
        .init("campsite", "Campingplätze", "tent"),
        .init("shower", "Duschen", "shower"),
        .init("attraction", "Sehenswürdigkeiten", "camera"),
        .init("climbing", "Klettern", "figure.climbing"),
        .init("barrier", "Barrieren", "exclamationmark.triangle"),
        .init("railway-station", "Bahnhöfe", "tram"),
        .init("bus-stop", "Bushaltestellen", "bus"),
        .init("tram-stop", "Straßenbahn", "tram.fill"),
        .init("subway-stop", "U-Bahn", "tram.tunnel.fill"),
        .init("ferry", "Fähren", "ferry"),
        .init("bicycle-parking", "Fahrradstellplätze", "bicycle"),
        .init("bicycle-rental", "Fahrradverleih", "bicycle.circle"),
        .init("bicycle-shop", "Fahrradläden", "wrench.and.screwdriver"),
        .init("parking", "Parkplätze", "parkingsign"),
        .init("garage", "Werkstätten", "wrench"),
        .init("gas-station", "Tankstellen", "fuelpump")
    ]
}

enum SectionTab: String { case tours = "Touren", places = "Orte" }
enum MapSheet: String, Identifiable {
    case archive, group, groups, offline, layers, search, photos, gallery, help
    var id: String { rawValue }
}

@MainActor
final class Explorer: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var settings = ExplorerSettings()
    @Published var window = MapWindow()
    @Published var move = 0
    @Published var following = false
    @Published var fix: CLLocation?
    @Published var online = true
    @Published var places: [MapPlace] = []
    @Published var nearby: [MapLocation] = []
    @Published var images: [String: [String: PhotoInfo]] = [:]
    @Published var people: [GroupPosition] = []
    @Published var refreshID = 0
    @Published var tab = SectionTab.tours
    @Published var level = 0
    @Published var sheet: MapSheet?
    @Published var planner: PlannerRequest?
    @Published var copyRequest: PlannerRequest?
    @Published var changeTo: Tour?
    @Published var selected: Tour?
    @Published var place: MapPlace?
    @Published var pin: MapLocation?
    @Published var active: Tour?
    @Published var waypoint: TourWaypoint?
    @Published private(set) var preview: (paths: [String], index: Int) = ([], 0)
    @Published var message: String?
    @Published var hint: String?
    @Published var loading: Int?
    @Published var layerHint: String?
    @Published var updatingStamp = false

    private let network = NWPathMonitor()
    private let locator = CLLocationManager()
    private var waiting = false
    private var namespace = ""
    private var selection = UUID()
    private var restored = false
    private var lastRouteKey: String { namespace + ".route" }

    override init() {
        super.init()
        network.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor [weak self] in self?.online = connected }
        }
        network.start(queue: DispatchQueue(label: "WanderNavi.Map"))
        locator.delegate = self
    }

    deinit { network.cancel() }

    func restore(scope: String?) {
        guard !restored else { return }
        restored = true
        namespace = "map." + (scope ?? "local")
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: namespace + ".settings"),
           let value = try? JSONDecoder().decode(ExplorerSettings.self, from: data) { settings = value }
        if let data = defaults.data(forKey: namespace + ".window"),
           let value = try? JSONDecoder().decode(MapWindow.self, from: data) { window = value; move += 1 }
    }

    func saveSettings() {
        guard restored else { return }
        var values = settings
        values.tourQuery = ""
        values.placeQuery = ""
        UserDefaults.standard.set(try? JSONEncoder().encode(values), forKey: namespace + ".settings")
    }

    func changed(_ view: MapWindow, gesture: Bool) {
        if gesture { following = false }
        guard restored else { return }
        if window != view { window = view }
        UserDefaults.standard.set(try? JSONEncoder().encode(view), forKey: namespace + ".window")
    }

    func center(_ lat: Double, _ lon: Double, zoom: Double = 15) {
        window.latitude = lat
        window.longitude = lon
        window.zoom = zoom
        move += 1
    }

    func zoom(_ by: Double) {
        window.zoom = min(19, max(1, window.zoom + by))
        move += 1
    }

    func frame(_ tour: Tour) {
        following = false
        window.fit(tour.lines, pins: tour.waypoints)
        move += 1
    }

    func locate(_ current: CLLocation?, recording: Bool) {
        if following { following = false; return }
        following = recording
        if let current, abs(current.timestamp.timeIntervalSinceNow) < 30 {
            center(current.coordinate.latitude, current.coordinate.longitude, zoom: max(15, window.zoom))
        } else {
            waiting = true
            switch locator.authorizationStatus {
            case .notDetermined: locator.requestWhenInUseAuthorization()
            default: locationManagerDidChangeAuthorization(locator)
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waiting else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .notDetermined: break
        default:
            waiting = false
            following = false
            message = "Erlaube den Standortzugriff in den iPhone-Einstellungen."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard waiting, let value = locations.last else { return }
        waiting = false
        fix = value
        center(value.coordinate.latitude, value.coordinate.longitude, zoom: max(15, window.zoom))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        waiting = false
        following = false
        message = "Der Standort ist gerade nicht verfügbar."
    }

    var matchingPlaces: [MapPlace] {
        let q = settings.placeQuery
        return places.filter { p in
            (settings.category == 0 || p.categoryID == settings.category)
                && (settings.stamps == "Alle" || p.collected == (settings.stamps == "Gesammelt"))
                && (q.isEmpty || [p.name,p.category,p.description,p.location].contains { $0.localizedStandardContains(q) })
        }
    }

    func showPhotos(_ paths: [String], at index: Int = 0) {
        guard paths.indices.contains(index) else { return }
        preview = (paths, index)
        sheet = .photos
    }

    func photos(_ tours: [Tour], _ places: [MapPlace]) -> [PhotoInfo] {
        guard settings.photos else { return [] }
        var result = [Int: PhotoInfo]()
        func add(_ info: [String: PhotoInfo]) {
            for p in info.values where p.position != nil { result[p.photoID] = p }
        }
        for tour in tours { if let info = images[String(tour.id)] { add(info) } }
        for p in places { add(p.photoInfo) }
        if let active { add(active.photoInfo) }
        if let selected { add(selected.photoInfo) }
        return result.values.sorted { $0.id < $1.id }
    }

    func refresh(_ server: WanderServer) async {
        guard server.origin != nil, online else { return }
        do {
            try await server.refresh()
            try Task.checkCancellation()
            hint = nil
            guard server.signedIn || server.session?.publicRead == true else { return }
            let items: [MapPlace] = try await server.query("/api/pois")
            try Task.checkCancellation()
            places = items
            if let place { self.place = items.first { $0.id == place.id } }
            refreshID += 1
        } catch { if !Task.isCancelled { hint = error.localizedDescription } }
    }

    // A changed capture location also affects this photo in other galleries.
    // Ask the server for each context's fallback marker after removing a GPS point.
    func reloadPhotoLocations(_ photoID: Int, server: WanderServer) async {
        let version = refreshID
        let scope = server.scope
        func contains(_ info: [String: PhotoInfo]) -> Bool {
            info.values.contains { $0.photoID == photoID }
        }
        do {
            if places.contains(where: { contains($0.photoInfo) }) {
                let fresh: [MapPlace] = try await server.query("/api/pois")
                guard server.scope == scope, refreshID == version else { return }
                places = fresh
                if let place { self.place = fresh.first { $0.id == place.id } }
            }
            if let active, active.id != selected?.id, contains(active.photoInfo) {
                let tour = try await server.detail(active.id)
                guard server.scope == scope, refreshID == version,
                      self.active?.id == tour.id, self.active?.revision == tour.revision else { return }
                self.active = tour
            }
        } catch {
            if server.scope == scope && refreshID == version {
                hint = "Einige Aufnahmeorte konnten nicht aktualisiert werden."
            }
        }
    }

    func loadPhotos(_ server: WanderServer) async {
        guard settings.photos, online, server.signedIn || server.session?.publicRead == true else {
            images = [:]
            return
        }
        do {
            let result: [String: [String: PhotoInfo]] = try await server.query("/api/tours/photos")
            if !Task.isCancelled { images = result }
        } catch { if !Task.isCancelled { hint = "Kartenfotos konnten nicht geladen werden." } }
    }

    var osmQuery: String {
        guard online, !settings.osm.isEmpty, window.zoom >= Double(settings.osmZoom) else { return "" }
        let keys = PlaceLayer.layers.map(\.id).filter(settings.osm.contains).joined(separator: ",")
        return "/api/osm?bbox=" + window.bounds.map { String($0) }.joined(separator: ",") + "&categories=" + keys
    }

    func loadOSM(_ server: WanderServer) async {
        let query = osmQuery
        layerHint = nil
        guard !query.isEmpty, server.signedIn || server.session?.publicRead == true else {
            nearby = []
            if !settings.osm.isEmpty && online && window.zoom < Double(settings.osmZoom) {
                layerHint = "OSM-Orte ab Zoom \(settings.osmZoom)"
            }
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(350))
            let result: [MapLocation] = try await server.query(query)
            if !Task.isCancelled { nearby = result.filter(\.valid) }
        } catch {
            if !Task.isCancelled { nearby = []; layerHint = "OSM-Orte nicht verfügbar. Bitte näher heranzoomen." }
        }
    }

    func followGroup(_ server: WanderServer, visible: Bool) async {
        people = []
        guard visible, online, server.signedIn, settings.group else { return }
        while !Task.isCancelled {
            do {
                let fresh = try await server.positions()
                try Task.checkCancellation()
                let start = Date()
                for _ in 0..<15 {
                    let current = fresh.filter { $0.remaining > Date().timeIntervalSince(start) }
                    if people.count != current.count || start.timeIntervalSinceNow > -1 { people = current }
                    try await Task.sleep(for: .seconds(1))
                }
            } catch {
                if Task.isCancelled { return }
                people = []
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    func clear() {
        selection = UUID()
        loading = nil
        place = nil
        pin = nil
        selected = nil
        waypoint = nil
    }

    func show(_ point: MapLocation) {
        clear()
        sheet = nil
        pin = point
        tab = .places
        level = 1
        following = false
        center(point.lat, point.lon, zoom: max(15, window.zoom))
    }

    func show(_ item: MapPlace) {
        clear()
        place = item
        tab = .places
        settings.places = true
        level = 1
        following = false
        center(item.lat, item.lon, zoom: max(15, window.zoom))
    }

    func toggleStamp(_ item: MapPlace, server: WanderServer) async {
        guard let key = item.primary, let user = server.session?.user, !updatingStamp else { return }
        updatingStamp = true
        defer { updatingStamp = false }
        do {
            let updated: MapPlace = try await server.post("/api/pois/\(item.id)/values", data: [
                "expected_user_id": user.id, "expected_version": item.version, "values": [key: item.collected != true]
            ])
            update(updated)
        } catch { message = error.localizedDescription }
    }

    func update(_ item: MapPlace) {
        if let index = places.firstIndex(where: { $0.id == item.id }) { places[index] = item }
        if place?.id == item.id { place = item }
    }

    func activate(_ tour: Tour?) {
        active = tour
        if let tour {
            settings.route = true
            UserDefaults.standard.set("\(tour.id)/\(tour.revision)", forKey: lastRouteKey)
        } else { UserDefaults.standard.removeObject(forKey: lastRouteKey) }
    }

    func restoreRoute(_ offline: OfflineStore, server: WanderServer) async {
        guard let scope = server.scope, offline.scope == scope, active == nil else { return }
        let key = UserDefaults.standard.string(forKey: lastRouteKey)
        if let saved = offline.packages.first(where: { "\($0.id)/\($0.tour.revision)" == key }) {
            active = saved.tour
        } else if let key, let id = Int(key.split(separator: "/").first ?? ""), online,
                  let tour = try? await server.detail(id), key == "\(tour.id)/\(tour.revision)",
                  active == nil, !Task.isCancelled, key == UserDefaults.standard.string(forKey: lastRouteKey) {
            active = tour
        }
    }

    func show(_ tour: Tour, server: WanderServer, offline: OfflineStore, recording: Bool, saved: Bool = false) async {
        clear()
        let selectionID = selection
        tab = .tours
        if level == 0 { window.height *= 0.56 }
        level = 1
        sheet = nil
        selected = tour
        frame(tour)
        let local = offline.scope == server.scope ? offline.packages.first { $0.id == tour.id && $0.tour.revision == tour.revision }?.tour : nil
        var route = tour
        if !route.isDetail {
            loading = tour.id
            defer { if selectionID == selection { loading = nil } }
            do {
                if !online { throw URLError(.notConnectedToInternet) }
                route = try await server.detail(tour.id)
            } catch {
                guard selectionID == selection else { return }
                guard let local else {
                    message = online ? error.localizedDescription : "Für die Navigation ohne Netz musst du diese Tour vorher offline sichern."
                    return
                }
                route = local
            }
        }
        guard selectionID == selection, !Task.isCancelled else { return }
        selected = route
        if !recording { activate(route) }
        else if saved { changeTo = route }
    }
}
