import MapKit
import SwiftUI
import CoreLocation
import UIKit

// Keep the PWA palette in sRGB. UIKit resolves these colors again on an appearance change.
enum WanderTheme {
    static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat(value >> 16) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in rgb(traits.userInterfaceStyle == .dark ? dark : light) })
    }

    private static let nightRGB: UInt32 = 0x101921
    private static let paperRGB: UInt32 = 0xfffdf5
    private static let goldRGB: UInt32 = 0xffc327
    static let night = Color(uiColor: rgb(nightRGB))
    static let paper = Color(uiColor: rgb(paperRGB))
    static let gold = Color(uiColor: rgb(goldRGB))
    static let background = adaptive(light: paperRGB, dark: nightRGB)
    static let bar = adaptive(light: 0xffffff, dark: 0x101c25)
    static let surface = adaptive(light: 0xffffff, dark: 0x192b36)
    static let control = adaptive(light: 0xf1eddf, dark: 0x253947)
    static let panel = adaptive(light: 0xfff7df, dark: 0x14232d)
    static let accent = adaptive(light: 0x734e00, dark: goldRGB)
    static let text = adaptive(light: nightRGB, dark: paperRGB)
    static let secondaryText = adaptive(light: 0x405560, dark: 0xc9d6dd)
    static let mutedText = adaptive(light: 0x52616a, dark: 0xa6b9c3)
    static let border = adaptive(light: 0xc3cdd0, dark: 0x415965)
    static let success = adaptive(light: 0x14633e, dark: 0x72dfa4)
    static let warning = adaptive(light: 0x8b4700, dark: 0xffb56b)
    static let error = adaptive(light: 0xad2431, dark: 0xff8686)

    // Map symbols keep their identity on both Apple Maps and light offline tiles.
    static let routeOutline = Color(uiColor: rgb(0x172734))
    static let track = Color(uiColor: rgb(0xee4163))
    static let waypoint = Color(uiColor: rgb(0x193849))
    static let position = Color(uiColor: rgb(0x1676eb))
    static let mapStart = Color(uiColor: rgb(0x168c64))
    static let mapGoal = Color(uiColor: rgb(0xb42a50))
    static let overview = Color(uiColor: rgb(0x8a59bc))
    static let place = Color(uiColor: rgb(0x5c6670))
    static let collected = Color(uiColor: rgb(0x168458))
    static let check = Color(uiColor: rgb(0x08658c))
    static let osm = Color(uiColor: rgb(0x0b76a7))
}

extension View {
    func wanderScreen() -> some View {
        foregroundStyle(WanderTheme.text)
            .background(WanderTheme.background)
            .toolbarBackground(WanderTheme.bar, for: .navigationBar, .tabBar)
            .toolbarBackground(.visible, for: .navigationBar, .tabBar)
    }

    func wanderList() -> some View {
        scrollContentBackground(.hidden).wanderScreen()
    }

    func wanderRow() -> some View {
        listRowBackground(WanderTheme.surface).listRowSeparatorTint(WanderTheme.border)
    }

    func wanderPanel() -> some View {
        background(WanderTheme.panel)
            .overlay(alignment: .top) { WanderTheme.gold.frame(height: 2).allowsHitTesting(false) }
    }

    func wanderPrimaryButton() -> some View {
        buttonStyle(.borderedProminent).tint(WanderTheme.gold).foregroundStyle(WanderTheme.night)
    }
}

@main
@MainActor
struct WanderNaviApp: App {
    @StateObject private var server: WanderServer
    @StateObject private var recorder: Recorder
    @StateObject private var live: LiveSharing
    @StateObject private var offline = OfflineStore()

    init() {
        let segments = UISegmentedControl.appearance()
        segments.backgroundColor = UIColor(WanderTheme.control)
        segments.selectedSegmentTintColor = UIColor(WanderTheme.gold)
        segments.setTitleTextAttributes([.foregroundColor: UIColor(WanderTheme.text)], for: .normal)
        segments.setTitleTextAttributes([.foregroundColor: UIColor(WanderTheme.night)], for: .selected)
        let api = WanderServer()
        let gps = Recorder(server: api)
        _server = StateObject(wrappedValue: api)
        _recorder = StateObject(wrappedValue: gps)
        _live = StateObject(wrappedValue: LiveSharing(recorder: gps, server: api))
    }

    var body: some Scene {
        WindowGroup {
            Home()
                .environmentObject(server)
                .environmentObject(recorder)
                .environmentObject(live)
                .environmentObject(offline)
                .tint(WanderTheme.accent)
        }
    }
}

extension Tour {
    var hasNavigableRoute: Bool { lines.contains { $0.count > 1 } }
}

enum Units {
    static func gap(_ meters: Double) -> String {
        meters < 1000 ? "\(Int(meters.rounded())) m" : km(meters)
    }

    static func km(_ meters: Double) -> String {
        (meters / 1000).formatted(.number.precision(.fractionLength(2))) + " km"
    }

    static func time(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

struct Metrics: View {
    let distance: Double
    let seconds: Double
    let ascent: Double

    var body: some View {
        HStack {
            value(Units.km(distance), "Strecke")
            Spacer()
            value(Units.time(seconds), "Dauer")
            Spacer()
            value("\(Int(ascent.rounded())) m", "Aufstieg")
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }

    private func value(_ number: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(WanderTheme.secondaryText)
            Text(number).font(.headline)
        }.accessibilityElement(children: .combine)
    }
}

struct Home: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var live: LiveSharing
    @Environment(\.scenePhase) private var phase
    @State private var connection = false

    var body: some View {
        Dashboard(connection: $connection)
            .id(server.scope ?? "local")
            .sheet(isPresented: $connection) {
                NavigationStack {
                    ServerSettings(server: server)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { connection = false } } }
                }
            }
            .sheet(item: $recorder.finished) { item in RecordingFinish(summary: item, navigation: recorder.finishedNavigation) }
            .task(id: [server.scope, server.signedIn ? "in" : nil, phase == .active ? "active" : nil]) {
                if phase == .active { await recorder.retryPending(using: server) }
            }
            .alert("WanderNavi", isPresented: .init(get: {
                recorder.message != nil || offline.message != nil || live.warning != nil
            }, set: { showing in
                if !showing { recorder.message = nil; offline.message = nil; live.warning = nil }
            })) { Button("OK") {} } message: {
                Text([recorder.message, offline.message, live.warning].compactMap { $0 }.joined(separator: "\n"))
            }
    }
}

struct Dashboard: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var offline: OfflineStore
    @EnvironmentObject private var live: LiveSharing
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var vertical
    @StateObject private var model = Explorer()
    @Binding var connection: Bool
    @State private var closing = false
    @State private var destination: SectionTab?
    @State private var stop = false
    @State private var course = Course([])
    @State private var along: Double?
    @State private var offCourse = false
    @State private var deviation: Course.Match?
    @AppStorage("courseSession") private var session = ""
    @AppStorage("courseDistance") private var distance = 0.0

    private var navigation: Bool { recorder.current != nil && model.active?.hasNavigableRoute == true }

    private var startRoute: Tour? {
        if let selected = model.selected { return selected.isDetail ? selected : nil }
        return model.active
    }

    private var courseSession: String {
        guard let id = recorder.current?.id, let scope = server.scope, let tour = model.active else { return "" }
        return "\(scope)/\(tour.id)/\(tour.revision)/\(id)"
    }

    private var local: [OfflinePackage] {
        offline.scope == server.scope ? offline.packages : []
    }

    private var tiles: MKTileOverlay? {
        guard let route = model.active, offline.scope == server.scope else { return nil }
        return offline.overlay(for: route)
    }

    private var base: MapBase {
        if !model.online && tiles != nil { return .topo }
        if model.settings.base == .topo && tiles == nil { return .apple }
        return model.settings.base
    }

    private var visible: Bool { model.planner == nil && phase == .active }
    private var liveGroups: [WanderGroup] {
        let map = model.sheet == nil && model.settings.group && model.planner == nil
        guard phase == .active, !connection, model.online, server.signedIn, map || model.sheet == .group else { return [] }
        return server.groups
    }

    private var allTours: [Tour] {
        if server.tours.isEmpty { return local.map(\.tour) }
        if model.online { return server.tours }
        let saved = local.map(\.tour)
        let ids = Set(saved.map(\.id))
        return saved + server.tours.filter { !ids.contains($0.id) }
    }

    private var mapTours: [Tour] {
        let year = Calendar.current.component(.year, from: Date())
        return allTours.filter { model.settings.matches($0, currentYear: year) }
    }

    var body: some View {
        layout
            .sheet(item: $model.sheet) { sheet in
                if sheet == .photos {
                    PhotoViewer(paths: model.preview.paths, index: model.preview.index, album: previewAlbum,
                                scope: server.scope, onChange: updatePhotos)
                }
                else {
                    NavigationStack {
                        sheetContents(sheet)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Fertig") { model.sheet = nil }
                                }
                            }
                    }
                }
            }
            .onChange(of: closing) { _,pending in
                if !pending { destination = nil }
            }
            .confirmationDialog("Als private Kopie planen?", isPresented: .init(
                get: { model.copyRequest != nil }, set: { if !$0 { model.copyRequest = nil } }),
                titleVisibility: .visible, presenting: model.copyRequest) { request in
                Button("Kopie im Planer öffnen") { model.planner = request }
            } message: { _ in Text("Für die ursprüngliche Tour hast du Leserechte.") }
            .alert("Als aktive Route übernehmen?", isPresented: .init(
                get: { model.changeTo != nil }, set: { if !$0 { model.changeTo = nil } }),
                presenting: model.changeTo) { tour in
                Button("Übernehmen") { model.activate(tour); model.level = 0; model.frame(tour) }
                Button("Bisherige Route behalten", role: .cancel) {
                    if let active = model.active { model.frame(active) }
                }
            } message: { tour in
                Text("Die Aufzeichnung läuft weiter. Die Navigation wechselt zu „\(tour.name)“. Die bisherige GPX-Spur bleibt erhalten.")
            }
            .alert("WanderNavi", isPresented: .init(get: { model.message != nil },
                    set: { if !$0 { model.message = nil } })) {
                Button("OK") {}
            } message: { Text(model.message ?? "") }
    }

    private var layout: some View {
        VStack(spacing: 0) {
            if let request = model.planner {
                PlannerView(request: request, closing: $closing, onSaved: saved, onClose: closePlanner).id(request.id)
            } else {
                header
                explorer
            }
            if let recording = recorder.current { recorderBar(recording) }
            footer
        }
        .wanderScreen()
        .task {
            model.restore(scope: server.scope)
            await offline.select(scope: server.scope)
            guard !Task.isCancelled else { return }
            await model.refresh(server)
            guard !Task.isCancelled else { return }
            await model.restoreRoute(offline, server: server)
        }
        .onChange(of: model.online) { _,online in
            if online { Task { await model.refresh(server) } }
            else { live.stop() }
        }
        .onChange(of: connection) { _,showing in
            if !showing { Task { await model.refresh(server) } }
        }
        .onChange(of: server.signedIn) { was, now in
            if was && !now {
                model.planner = nil
                closing = false
                model.places = []
                model.clear()
                model.images = [:]
                model.sheet = nil
                if !local.contains(where: { $0.id == model.active?.id }) { model.activate(nil) }
            }
        }
        .onChange(of: model.settings) { _,_ in model.saveSettings() }
        .onChange(of: model.active.map { "\($0.id)/\($0.revision)" }) { _,_ in configureCourse() }
        .onChange(of: recorder.location) { _,fix in locate(fix) }
        .onChange(of: recorder.isRecording) { _,running in
            if running && model.active?.hasNavigableRoute == true {
                model.fix = nil
                model.following = true
                model.window.zoom = max(15, model.window.zoom)
                locate(recorder.location)
            } else if !running {
                model.following = false
                deviation = nil
                offCourse = false
            }
        }
        .task(id: recorder.location?.timestamp) {
            guard let stamp = recorder.location?.timestamp else { return }
            do { try await Task.sleep(for: .seconds(max(0, 30 + stamp.timeIntervalSinceNow))) }
            catch { return }
            guard stamp == recorder.location?.timestamp else { return }
            deviation = nil
            offCourse = false
        }
        .onChange(of: recorder.current?.id) { _,id in
            if id == nil { session = ""; model.following = false; along = nil; offCourse = false; deviation = nil }
            else { configureCourse() }
        }
        .task(id: "\(model.refreshID)-\(model.online)-\(model.settings.photos)") {
            await model.loadPhotos(server)
        }
        .task(id: "\(model.refreshID)-\(visible)-\(model.osmQuery)") {
            if visible { await model.loadOSM(server) }
        }
        .task(id: liveGroups) { await live.watch(liveGroups) }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Menu {
                Button("GPX-Aufzeichnungen", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { model.sheet = .archive }
                Button("Offline-Karten", systemImage: "arrow.down.circle") { model.sheet = .offline }
                if server.signedIn {
                    Button("Gruppen", systemImage: "person.3") { model.sheet = .groups }.disabled(!model.online)
                }
                Button("Live-Gruppe", systemImage: "person.2") { model.sheet = .group }
                if let tour = model.active {
                    Button("Aktive Route anzeigen", systemImage: "map") { open(tour) }
                    Button("Live-Route bearbeiten", systemImage: "pencil") { edit(tour) }
                }
                Divider()
                Button("Aktualisieren", systemImage: "arrow.clockwise") { Task { await model.refresh(server) } }
                Button("Server und Anmeldung", systemImage: "person.crop.circle") { connection = true }
                Button("Hilfe", systemImage: "questionmark.circle") { model.sheet = .help }
            } label: { Image(systemName: "line.3.horizontal").frame(width: 44, height: 44) }
            .accessibilityLabel("Menü")
            if server.origin == nil || (!server.signedIn && server.session?.publicRead == false) {
                Button("Anmelden") { connection = true }.font(.headline)
            } else if navigation {
                Label(recorder.isRecording ? "Live-Navigation" : "Pausiert", systemImage: "location.north.fill")
                    .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(WanderTheme.accent)
            } else {
                Text("WanderNavi").font(.headline).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer()
            Button { model.sheet = .search } label: { Image(systemName: "magnifyingglass").frame(width: 42, height: 44) }
                .accessibilityLabel("Ort suchen")
            Button { model.settings.photos.toggle() } label: {
                Image(systemName: model.settings.photos ? "photo.fill" : "photo").frame(width: 42, height: 44)
            }.accessibilityLabel(model.settings.photos ? "Fotos ausblenden" : "Fotos anzeigen")
            Button { model.sheet = .layers } label: {
                Image(systemName: "square.3.layers.3d").frame(width: 44, height: 44)
            }.accessibilityLabel("Karten und Ebenen")
        }.background(WanderTheme.bar)
    }

    private var explorer: some View {
        GeometryReader { proxy in
            let tours = mapTours
            let places = model.matchingPlaces
            let height = max(0, proxy.size.height)
            let detent: CGFloat = model.level == 0 ? 44.0 : height * (model.level == 1 ? 0.44 : 0.88)
            VStack(spacing: 0) {
                map(tours: tours, places: places)
                if base == .topo || base == .open {
                    Group {
                        if base == .topo {
                            Link("OpenTopoMap (CC BY-SA) · © OpenStreetMap, SRTM", destination: URL(string: "https://opentopomap.org/about")!)
                        } else {
                            Link("OpenFreeMap · OpenMapTiles · © OpenStreetMap", destination: URL(string: "https://openfreemap.org/")!)
                        }
                    }
                    .font(.caption2)
                    .tint(WanderTheme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    .background(WanderTheme.bar)
                }
                ResultsDrawer(model: model, connect: { connection = true }, allTours: allTours,
                              tours: model.settings.tourArea ? tours.filter { model.window.contains($0) } : tours,
                              places: model.settings.placeArea ? places.filter { model.window.contains(lat: $0.lat, lon: $0.lon) } : places,
                              progress: along, open: open, navigate: start, plan: plan)
                    .frame(height: min(height, max(44, detent)), alignment: .top)
                    .clipped()
                    .background(WanderTheme.surface)
                    .shadow(color: .black.opacity(0.12), radius: 5, y: -2)
            }
        }
    }

    private func map(tours: [Tour], places: [MapPlace]) -> some View {
        let position = recorder.location ?? model.fix
        let content = MapContentState(settings: model.settings, tours: tours, places: places, nearby: model.nearby,
                                      photos: model.photos(tours, places),
                                      people: model.settings.group && !liveGroups.isEmpty ? live.people : [], active: model.active,
                                      recording: recorder.current, position: position,
                                      compass: visible && model.sheet == nil && !connection,
                                      deviation: deviation, pin: model.pin)
        return ExplorerMap(base: base, tiles: base == .topo ? tiles : nil, window: model.window, move: model.move,
                           content: content, changed: model.changed, picked: pick) {
            model.settings.base = .apple
            model.message = "OpenFreeMap konnte nicht geladen werden. Apple Karten ist jetzt aktiv."
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 6) {
                if let deviation, let fix = recorder.location, navigation {
                    Button { revealGap(deviation, from: fix) } label: {
                        Label("\(Units.gap(deviation.offset)) Luftlinie zur Route", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.caption.bold()).lineLimit(2)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .foregroundStyle(WanderTheme.night).background(WanderTheme.gold, in: Capsule())
                            .shadow(color: .black.opacity(0.15), radius: 3)
                    }.accessibilityHint("Standort und nächsten Routenpunkt zusammen anzeigen")
                }
                if !model.online { badge(tiles != nil ? "Offline · Topokarte" : "Offline · keine Topokarte") }
                else if let hint = model.hint ?? model.layerHint { badge(hint) }
                if let route = model.active, recorder.current == nil {
                    Button { open(route) } label: { badge("↗ " + route.name) }
                }
            }.padding(.leading, 10).padding(.trailing, 65).padding(.top, 12)
        }
        .overlay(alignment: .trailing) {
            if model.level < 2 {
                VStack(spacing: 0) {
                    if model.level == 0 && vertical != .compact {
                        Button("Vergrößern", systemImage: "plus") { model.zoom(1) }.frame(width: 44, height: 44)
                        Button("Verkleinern", systemImage: "minus") { model.zoom(-1) }.frame(width: 44, height: 44)
                    }
                    Button("Übersicht", systemImage: "arrow.up.left.and.arrow.down.right") {
                        model.following = false
                        model.level = 0
                        if let route = model.active { model.frame(route) }
                        else {
                            model.window.fit(tours.flatMap(\.overview) + [places.map { RoutePoint(latitude: $0.lat, longitude: $0.lon) }])
                            model.move += 1
                        }
                    }.frame(width: 44, height: 44)
                    Button("Standort", systemImage: model.following ? "location.fill" : "location") {
                        model.locate(recorder.location, recording: recorder.isRecording)
                    }.frame(width: 44, height: 44)
                }.labelStyle(.iconOnly).font(.title3).background(WanderTheme.surface, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 4).padding(.trailing, 10)
            }
        }.clipped()
    }

    private func revealGap(_ gap: Course.Match, from fix: CLLocation) {
        model.level = 0
        model.following = false
        model.settings.route = true
        let start = RoutePoint(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
        model.window.fitDeviation(from: start, to: gap.nearest)
        model.move += 1
    }

    private func badge(_ title: String) -> some View {
        Text(title).font(.caption.bold()).lineLimit(2).padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(WanderTheme.paper).background(WanderTheme.night.opacity(0.88), in: Capsule())
    }

    private var footer: some View {
        HStack(spacing: 4) {
            tab(.tours, "mountain.2.fill")
            tab(.places, "mappin.and.ellipse")
            Button {
                if model.planner == nil { plan(PlannerRequest(bounds: model.window.bounds)) }
                else { destination = nil; closing = true }
            } label: {
                Label(model.planner == nil ? "Planer" : "Schließen", systemImage: model.planner == nil ? "pencil.and.outline" : "xmark")
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            if recorder.current == nil && model.planner == nil {
                let liveRoute = startRoute?.hasNavigableRoute == true
                Button { start(startRoute) } label: {
                    Image(systemName: liveRoute ? "location.north.fill" : "record.circle.fill")
                        .font(.title2).foregroundStyle(WanderTheme.night)
                        .frame(width: 46, height: 46).background(WanderTheme.gold, in: Circle())
                }
                .accessibilityLabel(liveRoute ? "Live navigieren" : "GPX-Aufzeichnung starten")
                .disabled(model.loading != nil || model.selected?.isDetail == false)
            }
        }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.65)
            .padding(.horizontal, 8).padding(.vertical, 5).background(WanderTheme.bar)
    }

    private func tab(_ item: SectionTab, _ symbol: String) -> some View {
        let active = model.planner == nil && model.tab == item && model.level > 0
        return Button {
            if model.planner != nil { destination = item; closing = true }
            else { browse(item, collapse: active && model.place == nil && model.selected == nil && model.pin == nil) }
        } label: {
            Label(item.rawValue, systemImage: symbol)
                .foregroundStyle(active ? WanderTheme.night : WanderTheme.accent)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(active ? WanderTheme.gold : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func browse(_ item: SectionTab, collapse: Bool = false) {
        model.clear()
        model.tab = item
        if item == .places { model.settings.places = true } else { model.settings.tours = true }
        model.level = collapse ? 0 : 1
    }


    @ViewBuilder private func sheetContents(_ sheet: MapSheet) -> some View {
        switch sheet {
        case .help: HelpView()
        case .archive: ArchiveView()
        case .group: GroupView(model: model)
        case .groups: GroupDirectory { await model.refresh(server) }
        case .search: AddressSearch(model: model)
        case .layers: Layers(model: model, ready: tiles != nil)
        case .offline:
            List {
                if local.isEmpty { Text("Öffne eine Tour und wähle „Offline sichern“.").wanderRow() }
                ForEach(local) { package in
                    Section {
                        Button {
                            model.sheet = nil
                            open(package.tour)
                        } label: { TourRow(tour: package.tour, offlineOnly: !model.online) }
                        PackageControls(tour: package.tour)
                    }.wanderRow()
                }
            }.wanderList().navigationTitle("Offline-Karten")
        case .gallery:
            if let tour = model.selected {
                PhotoGallery(tour: tour, waypointID: model.waypoint?.id, onChange: updatePhotos)
            } else if let place = model.place {
                PhotoGallery(place: place, onChange: updatePhotos)
            }
        case .photos: EmptyView()
        }
    }

    // Only offer edits when the whole preview belongs to a known album.
    // A group of nearby map photos can span unrelated galleries.
    private var previewAlbum: PhotoAlbum? {
        let paths = model.preview.paths
        guard !paths.isEmpty else { return nil }
        if let tour = model.selected {
            let target = model.waypoint.map { PhotoTarget.waypoint(tour: tour.id, id: $0.id) } ?? .tour(tour.id)
            if let album = PhotoAlbum.albums(for: tour).first(where: { $0.id == target }),
               Set(paths) == Set(album.paths) { return album }
        } else if let place = model.place, Set(paths) == Set(place.photos) {
            return .place(id: place.id, name: place.name, visibility: place.visibility, editable: place.editable,
                          latitude: place.lat, longitude: place.lon, photos: place.photos, photoInfo: place.photoInfo)
        }
        return nil
    }

    private func updatePhotos(_ target: PhotoTarget, _ data: Data, _ movedPhotoID: Int?) throws {
        guard let scope = server.scope else { throw WanderError.authentication }
        switch target {
        case .place(let id):
            let place = try JSONDecoder().decode(MapPlace.self, from: data)
            guard place.id == id else { throw WanderError.invalidResponse }
            model.update(place)
        case .tour(let id), .visit(let id, _), .waypoint(let id, _):
            let tour = try JSONDecoder().decode(Tour.self, from: data)
            guard tour.id == id, tour.isDetail else { throw WanderError.invalidResponse }
            server.applyPhotoUpdate(tour)
            if model.selected?.id == id {
                model.selected = tour
                if let stop = model.waypoint { model.waypoint = tour.waypoints.first { $0.id == stop.id } }
            }
            if model.active?.id == id && model.active?.revision == tour.revision { model.active = tour }
            Task {
                guard server.scope == scope else { return }
                await offline.refreshThumbnail(for: tour, server: server)
            }
        }
        model.refreshID += 1
        if let movedPhotoID {
            Task {
                guard server.scope == scope else { return }
                await model.reloadPhotoLocations(movedPhotoID, server: server)
            }
        }
    }

    private func pick(_ target: MapPick) {
        switch target {
        case .tour(let id):
            if let route = model.active, route.id == id { open(route) }
            else if let tour = allTours.first(where: { $0.id == id }) { open(tour) }
        case .place(let id):
            if let item = model.places.first(where: { $0.id == id }) { model.show(item) }
        case .location(let item): model.show(item)
        case .photos(let paths): model.showPhotos(paths)
        case .waypoint(let id):
            guard let route = model.active, let stop = route.waypoints.first(where: { $0.id == id }) else { return }
            model.clear()
            model.selected = route
            model.waypoint = stop
            model.tab = .tours
            model.level = 1
        }
    }

    private func open(_ tour: Tour) {
        Task { await model.show(tour, server: server, offline: offline, recording: recorder.current != nil) }
    }

    private func plan(_ request: PlannerRequest) {
        guard model.online else { model.message = "Zum Planen brauchst du eine Internetverbindung."; return }
        guard server.signedIn else { connection = true; return }
        destination = nil
        closing = false
        if request.copy { model.copyRequest = request }
        else { model.planner = request }
    }

    private func edit(_ route: Tour) {
        plan(PlannerRequest(tourID: route.id, copy: !route.editable))
    }

    private func closePlanner() {
        closing = false
        model.planner = nil
        if let destination { browse(destination) }
        destination = nil
    }

    private func saved(_ id: Int) {
        destination = nil
        closePlanner()
        Task {
            await model.refresh(server)
            do {
                let tour = try await server.detail(id)
                await model.show(tour, server: server, offline: offline, recording: recorder.current != nil, saved: true)
            } catch { model.message = "Tour gespeichert. Beim erneuten Laden ist ein Fehler aufgetreten. " + error.localizedDescription }
        }
    }

    private func start(_ route: Tour?) {
        model.level = 0
        if let route { model.activate(route) }
        model.settings.track = true
        recorder.start(tour: route, scope: server.scope)
    }

    private func recorderBar(_ recording: Recording) -> some View {
        VStack(spacing: 5) {
            if recorder.routing {
                Text("Valhalla berechnet die Lücke …").font(.caption)
            } else if recording.interrupted == true {
                Text(recorder.isRecording ? "Warte auf den ersten neuen Standort …" : "Mit „Weiter“ wird die Lücke geschätzt.").font(.caption)
            } else if let estimate = recording.gapDescription {
                Text(estimate).font(.caption).foregroundStyle(WanderTheme.warning)
            }
            if model.planner == nil, vertical != .compact, let route = model.active, route.hasNavigableRoute {
                HStack {
                    Button(route.name) { open(route) }.font(.subheadline.bold()).lineLimit(1)
                    Spacer()
                    Button("Live-Route bearbeiten", systemImage: "pencil") { edit(route) }.font(.caption)
                }
                if course.length > 0 {
                    ProgressView(value: min(1, (along ?? 0) / course.length))
                    HStack {
                        if offCourse { Text("Abseits der Route").foregroundStyle(WanderTheme.warning) }
                        else {
                            Text("\(Units.km(course.length - (along ?? 0))) übrig")
                            if let next = course.next(after: along ?? 0) {
                                Text("· \(next.1) in \(Units.km(next.0 - (along ?? 0)))").lineLimit(1)
                            }
                        }
                        Spacer()
                        if course.duration > 0 {
                            let remain = course.remaining(at: along ?? 0)
                            Text(Units.time(remain))
                            if recorder.isRecording, !offCourse, let fix = recorder.location,
                               Course.acceptsFix(accuracy: fix.horizontalAccuracy, age: fix.timestamp.timeIntervalSinceNow) {
                                Text("· " + Date().addingTimeInterval(remain).formatted(date: .omitted, time: .shortened))
                            }
                        }
                    }.font(.caption2).foregroundStyle(WanderTheme.secondaryText)
                }
            }
            HStack(spacing: 12) {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Units.time(recording.duration(at: tick.date))) · \(Units.km(recording.totalDistance)) · ↗ \(Int(recording.ascent)) m")
                            .font(.subheadline.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                        HStack {
                            if !recorder.isRecording { Text("Pausiert").foregroundStyle(WanderTheme.warning) }
                            else if let fix = recorder.location, tick.date.timeIntervalSince(fix.timestamp) < 30 {
                                Text("GPS ±\(Int(fix.horizontalAccuracy)) m").foregroundStyle(WanderTheme.success)
                            } else { Text("Warte auf GPS …") }
                            if let group = live.audience { Button("Teilen beenden · \(group.name)") { live.stop() } }
                            else { Button("Live teilen") { model.sheet = .group } }
                        }.font(.caption2).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Button(recorder.isRecording ? "Pause" : "Weiter",
                       systemImage: recorder.isRecording ? "pause.fill" : "play.fill") {
                    if recorder.isRecording { recorder.pause() } else { recorder.resume() }
                }.frame(width: 44, height: 44).background(WanderTheme.control, in: Circle())
                Button(navigation ? "Live-Navigation beenden" : "Aufzeichnung beenden", systemImage: "stop.fill") { stop = true }
                    .foregroundStyle(WanderTheme.error).frame(width: 44, height: 44)
                    .background(WanderTheme.control, in: Circle())
                    .confirmationDialog(navigation ? "Live-Navigation beenden?" : "Aufzeichnung beenden?",
                                        isPresented: $stop, titleVisibility: .visible) {
                        Button("Beenden") { recorder.finish(navigation: navigation) }
                    } message: { Text("Die Live-Freigabe endet. Danach kannst du die GPX zuordnen, unzugeordnet speichern oder verwerfen.") }
            }.labelStyle(.iconOnly)
        }.disabled(recorder.closing).padding(.horizontal, 12).padding(.vertical, 6).wanderPanel()
    }

    private func configureCourse() {
        if let tour = model.active {
            course = Course(tour.lines, durations: tour.segmentDurations, total: tour.duration, stops: tour.waypoints)
        } else { course = Course([]) }
        along = !session.isEmpty && session == courseSession ? distance : nil
        offCourse = false
        locate(recorder.location)
    }

    private func locate(_ fix: CLLocation?) {
        deviation = nil
        offCourse = false
        guard let fix, recorder.isRecording,
              Course.acceptsFix(accuracy: fix.horizontalAccuracy, age: fix.timestamp.timeIntervalSinceNow) else { return }
        if model.following && model.planner == nil {
            model.center(fix.coordinate.latitude, fix.coordinate.longitude, zoom: model.window.zoom)
        }
        guard let match = course.project(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude, previous: along) else { return }
        offCourse = match.isOffCourse(accuracy: fix.horizontalAccuracy)
        if match.showsDeviation(accuracy: fix.horizontalAccuracy) { deviation = match }
        if !offCourse {
            along = match.distance
            if !courseSession.isEmpty && (session != courseSession || abs(distance - match.distance) > 5) {
                session = courseSession
                distance = match.distance
            }
        }
    }
}
