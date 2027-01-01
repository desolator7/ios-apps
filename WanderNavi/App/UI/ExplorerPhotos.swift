import Foundation

extension Explorer {
    func photos(_ tours: [Tour], _ places: [MapPlace]) -> [PhotoInfo] {
        guard settings.photos else { return [] }
        var result = [Int: PhotoInfo]()
        func add(_ info: [String: PhotoInfo]) {
            for p in info.values { result[p.id] = p.position == nil ? nil : p }
        }
        for tour in tours { if let info = images[String(tour.id)] { add(info) } }
        for p in places { add(p.photoInfo) }
        if let active { add(active.photoInfo) }
        if let selected { add(selected.photoInfo) }
        return PhotoMarkers.distinct(result.values)
    }

    // Only offer edits when the whole preview belongs to a known album.
    // A group of nearby map photos can span unrelated galleries.
    var previewAlbum: PhotoAlbum? {
        let paths = preview.paths
        guard !paths.isEmpty else { return nil }
        if let tour = self.selected {
            let target = self.waypoint.map { PhotoTarget.waypoint(tour: tour.id, id: $0.id) } ?? .tour(tour.id)
            if let album = PhotoAlbum.albums(for: tour).first(where: { $0.id == target }),
               Set(paths) == Set(album.paths) { return album }
        } else if let place = self.place, Set(paths) == Set(place.photos) {
            return .place(id: place.id, name: place.name, visibility: place.visibility, editable: place.editable,
                          latitude: place.lat, longitude: place.lon, photos: place.photos, photoInfo: place.photoInfo)
        }
        return nil
    }

    func updatePhotos(_ target: PhotoTarget, _ data: Data, _ movedPhotoID: Int?,
                      server: WanderServer, offline: OfflineStore) throws {
        guard let scope = server.scope else { throw WanderError.authentication }
        switch target {
        case .place(let id):
            let place = try JSONDecoder().decode(MapPlace.self, from: data)
            guard place.id == id else { throw WanderError.invalidResponse }
            self.update(place)
        case .tour(let id), .visit(let id, _), .waypoint(let id, _):
            let tour = try JSONDecoder().decode(Tour.self, from: data)
            guard tour.id == id, tour.isDetail else { throw WanderError.invalidResponse }
            server.applyPhotoUpdate(tour)
            if self.selected?.id == id {
                self.selected = tour
                if let stop = self.waypoint { self.waypoint = tour.waypoints.first { $0.id == stop.id } }
            }
            if self.active?.id == id && self.active?.revision == tour.revision { self.active = tour }
            Task {
                guard server.scope == scope else { return }
                await offline.refreshThumbnail(for: tour, server: server)
            }
        }
        self.refreshID += 1
        if let movedPhotoID {
            Task {
                guard server.scope == scope else { return }
                await self.reloadPhotoLocations(movedPhotoID, server: server)
            }
        }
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
}
