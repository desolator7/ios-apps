import MapKit
import SwiftUI

typealias PhotoUpdate = (PhotoTarget, Data, _ movedPhotoID: Int?) throws -> Void

private enum PhotoPanel: Hashable {
    case links, destination, location
}

private enum PhotoChange {
    case cover
    case attach(PhotoAlbum)
    case location(RoutePoint?)
    case remove(link: Int, last: Bool, changed: Bool)
}

struct PhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var server: WanderServer
    let paths: [String]
    let album: PhotoAlbum?
    let onChange: PhotoUpdate?
    @State private var scope: String?
    @State private var index: Int
    @State private var panel: PhotoPanel?
    @State private var change: PhotoChange?
    @State private var busy = false
    @State private var error: String?

    init(paths: [String], index: Int = 0, album: PhotoAlbum? = nil, scope: String? = nil,
         onChange: PhotoUpdate? = nil) {
        self.paths = paths
        self.album = album
        self.onChange = onChange
        _scope = State(initialValue: scope)
        _index = State(initialValue: paths.indices.contains(index) ? index : 0)
    }

    private var photo: PhotoInfo? {
        guard paths.indices.contains(index), let info = album?.photoInfo[paths[index]],
              info.url == paths[index] else { return nil }
        return info
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(paths.indices, id: \.self) { i in
                    // Keep the tagged page stable while loading only the current photo and its neighbors.
                    Color.clear.overlay {
                        if abs(index - i) <= 1 {
                            PhotoThumbnail(path: paths[i], size: 1800)
                        }
                    }.tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .disabled(busy)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let album, let photo, scope == server.scope {
                    controls(album, photo)
                }
            }
            .navigationTitle("\(index + 1) von \(paths.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() }.disabled(busy) }
            .navigationDestination(item: $panel) { item in
                if let photo, let album, let scope, server.signedIn && server.scope == scope {
                    editor(item, album, photo, scope)
                        .disabled(busy)
                        .navigationBarBackButtonHidden(busy)
                }
            }
            .wanderScreen()
        }
        .interactiveDismissDisabled(busy)
        .onChange(of: server.scope) { _,_ in dismiss() }
        .onChange(of: server.signedIn) { was, now in if was && !now { dismiss() } }
        .alert("Foto ändern?", isPresented: .init(get: { change != nil }, set: { if !$0 { change = nil } }),
               presenting: change) { action in
            Button("Abbrechen", role: .cancel) {}
            switch action {
            case .remove:
                Button("Entfernen", role: .destructive) { save(action) }
            case .location(nil):
                Button("Aufnahmeort entfernen", role: .destructive) { save(action) }
            case .location:
                Button("Speichern") { save(action) }
            case .attach:
                Button("Foto zuordnen") { save(action) }
            case .cover: EmptyView()
            }
        } message: { action in
            Text(confirmation(action))
        }
        .alert("Fotos", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
        .overlay { if busy { ProgressView("Bitte warten …").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
    }

    @ViewBuilder private func controls(_ album: PhotoAlbum, _ photo: PhotoInfo) -> some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    if let date = Tour.instant(photo.takenAt) {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    } else { Text("Aufnahmezeit unbekannt") }
                    Text(photo.positionLabel).foregroundStyle(WanderTheme.secondaryText)
                }.font(.caption)
                Spacer()
                if server.signedIn && onChange != nil {
                    Menu {
                        if album.canAttach(photo) {
                            Button("Auch zuordnen", systemImage: "plus") { panel = .destination }
                        }
                        Button("Zuordnungen anzeigen", systemImage: "link") { panel = .links }
                        if album.canEditPosition(photo) {
                            Button("Aufnahmeort bearbeiten", systemImage: "mappin") { panel = .location }
                        }
                        if album.canRemove(photo) {
                            Divider()
                            Button("Aus dieser Galerie entfernen", systemImage: "trash", role: .destructive) {
                                prepareRemoval(photo)
                            }
                        }
                    } label: {
                        Label("Fotoaktionen", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly).font(.title2).frame(width: 44, height: 44)
                    }
                }
            }
            if server.signedIn, onChange != nil, album.canUseAsCover(photo) {
                let current = album.thumbnailPhoto == photo.id
                Button(current ? "Nur Karte verwenden" : "Als Vorschaubild verwenden",
                       systemImage: current ? "map" : "star") { save(.cover) }
                    .wanderPrimaryButton()
            }
        }
        .disabled(busy)
        .padding(.horizontal).padding(.vertical, 8).wanderPanel()
    }

    @ViewBuilder private func editor(_ item: PhotoPanel, _ album: PhotoAlbum, _ photo: PhotoInfo,
                                     _ scope: String) -> some View {
        switch item {
        case .links:
            PhotoLinksView(photo: photo, scope: scope)
        case .destination:
            PhotoDestinationView(photo: photo, scope: scope) { change = .attach($0) }
        case .location:
            PhotoPositionEditor(photo: photo, album: album) { change = .location($0) }
        }
    }

    private func confirmation(_ action: PhotoChange) -> String {
        switch action {
        case .attach(let target):
            var text = "\(target.title) · \(target.access)\nAlle mit Zugriff sehen das Bild und vorhandene Aufnahmeorte."
            if case .visit = target.id { text += " Das Foto erscheint auch in der Tour." }
            return text
        case .location:
            return "Die Änderung gilt für alle Galerien mit diesem Foto. Ohne genauen Aufnahmeort kann ein verknüpfter Ort oder Wegpunkt als Markierung sichtbar bleiben."
        case .remove(_, let last, let changed):
            var text = changed ? "Die Zuordnungen haben sich geändert.\n" : ""
            text += "Foto aus „\(album?.title ?? "")“ entfernen?"
            if last { text += "\nDas ist die letzte Zuordnung. WanderNavi löscht das Foto endgültig." }
            else if changed { text += "\nDas Foto bleibt in einer anderen Galerie erhalten." }
            if let photo, album?.thumbnailPhoto == photo.id { text += "\nDie Tourvorschau zeigt danach nur noch die Karte." }
            return text
        case .cover: return ""
        }
    }

    private func checkAccount() throws {
        try Task.checkCancellation()
        guard server.signedIn, let scope, server.scope == scope else { throw WanderError.authentication }
    }

    private func prepareRemoval(_ photo: PhotoInfo) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await confirmRemoval(photo, changed: false) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func confirmRemoval(_ photo: PhotoInfo, changed: Bool) async throws {
        try checkAccount()
        let links: PhotoAssignments = try await server.query(photo.assignmentsPath)
        try checkAccount()
        guard self.photo?.id == photo.id else { return }
        change = .remove(link: photo.id, last: links.last, changed: changed)
    }

    private func save(_ action: PhotoChange) {
        guard !busy, let album, let photo, let onChange else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try checkAccount()
                let target: PhotoAlbum
                if case .attach(let destination) = action { target = destination }
                else { target = album }
                // A saved album may predate a change to its audience, permissions or cover.
                let current = try await server.photoRequest(target.id.resource)
                try checkAccount()
                guard let latest = try target.editableSnapshot(from: current) else {
                    throw WanderError.message("Das Album oder seine Freigabe hat sich geändert. Öffne es erneut.")
                }
                let body: Data
                switch action {
                case .attach:
                    guard album.canAttach(photo), !latest.photoInfo.values.contains(where: { $0.photoID == photo.photoID }) else {
                        throw WanderError.message("Das Foto ist bereits zugeordnet oder nicht mehr verfügbar.")
                    }
                    body = try latest.id.attachment([photo])
                case .cover:
                    guard latest.thumbnailPhoto == album.thumbnailPhoto else {
                        throw WanderError.message("Die Tourvorschau hat sich geändert. Aktualisiere die Galerie.")
                    }
                    body = try latest.coverBody(photo)
                case .location(let point):
                    body = try latest.positionBody(photo, point: point)
                case .remove(let link, let last, _):
                    guard photo.id == link, latest.thumbnailPhoto == album.thumbnailPhoto else {
                        throw WanderError.message("Die Galerie hat sich geändert. Aktualisiere sie und prüfe sie erneut.")
                    }
                    body = try latest.deletionBody(photo, expectedLast: last)
                }
                try checkAccount()
                let response: Data
                do {
                    response = try await server.photoRequest(latest.id.endpoint, body: body)
                } catch WanderError.http(409, let message) {
                    guard case .remove = action else { throw WanderError.message(message) }
                    try await confirmRemoval(photo, changed: true)
                    return
                }
                try checkAccount()
                let moved: Int?
                if case .location = action { moved = photo.photoID } else { moved = nil }
                try onChange(latest.id, response, moved)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private extension PhotoInfo {
    var positionLabel: String {
        switch position?.source {
        case "gps": return "GPS-Aufnahmeort"
        case "manual": return "Manuell gesetzt"
        case "place": return "Am Ort"
        case "waypoint": return "Am Wegpunkt"
        default: return "Kein Aufnahmeort"
        }
    }
}

private struct PhotoLinksView: View {
    @EnvironmentObject private var server: WanderServer
    let photo: PhotoInfo
    let scope: String
    @State private var links: PhotoAssignments?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Text(error).foregroundStyle(WanderTheme.error).wanderRow()
            } else if let links {
                Section {
                    ForEach(links.items.indices, id: \.self) { i in
                        let item = links.items[i]
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.name).font(.headline)
                            let kind = ["tour": "Tour", "waypoint": "Wegpunkt", "visit": "Begehung", "place": "Ort"]
                            Text("\(kind[item.kind] ?? "Album") · \(PhotoAlbum.accessLabel(item.visibility))")
                                .font(.subheadline).foregroundStyle(WanderTheme.secondaryText)
                        }
                    }
                } footer: {
                    Text("Du siehst die Zuordnungen, auf die du Zugriff hast.")
                }.wanderRow()
            } else { ProgressView("Zuordnungen laden …").wanderRow() }
        }
        .wanderList()
        .navigationTitle("Zuordnungen")
        .task {
            guard server.scope == scope, server.signedIn else { return }
            do {
                let value: PhotoAssignments = try await server.query(photo.assignmentsPath)
                guard !Task.isCancelled, server.scope == scope else { return }
                links = value
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

private struct PhotoPositionEditor: View {
    let photo: PhotoInfo
    let album: PhotoAlbum
    let submit: (RoutePoint?) -> Void
    @State private var chosen: RoutePoint?
    @State private var camera: MapCameraPosition

    init(photo: PhotoInfo, album: PhotoAlbum, submit: @escaping (RoutePoint?) -> Void) {
        self.photo = photo
        self.album = album
        self.submit = submit
        let start = photo.position.map { RoutePoint(latitude: $0.lat, longitude: $0.lon) }
            ?? album.center ?? album.route.first?.first
        if let start {
            _camera = State(initialValue: .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude),
                latitudinalMeters: 900, longitudinalMeters: 900)))
        } else { _camera = State(initialValue: .automatic) }
    }

    private var point: RoutePoint? {
        chosen ?? photo.position.map { RoutePoint(latitude: $0.lat, longitude: $0.lon) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Tippe auf die Karte, um den Aufnahmeort festzulegen.")
                MapReader { proxy in
                    Map(position: $camera) {
                        ForEach(album.route.indices, id: \.self) { i in
                            if album.route[i].count > 1 {
                                MapPolyline(coordinates: album.route[i].map {
                                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                                }).stroke(WanderTheme.gold, lineWidth: 4)
                            }
                        }
                        if let point {
                            Marker(chosen == nil ? photo.positionLabel : "Neuer Aufnahmeort",
                                   coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
                                .tint(WanderTheme.mapGoal)
                        }
                    }
                    .onTapGesture(coordinateSpace: .local) { location in
                        guard let coordinate = proxy.convert(location, from: .local),
                              CLLocationCoordinate2DIsValid(coordinate) else { return }
                        chosen = RoutePoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
                    }
                }
                .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 10))
                if let point {
                    Text(String(format: "%.5f°, %.5f°", point.latitude, point.longitude))
                        .monospacedDigit().foregroundStyle(WanderTheme.secondaryText)
                }
                Button("Speichern") { if let chosen { submit(chosen) } }
                    .wanderPrimaryButton().disabled(chosen == nil)
                if photo.hasExactPosition {
                    Button("Aufnahmeort entfernen", role: .destructive) { submit(nil) }
                        .buttonStyle(.bordered).tint(WanderTheme.error)
                }
            }.padding()
        }
        .wanderScreen()
        .navigationTitle("Aufnahmeort")
        .navigationBarTitleDisplayMode(.inline)
    }
}
