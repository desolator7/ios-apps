import SwiftUI
import UIKit
import PhotosUI
import Photos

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

struct PhotoSelection: View {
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
            guard try album.editableSnapshot(from: data) != nil else {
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
