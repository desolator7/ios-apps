import SwiftUI

struct PhotoDestinationView: View {
    let photo: PhotoInfo
    let scope: String
    let choose: (PhotoAlbum) -> Void

    @EnvironmentObject private var server: WanderServer
    @Environment(\.dismiss) private var dismiss

    private enum Kind: String, CaseIterable {
        case tour = "Tour", place = "Ort", waypoint = "Wegpunkt", visit = "Eigene Begehung"

        func matches(_ target: PhotoTarget) -> Bool {
            switch (self, target) {
            case (.tour, .tour), (.waypoint, .waypoint), (.visit, .visit), (.place, .place): return true
            default: return false
            }
        }
    }

    private struct Request: Equatable {
        var kind: Kind = .tour
        var tourID: Int?
        var attempt = 0
    }

    private struct Destination: Identifiable {
        let album: PhotoAlbum
        let location: String
        var id: PhotoTarget { album.id }
    }

    @State private var request = Request()
    @State private var query = ""
    @State private var destinations: [Destination]?
    @State private var error: String?

    private var connected: Bool { server.signedIn && server.scope == scope }
    private var selectingTour: Bool { request.kind != .place && request.tourID == nil }

    var body: some View {
        List {
            Section {
                Picker("Zuordnen zu", selection: Binding(get: { request.kind }, set: { select($0) })) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
                if request.tourID != nil {
                    Button("Andere Tour wählen") { select(request.kind) }
                }
            }.wanderRow()
            Section {
                if selectingTour {
                    tours
                } else if let error {
                    Text(error).foregroundStyle(WanderTheme.error)
                    Button("Erneut versuchen") { self.error = nil; request.attempt += 1 }
                } else if let destinations {
                    let results = destinations.filter { matches($0.album.name, $0.location) }
                    if results.isEmpty { Text("Keine passenden Alben.") }
                    ForEach(results) { destination in albumRow(destination) }
                } else {
                    ProgressView("Alben werden geladen …")
                }
            }.wanderRow()
        }
        .wanderList()
        .navigationTitle("Auch zuordnen")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: request.kind == .visit && !selectingTour ? "Tour oder Datum" : "Name oder Region")
        .disabled(!connected)
        .task(id: request) { [request] in await load(request) }
        .onChange(of: connected, initial: true) { _, active in if !active { dismiss() } }
    }

    @ViewBuilder private var tours: some View {
        let results = server.tours.filter {
            (request.kind == .visit ? $0.completed > 0 : $0.editable) && matches($0.name, $0.location)
        }
        if results.isEmpty { Text("Keine passenden Touren.") }
        ForEach(results) { tour in
            Button { select(request.kind, tourID: tour.id) } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(tour.name)
                        if !tour.location.isEmpty { Text(tour.location).font(.caption) }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(WanderTheme.secondaryText)
                }
            }
        }
    }

    private func albumRow(_ destination: Destination) -> some View {
        let album = destination.album
        let assigned = album.photoInfo.values.contains { $0.photoID == photo.photoID }
        return Button {
            guard connected, album.editable, !assigned else { return }
            choose(album)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title).font(.headline)
                if !destination.location.isEmpty { Text(destination.location).font(.caption) }
                Text(album.access).font(.subheadline).foregroundStyle(WanderTheme.secondaryText)
                Label(assigned ? "Schon zugeordnet" : "Foto zuordnen", systemImage: assigned ? "checkmark" : "plus")
                    .foregroundStyle(assigned ? WanderTheme.mutedText : WanderTheme.accent)
            }
        }.disabled(assigned)
    }

    private func matches(_ name: String, _ location: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || (name + " " + location).localizedStandardContains(text)
    }

    private func select(_ kind: Kind, tourID: Int? = nil) {
        query = ""
        error = nil
        destinations = nil
        request = Request(kind: kind, tourID: tourID, attempt: request.attempt + 1)
    }

    private func load(_ target: Request) async {
        guard connected, request == target, !Task.isCancelled else { return }
        do {
            let results: [Destination]
            if target.kind == .place {
                let places: [MapPlace] = try await server.query("/api/pois")
                results = places.filter(\.editable).map { place in
                    let album = PhotoAlbum.place(id: place.id, name: place.name, visibility: place.visibility,
                                                 editable: place.editable, latitude: place.lat, longitude: place.lon,
                                                 photos: place.photos, photoInfo: place.photoInfo)
                    return Destination(album: album, location: place.location)
                }
            } else if let id = target.tourID {
                let tour = try await server.detail(id)
                results = PhotoAlbum.albums(for: tour).filter { target.kind.matches($0.id) }
                    .map { Destination(album: $0, location: tour.location) }
            } else { return }
            guard connected, request == target, !Task.isCancelled else { return }
            destinations = results.filter { $0.album.editable }
        } catch {
            guard connected, request == target, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
