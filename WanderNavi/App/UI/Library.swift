import SwiftUI
import Charts

struct Library: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    @Binding var tab: Tab
    @Binding var loadError: String?
    var open: (Tour) -> Void
    @State private var search = ""
    @State private var filter = 0

    private func matches(_ tour: Tour) -> Bool {
        search.isEmpty || tour.name.localizedCaseInsensitiveContains(search)
            || tour.location.localizedCaseInsensitiveContains(search)
    }

    var body: some View {
        List {
            Picker("Anzeigen", selection: $filter) {
                Text("Alle").tag(0)
                Text("Geplant").tag(1)
                Text("Offline").tag(2)
            }.pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            if filter != 2 {
                if server.origin == nil || (!server.signedIn && server.session?.publicRead == false) {
                    Button("Server und Anmeldung") { tab = .server }.wanderRow()
                }
                if let loadError, server.tours.isEmpty {
                    Text(loadError).foregroundStyle(WanderTheme.error).wanderRow()
                }
                if let origin = server.origin {
                    Link(destination: origin.appending(queryItems: [.init(name: "view", value: "planner")])) {
                        Label("In der Web-App planen", systemImage: "safari")
                    }.wanderRow()
                }
                ForEach(server.tours.filter { matches($0) && (filter == 0 || $0.planned) }) { item in
                    NavigationLink { TourDetails(initial: item, open: open) } label: { TourRow(tour: item) }
                }.wanderRow()
            }
            if filter == 2 || (filter == 0 && server.tours.isEmpty) {
                Section("Auf diesem iPhone") {
                    if offline.packages.isEmpty {
                        Text("Öffne eine Tour und wähle „Offline sichern“.").foregroundStyle(WanderTheme.mutedText)
                    }
                    if offline.scope == server.scope {
                        ForEach(offline.packages.filter { matches($0.tour) }) { pack in
                            NavigationLink { TourDetails(initial: pack.tour, open: open) } label: {
                                VStack(alignment: .leading) {
                                    TourRow(tour: pack.tour)
                                    DownloadState(package: pack)
                                }
                            }
                        }
                    }
                }.wanderRow()
            }
        }
        .wanderList()
        .searchable(text: $search, prompt: "Tour oder Region")
        .navigationTitle("Touren")
        .refreshable {
            guard server.origin != nil else { return }
            do { try await server.refresh(); loadError = nil }
            catch { loadError = error.localizedDescription }
        }
        .toolbar {
            NavigationLink { GeoExplorer() } label: { Label("Orte & Wege", systemImage: "mappin.and.ellipse") }
        }
    }
}

struct TourRow: View {
    let tour: Tour
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: ["bike","mtb","ebike"].contains(tour.activity) ? "bicycle" : "figure.hiking")
                .font(.title2).foregroundStyle(WanderTheme.accent).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(tour.name).font(.headline)
                if !tour.location.isEmpty { Text(tour.location).font(.subheadline).foregroundStyle(WanderTheme.secondaryText) }
                Text("\(Units.km(tour.distance)) · ↗ \(Int(tour.ascent)) m · \(Units.time(tour.duration))")
                    .font(.caption).foregroundStyle(WanderTheme.mutedText)
            }
        }.padding(.vertical, 4)
    }
}

private struct DownloadState: View {
    let package: OfflinePackage
    var body: some View {
        VStack(alignment: .leading) {
            if !package.ready {
                ProgressView(value: Double(package.count), total: Double(max(1, package.total)))
            }
            let size = ByteCountFormatter.string(fromByteCount: Int64(package.bytes), countStyle: .file)
            Text(package.ready ? "Offline bereit · \(size)" : "\(package.count) / \(package.total) Kacheln · \(size)")
                .font(.caption).foregroundStyle(package.ready ? WanderTheme.success : WanderTheme.secondaryText)
        }
    }
}

struct TourDetails: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    @Environment(\.dismiss) private var dismiss
    let initial: Tour
    var open: (Tour) -> Void
    @State private var detail: Tour?
    @State private var error: String?
    @State private var missing: Int?
    @State private var deleting = false

    private var tour: Tour { detail ?? initial }
    private var package: OfflinePackage? {
        offline.packages.first { $0.id == tour.id && $0.tour.revision == tour.revision }
    }
    private var canDownload: Bool {
        offline.scope == server.scope && offline.downloadingID == nil
    }

    var body: some View {
        List {
            Section {
                TrailMap(tour: tour, recording: nil, tiles: offline.overlay(for: tour), centerRequest: 0)
                    .frame(height: 225).listRowInsets(EdgeInsets())
                if package?.ready == true {
                    Link("OpenTopoMap · CC BY-SA 3.0 · © OpenStreetMap, SRTM",
                         destination: URL(string: "https://opentopomap.org/about")!).font(.caption2)
                }
                Metrics(distance: tour.distance, seconds: tour.duration, ascent: tour.ascent)
                if !tour.description.isEmpty { Text(tour.description) }
                if let error { Text(error).foregroundStyle(detail == nil ? WanderTheme.error : WanderTheme.warning) }
                else if !tour.isDetail { ProgressView("Route laden …") }
                if tour.isDetail && tour.lines.contains(where: { $0.count > 1 }) {
                    Button {
                        open(tour)
                        dismiss()
                    } label: { Label("Auf Karte öffnen", systemImage: "map") }
                    Elevation(lines: tour.lines)
                }
                if let origin = server.origin {
                    Link("In WanderNavi öffnen", destination: origin.appending(queryItems: [
                        .init(name: "tour", value: String(tour.id))
                    ]))
                }
            }.wanderRow()
            if tour.isDetail {
                Section("Offline-Karte") {
                    if let package { DownloadState(package: package) }
                    if offline.downloadingID == tour.id {
                        Button("Download pausieren") { offline.cancel() }
                    } else if package?.ready != true {
                        Button(package == nil ? "Offline sichern" : "Download fortsetzen") {
                            Task { missing = await offline.plan(tour) }
                        }.disabled(!canDownload)
                    }
                    if package != nil {
                        Button("Offline-Paket entfernen", role: .destructive) { deleting = true }
                            .tint(WanderTheme.error).disabled(!canDownload)
                    }
                }.wanderRow()
            }
            if !tour.waypoints.isEmpty {
                Section("Wegpunkte") {
                    ForEach(tour.waypoints.filter { $0.role != "shape" }) { place in
                        VStack(alignment: .leading) {
                            Text(place.name.isEmpty ? "Wegpunkt" : place.name)
                            if !place.description.isEmpty { Text(place.description).font(.caption).foregroundStyle(WanderTheme.mutedText) }
                        }
                    }
                }.wanderRow()
            }
        }
        .wanderList()
        .navigationTitle(tour.name).navigationBarTitleDisplayMode(.inline)
        .task {
            guard !initial.isDetail else { return }
            do { detail = try await server.detail(initial.id) }
            catch {
                detail = package?.tour
                self.error = detail == nil ? error.localizedDescription : "Offline-Version geöffnet"
            }
        }
        .alert("Offline sichern?", isPresented: .init(get: { missing != nil }, set: { if !$0 { missing = nil } })) {
            Button("Laden") { Task { await offline.save(tour) } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\(missing ?? 0) neue Kacheln, höchstens 60 MiB je Paket. OpenTopoMap erhält die Kartenausschnitte. Eine ältere lokale Version dieser Tour wird ersetzt. Lass die App beim Laden geöffnet.")
        }
        .confirmationDialog("Lokale Kopie löschen?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) { Task { await offline.delete(tour); dismiss() } }
        }
    }
}

private struct Elevation: View {
    struct Sample: Identifiable {
        let id: Int
        let segment: Int
        let distance: Double
        let elevation: Double
    }
    private let samples: [Sample]

    init(lines: [[RoutePoint]]) {
        var result: [Sample] = []
        var distance = 0.0
        let stride = max(1, lines.reduce(0) { $0 + $1.count } / 500)
        for (index, line) in lines.enumerated() {
            for (i, p) in line.enumerated() {
                if i > 0 {
                    let before = line[i - 1]
                    let dx = (p.longitude - before.longitude) * cos(p.latitude * .pi / 180)
                    distance += hypot(dx, p.latitude - before.latitude) * 111.195
                }
                if let h = p.elevation, i % stride == 0 || i == line.count - 1 {
                    result.append(Sample(id: result.count, segment: index, distance: distance, elevation: h))
                }
            }
        }
        samples = result
    }

    var body: some View {
        if samples.count > 1 {
            Chart(samples) { point in
                LineMark(x: .value("km", point.distance), y: .value("m", point.elevation),
                         series: .value("Abschnitt", point.segment)).foregroundStyle(WanderTheme.accent)
            }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 100)
                .accessibilityLabel("Höhenprofil")
        }
    }
}
