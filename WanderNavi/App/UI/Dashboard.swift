import MapKit
import SwiftUI
import CoreLocation
import UIKit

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
                    PhotoViewer(paths: model.preview.paths, index: model.preview.index, album: model.previewAlbum,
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
            if let recording = recorder.current {
                RecordingBar(model: model, recording: recording, course: course, along: along,
                             offCourse: offCourse, navigation: navigation, open: open, edit: edit)
            }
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
            if online {
                Task {
                    await model.refresh(server)
                    await recorder.retryPending(using: server)
                }
            } else { live.stop() }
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

    private func updatePhotos(_ target: PhotoTarget, _ data: Data, _ movedPhotoID: Int?) throws {
        try model.updatePhotos(target, data, movedPhotoID, server: server, offline: offline)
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
