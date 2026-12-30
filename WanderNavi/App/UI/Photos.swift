import SwiftUI
import UIKit
import CoreLocation
import PhotosUI
import Photos
import ImageIO
import UniformTypeIdentifiers

private let photoColumns = [GridItem(.adaptive(minimum: 100), spacing: 6)]

struct TourThumbnail: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    let tour: Tour
    var offlineOnly = false
    @State private var displayed: (request: ThumbnailRequest, image: UIImage)?

    var body: some View {
        let request = offline.thumbnailRequest(for: tour, server: server, offlineOnly: offlineOnly)
        WanderTheme.control.overlay {
            if let displayed, displayed.request == request {
                Image(uiImage: displayed.image).resizable().scaledToFit()
            } else if tour.overview.contains(where: { $0.count > 1 }) {
                TourOutline(lines: tour.overview)
                    .stroke(WanderTheme.accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            } else {
                Image(systemName: "mountain.2").font(.title2).foregroundStyle(WanderTheme.accent)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
        .task(id: request) {
            guard let request, displayed?.request != request else { return }
            displayed = nil
            // Avoid requests for rows that scroll straight off the screen.
            if !request.offline { try? await Task.sleep(for: .milliseconds(100)) }
            for attempt in 0...1 {
                do {
                    try Task.checkCancellation()
                    guard let bytes = try await offline.thumbnail(request, server: server),
                          !Task.isCancelled, let image = UIImage(data: bytes) else { return }
                    displayed = (request, image)
                    return
                } catch TourThumbnailCache.Failure.pending where attempt == 0 {
                    // The backend renders asynchronously and responds with Retry-After: 60.
                    try? await Task.sleep(for: .seconds(60))
                } catch { return }
            }
        }
    }
}

private struct TourOutline: Shape {
    let lines: [[RoutePoint]]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let origin = lines.first(where: { $0.count > 1 })?.first else { return path }
        for line in lines where line.count > 1 {
            for (index, point) in line.enumerated() {
                let lon = (point.longitude - origin.longitude).remainder(dividingBy: 360)
                let xy = CGPoint(x: lon, y: MapWindow.y(point.latitude) * 360)
                if index == 0 { path.move(to: xy) } else { path.addLine(to: xy) }
            }
        }
        let box = path.boundingRect
        let scale = 0.8 * min(rect.width, rect.height) / max(0.00001, box.width, box.height)
        let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -box.midX, y: -box.midY)
        return path.applying(transform)
    }
}

struct PhotoThumbnail: View {
    @EnvironmentObject private var server: WanderServer
    let path: String
    var size = 300
    @State private var image: UIImage?
    @State private var error: String?

    var body: some View {
        WanderTheme.control.overlay {
            if let image {
                if size > 720 {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            } else if let error {
                if size > 720 {
                    Label(error, systemImage: "exclamationmark.triangle").padding()
                } else {
                    Image(systemName: "photo.badge.exclamationmark").accessibilityLabel(error)
                }
            } else {
                ProgressView()
            }
        }
        .clipped()
        .task(id: "\(server.scope ?? "")-\(server.signedIn)-\(path)-\(size)") {
            image = nil
            error = nil
            do {
                let bytes = try await server.photoRequest(PhotoInfo.preview(path, size: size))
                try Task.checkCancellation()
                guard let photo = UIImage(data: bytes) else { throw WanderError.invalidResponse }
                image = photo
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

extension PhotoAlbum {
    var title: String {
        switch id {
        case .tour: return "Tour · \(name)"
        case .waypoint: return "Wegpunkt · \(name)"
        case .visit: return "Begehung · \(name)"
        case .place: return "Ort · \(name)"
        }
    }

    var access: String { Self.accessLabel(visibility) }

    static func accessLabel(_ visibility: String) -> String {
        switch visibility {
        case "private": return "Privat"
        case "group": return "Für Gruppen freigegeben"
        case "public": return "Öffentlich"
        default: return "Sichtbarkeit unbekannt"
        }
    }
}

struct PhotoGallery: View {
    @EnvironmentObject private var server: WanderServer
    @State private var albums: [PhotoAlbum]
    @State private var selected: PhotoTarget
    @State private var destination: PhotoAlbum?
    @State private var page: Page?
    @State private var error: String?
    private let onChange: PhotoUpdate
    private let tour: Tour?

    private struct Page: Identifiable { let id: Int }

    init(tour: Tour, waypointID: Int? = nil, onChange: @escaping PhotoUpdate) {
        self.tour = tour
        let albums = PhotoAlbum.albums(for: tour)
        let point = waypointID.map { PhotoTarget.waypoint(tour: tour.id, id: $0) }
        _albums = State(initialValue: albums)
        _selected = State(initialValue: albums.first { $0.id == point }?.id ?? .tour(tour.id))
        self.onChange = onChange
    }

    init(place: MapPlace, onChange: @escaping PhotoUpdate) {
        tour = nil
        _albums = State(initialValue: [.place(id: place.id, name: place.name, visibility: place.visibility,
                                             editable: place.editable, latitude: place.lat, longitude: place.lon,
                                             photos: place.photos, photoInfo: place.photoInfo)])
        _selected = State(initialValue: .place(place.id))
        self.onChange = onChange
    }

    private var album: PhotoAlbum { albums.first { $0.id == selected } ?? albums[0] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if albums.count > 1 {
                    Picker("Album", selection: $selected) {
                        ForEach(albums) { entry in
                            Text("\(entry.title) (\(entry.paths.count))").tag(entry.id)
                        }
                    }.pickerStyle(.menu).buttonStyle(.bordered)
                }
                Text(album.title).font(.headline)
                Text(album.access).foregroundStyle(WanderTheme.secondaryText)
                if case .tour = album.id, let tour, tour.cover != nil {
                    HStack(spacing: 12) {
                        TourThumbnail(tour: tour).frame(width: 72, height: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tourvorschau").font(.subheadline.bold())
                            Text(album.thumbnailPhoto == nil ? "Nur Karte" : "Ausgewähltes Foto")
                                .font(.subheadline).foregroundStyle(WanderTheme.secondaryText)
                        }
                    }
                }
                if !server.signedIn {
                    Text("Melde dich bei WanderNavi an, um Fotos hinzuzufügen.")
                } else if album.editable {
                    Button { destination = album } label: {
                        Label("Fotos hinzufügen", systemImage: "photo.badge.plus")
                    }.wanderPrimaryButton()
                } else {
                    Text("Du kannst dieses Album nur ansehen.").foregroundStyle(WanderTheme.secondaryText)
                }
                if let error { Text(error).foregroundStyle(WanderTheme.error) }
                if album.paths.isEmpty {
                    ContentUnavailableView("Noch keine Fotos", systemImage: "photo.on.rectangle")
                } else {
                    LazyVGrid(columns: photoColumns, spacing: 6) {
                        ForEach(album.paths.indices, id: \.self) { i in
                            let cover = album.thumbnailPhoto != nil && album.photoInfo[album.paths[i]]?.id == album.thumbnailPhoto
                            Button { page = Page(id: i) } label: {
                                PhotoThumbnail(path: album.paths[i])
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(alignment: .topLeading) {
                                        if cover {
                                            Image(systemName: "star.fill").font(.caption.bold())
                                                .foregroundStyle(WanderTheme.night).padding(6)
                                                .background(WanderTheme.gold, in: Circle()).padding(5)
                                        }
                                    }
                            }.buttonStyle(.plain).accessibilityLabel(cover ? "Foto \(i + 1), Vorschaubild" : "Foto \(i + 1)")
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle("Fotos")
        .navigationBarTitleDisplayMode(.inline)
        .wanderScreen()
        .sheet(item: $page) { item in
            PhotoViewer(paths: album.paths, index: item.id, album: album, scope: server.scope, onChange: update)
        }
        .sheet(item: $destination) { target in
            PhotoSelection(album: target, scope: server.scope) { try update(target.id, $0, nil) }
        }
        .refreshable {
            do {
                let data = try await server.photoRequest(album.id.resource)
                try update(album.id, data, nil)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func update(_ target: PhotoTarget, _ data: Data, _ movedPhotoID: Int?) throws {
        if target.resource == album.id.resource {
            let current = try album.updated(from: data)
            albums = current
            if !current.contains(where: { $0.id == selected }) { selected = current[0].id }
        }
        try onChange(target, data, movedPhotoID)
        error = nil
    }
}

private extension PhotoFilter {
    var title: String {
        switch self {
        case .all: return "Alle Fotos"
        case .mine: return "Meine Uploads"
        case .tour: return "Aus einer Tour"
        case .place: return "Von einem Ort"
        case .nearby: return "In der Nähe"
        case .route: return "Entlang der Tour"
        }
    }
}

private enum PhotoCandidate: Identifiable {
    case server(PhotoInfo)
    case phone(DevicePhoto)

    var id: String {
        switch self {
        case .server(let photo): return "server-\(photo.photoID)"
        case .phone(let photo): return photo.id
        }
    }

    var assigned: Bool {
        if case .server(let photo) = self { return photo.assigned == true }
        return false
    }

    var caption: String {
        switch self {
        case .server(let photo):
            if assigned { return "Schon im Album" }
            if let distance = photo.distance { return "\(distance) m" }
            return photo.takenAt.map { String($0.prefix(10)).split(separator: "-").reversed().joined(separator: ".") }
                ?? "WanderNavi"
        case .phone(let photo):
            if let distance = photo.distance { return "\(distance) m" }
            return photo.date?.formatted(date: .numeric, time: .omitted) ?? "iPhone"
        }
    }
}

private struct PhotoChoice: View {
    let photo: PhotoCandidate
    let selected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(spacing: 4) {
                Group {
                    switch photo {
                    case .server(let info): PhotoThumbnail(path: info.url)
                    case .phone(let device): DeviceThumbnail(id: device.id)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: selected || photo.assigned ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(selected ? WanderTheme.gold : WanderTheme.paper)
                        .background(WanderTheme.night.opacity(0.7), in: Circle()).padding(5)
                }
                Text(photo.caption).font(.caption).foregroundStyle(WanderTheme.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(photo.assigned)
        .opacity(photo.assigned ? 0.6 : 1)
    }
}

private struct PhotoSelection: View {
    @EnvironmentObject private var server: WanderServer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let album: PhotoAlbum
    let onChange: (Data) throws -> Void

    private struct Search: Hashable {
        var phone = false
        var filter: PhotoFilter
        var radius = 250
        var sourceID: Int?
        var refresh = 0
    }

    private struct Source: Identifiable, Decodable {
        let id: Int
        let name: String
        let editable: Bool
    }

    @State private var scope: String?
    @State private var search: Search
    @State private var permission: PHAuthorizationStatus = .notDetermined
    @State private var places: [Source]?
    @State private var results = [PhotoCandidate]()
    @State private var selected = Set<String>()
    @State private var next: Int?
    @State private var loading = false
    @State private var sending = false
    @State private var confirm = false
    @State private var includeLocation = true
    @State private var error: String?

    init(album: PhotoAlbum, scope: String?, onChange: @escaping (Data) throws -> Void) {
        self.album = album
        self.onChange = onChange
        _scope = State(initialValue: scope)
        let filter: PhotoFilter = album.center != nil ? .nearby : (album.route.isEmpty ? .all : .route)
        _search = State(initialValue: Search(filter: filter))
    }

    private var filters: [PhotoFilter] {
        var modes = [PhotoFilter]()
        if album.center != nil { modes.append(.nearby) }
        if !album.route.isEmpty { modes.append(.route) }
        modes.append(.all)
        if !search.phone { modes += [.mine, .tour, .place] }
        return modes
    }

    private var canRead: Bool { permission == .authorized || permission == .limited }
    private var action: String { search.phone ? "Hochladen" : "Hinzufügen" }
    private var confirmation: String {
        let user = server.userName ?? ""
        let host = server.origin?.host ?? ""
        var text = "\(album.title) · \(album.access)\n\(user) · \(host)"
        if case .visit = album.id { text += "\nDiese Fotos sind auch in der Tour sichtbar." }
        if search.phone {
            text += "\nDie App lädt JPEG-Kopien mit Aufnahmedatum hoch."
            text += includeLocation ? " Vorhandene Aufnahmeorte werden mitgesendet." : " Die Kopien enthalten keine GPS-Daten."
            text += " Bei Bedarf lädt das iPhone die Bilder aus iCloud."
        } else {
            text += "\nDie Fotos und ihre vorhandenen Aufnahmeorte werden für alle sichtbar, die dieses Album sehen können."
        }
        return text
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(album.title).font(.headline)
                    Text(album.access).foregroundStyle(WanderTheme.secondaryText)
                    Picker("Quelle", selection: Binding(get: { search.phone }, set: { phone in
                        search.phone = phone
                        if !filters.contains(search.filter) { search.filter = .all }
                        search.sourceID = nil
                    })) {
                        Text("WanderNavi").tag(false)
                        Text("iPhone").tag(true)
                    }.pickerStyle(.segmented)
                    if search.phone { accessControls }
                    if !search.phone || canRead {
                        searchControls
                        resultGrid
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .disabled(sending)
            .safeAreaInset(edge: .bottom) { submitControls }
            .navigationTitle("Fotos auswählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }.disabled(sending)
                }
            }
            .wanderScreen()
            .task(id: search) { await load(search, offset: 0) }
            .onChange(of: phase) { _, value in
                if value == .active, search.phone, !sending { search.refresh += 1 }
            }
            .onChange(of: server.scope) { _, value in if value != scope { dismiss() } }
            .onChange(of: server.signedIn) { _, signedIn in if !signedIn { dismiss() } }
            .alert("\(selected.count == 1 ? "1 Foto" : "\(selected.count) Fotos") \(action.lowercased())?",
                   isPresented: $confirm) {
                Button("Abbrechen", role: .cancel) {}
                Button(action) { Task { await submit() } }
            } message: { Text(confirmation) }
        }
        .interactiveDismissDisabled(sending)
    }

    @ViewBuilder private var accessControls: some View {
        switch permission {
        case .notDetermined:
            Text("Du kannst einzelne Fotos freigeben. WanderNavi durchsucht ihre Aufnahmeorte auf dem iPhone. Erst nach deiner Bestätigung werden ausgewählte Bilder hochgeladen.")
            Button("Fotozugriff erlauben") {
                Task {
                    _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                    search.refresh += 1
                }
            }.wanderPrimaryButton()
        case .limited:
            Text("WanderNavi durchsucht nur die freigegebenen Fotos auf deinem iPhone.")
                .font(.subheadline)
            Button("Freigabe ändern") { changeAccess() }
        case .authorized:
            Text("Die Suche läuft auf deinem iPhone.").font(.subheadline)
        case .denied:
            Text("Der Zugriff auf deine Fotos ist ausgeschaltet.")
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Einstellungen öffnen", destination: url)
            }
        case .restricted:
            Text("Die Einstellungen dieses iPhones erlauben keinen Fotozugriff.")
        @unknown default:
            Text("Der Fotozugriff ist derzeit nicht verfügbar.")
        }
    }

    private func changeAccess() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var controller = scene?.keyWindow?.rootViewController else {
            error = "Die Fotoauswahl lässt sich gerade nicht öffnen."
            return
        }
        while let presented = controller.presentedViewController { controller = presented }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller) { _ in
            Task { @MainActor in search.refresh += 1 }
        }
    }

    @ViewBuilder private var searchControls: some View {
        Picker("Suche", selection: Binding(get: { search.filter }, set: { mode in
            search.filter = mode
            search.sourceID = nil
        })) {
            ForEach(filters, id: \.self) { mode in Text(mode.title).tag(mode) }
        }.pickerStyle(.menu).buttonStyle(.bordered)
        if search.filter.spatial {
            Picker("Umkreis", selection: $search.radius) {
                ForEach(PhotoFilter.radii, id: \.self) { radius in
                    Text(radius < 1000 ? "\(radius) m" : "\(radius / 1000) km").tag(radius)
                }
            }.pickerStyle(.segmented)
        }
        if search.filter.needsSource {
            Picker("Quelle", selection: $search.sourceID) {
                Text(search.filter == .tour ? "Tour wählen" : "Ort wählen").tag(nil as Int?)
                if search.filter == .tour {
                    ForEach(server.tours.filter(\.editable)) { tour in Text(tour.name).tag(Optional(tour.id)) }
                } else {
                    ForEach(places ?? []) { place in Text(place.name).tag(Optional(place.id)) }
                }
            }.pickerStyle(.menu).buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var resultGrid: some View {
        if !results.isEmpty {
            LazyVGrid(columns: photoColumns, spacing: 12) {
                ForEach(results) { photo in
                    PhotoChoice(photo: photo, selected: selected.contains(photo.id)) {
                        error = nil
                        if selected.remove(photo.id) != nil { return }
                        if selected.count < 100 { selected.insert(photo.id) }
                        else { error = "Du kannst bis zu 100 Fotos auswählen." }
                    }
                }
            }
        } else if !loading && error == nil && (!search.filter.needsSource || search.sourceID != nil) {
            ContentUnavailableView("Keine Fotos gefunden", systemImage: "photo.on.rectangle",
                                   description: search.filter.spatial ? Text("Vergrößere den Umkreis oder wähle „Alle Fotos“ für Bilder ohne Aufnahmeort.") : nil)
        }
        if loading {
            ProgressView("Suche läuft …").frame(maxWidth: .infinity)
        } else if let next {
            Button("Mehr Fotos laden") { Task { await load(search, offset: next) } }
        }
    }

    @ViewBuilder private var submitControls: some View {
        if !selected.isEmpty || error != nil || sending {
            VStack(spacing: 10) {
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(WanderTheme.error)
                    if selected.isEmpty { Button("Erneut versuchen") { search.refresh += 1 } }
                }
                if sending {
                    ProgressView(search.phone ? "Noch \(selected.count) hochzuladen …" : "Fotos werden hinzugefügt …")
                } else if !selected.isEmpty {
                    if search.phone { Toggle("Aufnahmeort mitsenden", isOn: $includeLocation) }
                    Button { confirm = true } label: {
                        Text("\(action) (\(selected.count))").frame(maxWidth: .infinity)
                    }.wanderPrimaryButton().disabled(loading)
                }
            }.padding().wanderPanel()
        }
    }

    private func load(_ query: Search, offset: Int) async {
        guard query == search && !Task.isCancelled else { return }
        if offset == 0 {
            results = []
            selected = []
            next = nil
        } else if loading { return }
        loading = true
        error = nil
        defer { if query == search && !Task.isCancelled { loading = false } }
        do {
            try checkSession()
            if query.phone {
                permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                guard canRead else { return }
                var lines = [[RoutePoint]]()
                if query.filter == .nearby, let center = album.center { lines = [[center]] }
                if query.filter == .route { lines = album.route }
                let page = try await DevicePhoto.find(lines: lines, radius: query.radius, offset: offset)
                guard query == search && !Task.isCancelled else { return }
                var seen = Set(results.map(\.id))
                results.append(contentsOf: page.photos.filter { seen.insert($0.id).inserted }.map(PhotoCandidate.phone))
                next = page.next
            } else {
                if query.filter == .place && places == nil {
                    let list: [Source] = try await server.query("/api/pois")
                    try Task.checkCancellation()
                    places = list.filter(\.editable)
                }
                if query.filter.needsSource && query.sourceID == nil { return }
                let path = try album.id.library(query.filter, radius: query.radius, source: query.sourceID, offset: offset)
                let page: PhotoPage = try await server.query(path)
                guard query == search && !Task.isCancelled else { return }
                var seen = Set(results.map(\.id))
                let items = page.items.map(PhotoCandidate.server).filter { seen.insert($0.id).inserted }
                results.append(contentsOf: items)
                next = page.next
            }
        } catch {
            if query == search && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func checkSession() throws {
        try Task.checkCancellation()
        guard server.signedIn, server.scope == scope else { throw WanderError.authentication }
    }

    private func submit() async {
        guard !sending, !selected.isEmpty else { return }
        sending = true
        error = nil
        defer { sending = false }
        let chosen = results.filter { selected.contains($0.id) }
        do {
            try checkSession()
            // Offline tour details can be stale. Check edit permission and audience before sending bytes.
            let data = try await server.photoRequest(album.id.resource)
            let latest = try album.updated(from: data).first { $0.id == album.id }
            guard latest?.editable == true, latest?.name == album.name, latest?.visibility == album.visibility,
                  ["private", "group", "public"].contains(album.visibility) else {
                try onChange(data)
                selected = []
                error = "Das Album oder seine Freigabe hat sich geändert. Schließe die Auswahl und prüfe das Album."
                return
            }
            if search.phone {
                for case .phone(let photo) in chosen {
                    let bytes = try await photo.jpeg(includeLocation: includeLocation)
                    try checkSession()
                    let payload = try album.id.upload(bytes)
                    let response = try await server.photoRequest(album.id.endpoint, body: payload.body,
                                                                 contentType: payload.contentType)
                    selected.remove(photo.id)
                    results.removeAll { $0.id == photo.id }
                    try onChange(response)
                }
            } else {
                let assets = chosen.compactMap { item -> PhotoInfo? in
                    if case .server(let photo) = item { return photo }
                    return nil
                }
                try checkSession()
                let response = try await server.photoRequest(album.id.endpoint, body: album.id.attachment(assets))
                try onChange(response)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct DeviceThumbnail: View {
    let id: String
    @State private var image: UIImage?
    @State private var finished = false

    var body: some View {
        WanderTheme.control.overlay {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if finished {
                Image(systemName: "icloud").accessibilityLabel("Keine lokale Vorschau")
            } else {
                ProgressView()
            }
        }
        .clipped()
        .task(id: id) {
            finished = false
            image = nil
            let result = await DevicePhoto.thumbnail(id: id)
            if !Task.isCancelled {
                image = result
                finished = true
            }
        }
    }
}

// Keep identifiers and distances in memory only. PhotoKit supplies the currently
// authorized assets on each lookup, including after a change to limited access.
private struct DevicePhoto {
    let id: String
    let date: Date?
    let distance: Int?

    static func find(lines: [[RoutePoint]], radius: Int, offset: Int) async throws
        -> (photos: [DevicePhoto], next: Int?) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        let area = lines.isEmpty ? nil : PhotoSearchArea(lines: lines, radius: radius)
        let end = area == nil ? min(assets.count, offset + 48) : assets.count
        var matches = [DevicePhoto]()
        for i in min(offset, end)..<end {
            try Task.checkCancellation()
            autoreleasepool {
                let asset = assets.object(at: i)
                var distance: Int?
                if let area {
                    guard let point = asset.location?.coordinate,
                          let meters = area.distance(lat: point.latitude, lon: point.longitude) else { return }
                    distance = meters
                }
                matches.append(DevicePhoto(id: asset.localIdentifier, date: asset.creationDate, distance: distance))
            }
        }
        if area != nil { matches.sort { ($0.distance ?? .max) < ($1.distance ?? .max) } }
        return (matches, end < assets.count ? end : nil)
    }

    private static func asset(_ id: String) -> PHAsset? {
        let permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard permission == .authorized || permission == .limited else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    static func thumbnail(id: String) async -> UIImage? {
        guard let asset = asset(id), !Task.isCancelled else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 300, height: 300),
                                                   contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    func jpeg(includeLocation: Bool) async throws -> Data {
        guard let asset = Self.asset(id) else {
            throw WanderError.message("Das Foto ist nicht mehr verfügbar. Prüfe die Freigabe auf deinem iPhone.")
        }
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let bytes: Data? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
        try Task.checkCancellation()
        guard let bytes, Self.asset(id) != nil else {
            throw WanderError.message("Das Foto konnte nicht geladen werden. Prüfe die Freigabe und die Verbindung zu iCloud.")
        }
        return try Self.encode(bytes, date: asset.creationDate,
                               coordinate: includeLocation ? asset.location?.coordinate : nil)
    }

    // Decode the displayed version (including HEIC edits) and apply orientation.
    // Do not copy the original metadata dictionary, camera identifiers or filename.
    private static func encode(_ data: Data, date: Date?, coordinate: CLLocationCoordinate2D?) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000
        ]
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output as CFMutableData,
                                                                UTType.jpeg.identifier as CFString, 1, nil) else {
            throw WanderError.message("Das Foto lässt sich nicht in JPEG umwandeln.")
        }
        var metadata: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        if let date {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            metadata[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifDateTimeOriginal: formatter.string(from: date),
                kCGImagePropertyExifOffsetTimeOriginal: "+00:00"
            ]
        }
        if let coordinate, CLLocationCoordinate2DIsValid(coordinate) {
            let gps: [CFString: Any] = [
                kCGImagePropertyGPSLatitude: abs(coordinate.latitude),
                kCGImagePropertyGPSLatitudeRef: coordinate.latitude < 0 ? "S" : "N",
                kCGImagePropertyGPSLongitude: abs(coordinate.longitude),
                kCGImagePropertyGPSLongitudeRef: coordinate.longitude < 0 ? "W" : "E"
            ]
            metadata[kCGImagePropertyGPSDictionary] = gps
        }
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw WanderError.message("Die JPEG-Kopie konnte nicht erstellt werden.")
        }
        return output as Data
    }
}
