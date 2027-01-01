import SwiftUI
import UIKit

let photoColumns = [GridItem(.adaptive(minimum: 100), spacing: 6)]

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
