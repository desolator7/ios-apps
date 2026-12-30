import MapKit
import SwiftUI

private struct GeoPlace: Decodable, Identifiable {
    let id = UUID()
    let name: String
    let lat, lon: Double
    private enum CodingKeys: CodingKey { case name, lat, lon }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var waypoint: [String: Any] {
        ["name": name, "lat": lat, "lon": lon, "role": "via", "mode": "snap"]
    }
}

private struct HikingPreview: Decodable {
    struct Leg: Decodable {
        let mode: String
        let points: [RoutePoint]
        var coordinates: [CLLocationCoordinate2D] {
            points.map { .init(latitude: $0.latitude, longitude: $0.longitude) }
        }
    }

    let distance, duration, ascent: Double
    let segments: [Leg]
    var hasGap: Bool { segments.contains { $0.mode == "straight" } }
}

private struct PlaceLayer: Identifiable {
    let id, title, symbol: String

    init(_ id: String, _ title: String, _ symbol: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }

    static let layers: [Self] = [
        .init("", "Keine OSM-Orte", "eye.slash"),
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

struct GeoExplorer: View {
    @EnvironmentObject private var server: WanderServer
    @Environment(\.verticalSizeClass) private var verticalSize
    private static let initial = MKCoordinateRegion(
        center: .init(latitude: 51.2, longitude: 10.4),
        latitudinalMeters: 770_000, longitudinalMeters: 520_000
    )
    @State private var camera: MapCameraPosition = .region(Self.initial)
    @State private var region = Self.initial
    @State private var query = ""
    @State private var searching = false
    @State private var suggestions: [GeoPlace] = []
    @State private var searchHint = ""
    @State private var layerID = ""
    @State private var nearby: [GeoPlace] = []
    @State private var layerHint = ""
    @State private var selected: UUID?
    @State private var pin: GeoPlace?
    @State private var start: GeoPlace?
    @State private var goal: GeoPlace?
    @State private var preview: HikingPreview?
    @State private var routing = false
    @State private var routeProblem: String?
    @State private var request: UUID?

    private var layer: PlaceLayer {
        PlaceLayer.layers.first { $0.id == layerID } ?? PlaceLayer.layers[0]
    }

    private var focus: GeoPlace {
        pin ?? GeoPlace(name: "Kartenmitte", lat: region.center.latitude, lon: region.center.longitude)
    }

    var body: some View {
        VStack(spacing: 0) {
            MapReader { reader in
                map.onTapGesture { location in
                    // When a category is active, MapKit handles marker selection.
                    guard layerID.isEmpty, let point = reader.convert(location, from: .local) else { return }
                    pin = GeoPlace(name: "Markierung", lat: point.latitude, lon: point.longitude)
                }
            }
            controls
        }
            .wanderScreen()
            .navigationTitle("Orte & Wege")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu {
                    Picker("OpenStreetMap", selection: $layerID) {
                        ForEach(PlaceLayer.layers) { item in
                            Label(item.title, systemImage: item.symbol).tag(item.id)
                        }
                    }
                } label: {
                    Label("OSM-Orte", systemImage: layerID.isEmpty ? "square.3.layers.3d" : layer.symbol)
                }
                Button("Zurücksetzen", systemImage: "arrow.counterclockwise") { reset() }
            }
            .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Ort, PLZ oder Wanderziel")
            .searchSuggestions {
                if !searchHint.isEmpty { Text(searchHint).foregroundStyle(WanderTheme.secondaryText) }
                ForEach(suggestions) { item in
                    Button { pick(item) } label: {
                        Label(item.name, systemImage: "mappin.and.ellipse")
                    }
                }
            }
            .onSubmit(of: .search) { if let first = suggestions.first { pick(first) } }
            .task(id: query) { await search() }
            .task(id: nearbyPath) { await loadNearby() }
            .task(id: request) { await calculate() }
            .onChange(of: server.scope) { _, _ in reset() }
    }

    private var map: some View {
        Map(position: $camera, selection: $selected) {
            if let preview {
                ForEach(preview.segments.indices, id: \.self) { index in
                    let leg = preview.segments[index]
                    let coordinates = leg.coordinates
                    let dash: [CGFloat] = leg.mode == "straight" ? [8, 12] : []
                    MapPolyline(coordinates: coordinates)
                        .stroke(WanderTheme.routeOutline, style: StrokeStyle(lineWidth: 8, lineCap: .round, dash: dash))
                    MapPolyline(coordinates: coordinates)
                        .stroke(WanderTheme.gold, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: dash))
                }
            }
            ForEach(nearby) { place in
                Marker(place.name.isEmpty ? layer.title : place.name,
                       systemImage: layer.symbol, coordinate: place.coordinate)
                    .tint(WanderTheme.waypoint).tag(place.id)
            }
            if let start { Marker("Start", systemImage: "figure.hiking", coordinate: start.coordinate).tint(WanderTheme.mapStart) }
            if let goal { Marker("Ziel", systemImage: "flag.fill", coordinate: goal.coordinate).tint(WanderTheme.mapGoal) }
            if let pin { Marker(pin.name, coordinate: pin.coordinate).tint(WanderTheme.position) }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass(); MapScaleView() }
        .onMapCameraChange { context in
            region = context.region
            if camera.positionedByUser { pin = nil }
        }
        .onChange(of: selected) { _, id in
            guard let id, let point = nearby.first(where: { $0.id == id }) else { return }
            selected = nil
            pick(GeoPlace(name: point.name.isEmpty ? layer.title : point.name, lat: point.lat, lon: point.lon))
        }
        .overlay {
            if pin == nil {
                Image(systemName: "plus.circle.fill").font(.title2)
                    .symbolRenderingMode(.palette).foregroundStyle(WanderTheme.gold, WanderTheme.night)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) {
            if !layerID.isEmpty {
                Link(destination: URL(string: "https://www.openstreetmap.org/copyright")!) {
                    Text("\(layer.title) · \(layerHint) · © OpenStreetMap")
                        .font(.caption).multilineTextAlignment(.center)
                        .foregroundStyle(WanderTheme.accent)
                        .padding(8).background(WanderTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal, 40).padding(.top, 8)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            if verticalSize != .compact {
                Text(pin?.name ?? (layerID.isEmpty ? "Karte antippen oder verschieben" : "Ort antippen oder Karte verschieben"))
                    .font(.subheadline).lineLimit(2)
            }
            HStack {
                Button("Start", systemImage: start == nil ? "circle" : "checkmark.circle.fill") {
                    start = focus
                    pin = nil
                    invalidate()
                }
                Button("Ziel", systemImage: goal == nil ? "flag" : "flag.fill") {
                    goal = focus
                    pin = nil
                    invalidate()
                }
                Button {
                    request = UUID()
                } label: {
                    if routing { ProgressView().tint(WanderTheme.night) } else { Label("Weg", systemImage: "figure.hiking") }
                }
                .wanderPrimaryButton()
                .disabled(start == nil || goal == nil || !server.signedIn || routing)
            }
            .buttonStyle(.bordered)
            if let routeProblem {
                Text(routeProblem).foregroundStyle(WanderTheme.error).font(.footnote)
            } else if let preview {
                let km = (preview.distance / 1000).formatted(.number.precision(.fractionLength(1)))
                let minutes = (preview.duration / 60).rounded().formatted()
                Text("\(km) km   ·   \(minutes) min   ·   ↗ \(preview.ascent.rounded().formatted()) m")
                    .font(.subheadline.monospacedDigit().weight(.medium))
                if preview.hasGap {
                    Label("Gestrichelt ist nur die Luftlinie. Kein Weg gefunden.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(WanderTheme.warning)
                }
            } else if !server.signedIn {
                Text("Melde dich für die Wegberechnung an.").font(.caption).foregroundStyle(WanderTheme.mutedText)
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 8)
        .frame(maxWidth: .infinity).wanderPanel()
    }

    private func pick(_ place: GeoPlace) {
        searching = false
        query = ""
        pin = place
        camera = .region(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 2200, longitudinalMeters: 2200))
    }

    private func invalidate() {
        request = nil
        preview = nil
        routing = false
        routeProblem = nil
    }

    private func reset() {
        invalidate()
        pin = nil
        start = nil
        goal = nil
        query = ""
        layerID = ""
        selected = nil
    }

    private func search() async {
        suggestions = []
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (3...100).contains(text.count),
              let q = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            searchHint = "Bitte 3 bis 100 Zeichen eingeben."
            return
        }
        searchHint = "Suche läuft …"
        do {
            try await Task.sleep(for: .milliseconds(300))
            let items: [GeoPlace] = try await server.query("/api/geocode?q=" + q)
            try Task.checkCancellation()
            suggestions = items.filter { CLLocationCoordinate2DIsValid($0.coordinate) }
            searchHint = suggestions.isEmpty ? "Keine Treffer." : ""
        } catch {
            if !Task.isCancelled { searchHint = error.localizedDescription }
        }
    }

    private var nearbyPath: String? {
        guard !layerID.isEmpty else { return nil }
        let dx = region.span.longitudeDelta / 2, dy = region.span.latitudeDelta / 2
        let x = region.center.longitude, y = region.center.latitude
        guard dx <= 0.25, dy <= 0.25, abs(x) + dx <= 180, abs(y) + dy <= 90 else { return nil }
        return "/api/osm?bbox=\(x - dx),\(y - dy),\(x + dx),\(y + dy)&categories=\(layerID)"
    }

    private func loadNearby() async {
        nearby = []
        guard let path = nearbyPath else { layerHint = "Bitte näher heranzoomen"; return }
        layerHint = "Lädt …"
        do {
            try await Task.sleep(for: .milliseconds(350))
            let places: [GeoPlace] = try await server.query(path)
            try Task.checkCancellation()
            nearby = places.filter { CLLocationCoordinate2DIsValid($0.coordinate) }
            layerHint = "\(nearby.count) Orte"
        } catch {
            if !Task.isCancelled { layerHint = error.localizedDescription }
        }
    }

    private func calculate() async {
        guard request != nil, let start, let goal else { return }
        guard start.lat != goal.lat || start.lon != goal.lon else {
            routeProblem = "Bitte wähle unterschiedliche Punkte für Start und Ziel."
            return
        }
        routeProblem = nil
        routing = true
        do {
            let result: HikingPreview = try await server.post("/api/route", data: [
                "activity": "hike", "waypoints": [start.waypoint, goal.waypoint]
            ])
            try Task.checkCancellation()
            let points = result.segments.flatMap(\.coordinates)
            guard points.count > 1 else { throw WanderError.invalidResponse }
            preview = result
            pin = nil
            let bounds = points.reduce(MKMapRect.null) { area, location in
                area.union(MKMapRect(origin: MKMapPoint(location), size: MKMapSize(width: 1, height: 1)))
            }
            camera = .rect(bounds.insetBy(dx: -bounds.size.width * 0.18, dy: -bounds.size.height * 0.18))
        } catch {
            if !Task.isCancelled { routeProblem = error.localizedDescription }
        }
        if !Task.isCancelled {
            routing = false
            request = nil
        }
    }
}
