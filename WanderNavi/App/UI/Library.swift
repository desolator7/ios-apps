import SwiftUI
import Charts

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

struct PackageControls: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    let tour: Tour
    @State private var missing: Int?
    @State private var deleting = false

    private var package: OfflinePackage? {
        offline.packages.first { $0.id == tour.id && $0.tour.revision == tour.revision }
    }
    private var canDownload: Bool {
        offline.scope == server.scope && offline.downloadingID == nil
    }

    var body: some View {
        Group {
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
        }
        .buttonStyle(.bordered)
        .alert("Offline sichern?", isPresented: .init(get: { missing != nil }, set: { if !$0 { missing = nil } })) {
            Button("Laden") { Task { await offline.save(tour) } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\(missing ?? 0) neue Kacheln, höchstens 60 MiB je Paket. OpenTopoMap erhält die Kartenausschnitte. Eine ältere lokale Version dieser Tour wird ersetzt. Lass die App beim Laden geöffnet.")
        }
        .confirmationDialog("Lokale Kopie löschen?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) { Task { await offline.delete(tour) } }
        }
    }
}

struct Elevation: View {
    struct Sample: Identifiable {
        let id: Int
        let segment: Int
        let distance: Double
        let elevation: Double
    }
    private let samples: [Sample]

    let progress: Double?

    init(lines: [[RoutePoint]], progress: Double? = nil) {
        self.progress = progress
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
            Chart {
                ForEach(samples) { point in
                    LineMark(x: .value("km", point.distance), y: .value("m", point.elevation),
                         series: .value("Abschnitt", point.segment)).foregroundStyle(WanderTheme.accent)
                }
                if let progress {
                    RuleMark(x: .value("Position", progress / 1000)).foregroundStyle(WanderTheme.track)
                }
            }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 100)
                .accessibilityLabel("Höhenprofil")
        }
    }
}

struct ResultsDrawer: View {
    @ObservedObject var model: Explorer
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    @EnvironmentObject private var recorder: Recorder
    let connect: () -> Void
    let tours: [Tour]
    let places: [MapPlace]
    let progress: Double?
    let open: (Tour) -> Void
    let record: (Tour) -> Void
    let plan: (PlannerRequest) -> Void
    @State private var filters = false

    private var title: String {
        if let stop = model.waypoint { return stop.name.isEmpty ? "Wegpunkt" : stop.name }
        if let name = model.selected?.name ?? model.place?.name ?? model.pin?.name { return name }
        return model.tab.rawValue + " · \(model.tab == .tours ? tours.count : places.count)"
    }

    private var details: Bool { model.selected != nil || model.place != nil || model.pin != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if details {
                    Button("Zur Liste", systemImage: "chevron.left") {
                        if model.waypoint != nil { model.waypoint = nil }
                        else { model.clear() }
                    }.frame(width: 32, height: 42)
                }
                Button {
                    withAnimation(.snappy) { model.level = (model.level + 1) % 3 }
                } label: {
                    HStack {
                        Text(title).font(.headline).lineLimit(1)
                        Spacer()
                        Image(systemName: model.level == 2 ? "chevron.down" : "chevron.up").font(.caption)
                    }.frame(height: 44).contentShape(Rectangle())
                }.foregroundStyle(WanderTheme.text)
                if !details {
                    Button("Filter", systemImage: filters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                        filters.toggle()
                        model.level = 2
                    }.font(.title3)
                }
                if model.level > 0 {
                    Button("Einklappen", systemImage: "xmark.circle.fill") { model.level = 0 }.font(.title3)
                }
            }
            .labelStyle(.iconOnly).padding(.horizontal)
            .overlay(alignment: .top) { Capsule().fill(WanderTheme.border).frame(width: 36, height: 4).padding(.top, 2) }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
                let h = value.predictedEndTranslation.height
                withAnimation(.snappy) {
                    if abs(h) > 280 { model.level = h < 0 ? 2 : 0 }
                    else { model.level = min(2, max(0, model.level + (h < 0 ? 1 : -1))) }
                }
            })
            if model.level > 0 {
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if let stop = model.waypoint {
                            Text(stop.description.isEmpty ? "Wegpunkt der Tour" : stop.description)
                            if !stop.photos.isEmpty { photoStrip(stop.photos) }
                            Button("Fotos der Tour und Wegpunkte") { model.sheet = .gallery }
                        } else if let tour = model.selected {
                            tourDetails(tour)
                        } else if let place = model.place {
                            placeDetails(place)
                        } else if let pin = model.pin {
                            Text(pin.name).font(.title3.bold())
                            Text(String(format: "%.5f, %.5f", pin.lat, pin.lon)).font(.caption.monospaced())
                            Button("Im Planer öffnen", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                                plan(PlannerRequest(point: .init(name: pin.name, lat: pin.lat, lon: pin.lon)))
                            }.wanderPrimaryButton()
                        } else {
                            results
                        }
                    }.padding()
                }
                .id(titleKey)
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await model.refresh(server) }
            }
        }
        .background(WanderTheme.surface)
        .onChange(of: model.tab) { _,_ in filters = false }
    }

    private var titleKey: String {
        model.tab.rawValue + (details ? title : "")
    }

    @ViewBuilder private var results: some View {
        if server.origin == nil || (!server.signedIn && server.session?.publicRead != true) {
            Button("Server und Anmeldung", systemImage: "person.crop.circle") { connect() }
        }
        if model.tab == .tours {
            TextField("Tour oder Region", text: $model.settings.tourQuery).textFieldStyle(.roundedBorder)
            Toggle("Nur im Kartenausschnitt", isOn: $model.settings.tourArea)
            if filters { tourFilters }
            if tours.isEmpty { Text("Keine passenden Touren").foregroundStyle(WanderTheme.mutedText) }
            ForEach(tours) { tour in
                Button { open(tour) } label: {
                    HStack {
                        TourRow(tour: tour)
                        Spacer()
                        if tour.completed > 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(WanderTheme.success) }
                        else if tour.planned { Image(systemName: "calendar").foregroundStyle(WanderTheme.accent) }
                        Image(systemName: "chevron.right").font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        } else {
            TextField("Ort oder Kategorie", text: $model.settings.placeQuery).textFieldStyle(.roundedBorder)
            Toggle("Nur im Kartenausschnitt", isOn: $model.settings.placeArea)
            if filters {
                Picker("Kategorie", selection: $model.settings.category) {
                    Text("Alle Kategorien").tag(0)
                    ForEach(categories, id: \.categoryID) { p in Text(p.category).tag(p.categoryID) }
                }.pickerStyle(.menu)
                Picker("Stempel", selection: $model.settings.stamps) {
                    ForEach(["Alle", "Gesammelt", "Offen"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
            }
            if places.isEmpty { Text("Keine passenden Orte").foregroundStyle(WanderTheme.mutedText) }
            ForEach(places) { place in
                Button { model.show(place) } label: {
                    HStack {
                        Image(systemName: place.symbol).foregroundStyle(WanderTheme.accent).frame(width: 28)
                        VStack(alignment: .leading) {
                            Text(place.name).font(.headline)
                            Text([place.category,place.location].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(WanderTheme.secondaryText)
                        }
                        Spacer()
                        if let checked = place.collected {
                            Image(systemName: checked ? "checkmark.seal.fill" : "seal")
                                .foregroundStyle(checked ? WanderTheme.success : WanderTheme.mutedText)
                        }
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        }
    }

    private var categories: [MapPlace] {
        var seen = Set<Int>()
        return model.places.filter { seen.insert($0.categoryID).inserted }.sorted { $0.category < $1.category }
    }

    private var years: [Int] {
        Set(server.tours.flatMap { $0.years(plansOnly: false) + $0.years(plansOnly: true) }).sorted(by: >)
    }

    @ViewBuilder private var tourFilters: some View {
        Picker("Status", selection: $model.settings.status) {
            Text("Alle").tag("Alle")
            Text("Geplant").tag("Geplant")
            Text("Tourenbuch").tag("Absolviert")
            Text("Eigene").tag("Meine")
        }.pickerStyle(.segmented)
        Picker("Zeitraum", selection: $model.settings.year) {
            Text("Dieses und letztes Jahr").tag(-1)
            Text("Alle Jahre").tag(0)
            ForEach(years, id: \.self) { Text(String($0)).tag($0) }
        }
        HStack {
            Picker("Aktivität", selection: $model.settings.activity) {
                Text("Alle Aktivitäten").tag("")
                Text("Wandern").tag("hike")
                Text("Radfahren").tag("bike")
                Text("Mountainbike").tag("mtb")
                Text("E-Bike").tag("ebike")
                Text("Sonstiges").tag("other")
            }
            Picker("Sichtbarkeit", selection: $model.settings.visibility) {
                Text("Alle Freigaben").tag("")
                Text("Öffentlich").tag("public")
                Text("Gruppe").tag("group")
                Text("Privat").tag("private")
            }
        }
    }

    @ViewBuilder private func tourDetails(_ tour: Tour) -> some View {
        Metrics(distance: tour.distance, seconds: tour.duration, ascent: tour.ascent)
        if model.loading != nil { ProgressView("Route laden …") }
        if tour.isDetail {
            if recorder.current == nil {
                Button("GPX für diese Tour aufzeichnen", systemImage: "record.circle") { record(tour) }
                    .wanderPrimaryButton()
            } else if model.active?.id != tour.id || model.active?.revision != tour.revision {
                Button("Als aktive Route übernehmen", systemImage: "arrow.triangle.swap") { model.changeTo = tour }
            }
            HStack {
                Button(tour.editable ? "Bearbeiten" : "Kopie planen", systemImage: "pencil") {
                    plan(PlannerRequest(tourID: tour.id, copy: !tour.editable))
                }
                Button("Fotos", systemImage: "photo.on.rectangle") { model.sheet = .gallery }
            }.buttonStyle(.bordered)
            if !tour.location.isEmpty { Label(tour.location, systemImage: "mappin") }
            if !tour.description.isEmpty { Text(tour.description) }
            Elevation(lines: tour.lines, progress: tour.id == model.active?.id && tour.revision == model.active?.revision ? progress : nil)
            if !tour.photos.isEmpty { photoStrip(tour.photos) }
            if !tour.visits.isEmpty {
                DisclosureGroup("Meine Begehungen (\(tour.visits.count))") {
                    ForEach(tour.visits) { visit in
                        Label(visit.date ?? "Ohne Datum", systemImage: visit.track == nil ? "calendar" : "point.topleft.down.to.point.bottomright.curvepath")
                    }
                }
            }
            ForEach(tour.waypoints.filter { $0.role != "shape" }) { stop in
                Button(stop.name.isEmpty ? "Wegpunkt" : stop.name, systemImage: "mappin.and.ellipse") {
                    model.waypoint = stop
                    model.level = 1
                    model.following = false
                    model.center(stop.latitude, stop.longitude)
                }.frame(minHeight: 34)
            }
            Divider()
            PackageControls(tour: tour)
            if recorder.current == nil && model.active?.id == tour.id {
                Button("Route ausblenden", systemImage: "eye.slash") { model.activate(nil); model.clear() }
            }
        }
    }

    @ViewBuilder private func placeDetails(_ place: MapPlace) -> some View {
        Label(place.category, systemImage: place.symbol).font(.headline)
        if !place.location.isEmpty { Text(place.location) }
        if !place.description.isEmpty { Text(place.description) }
        if !place.goal.isEmpty { Text(place.goal).foregroundStyle(WanderTheme.secondaryText) }
        if let done = place.collected, server.signedIn {
            Button(done ? "Stempel entfernen" : "Stempel sammeln", systemImage: done ? "checkmark.seal.fill" : "seal") {
                Task { await model.toggleStamp(place, server: server) }
            }.disabled(model.updatingStamp || !model.online)
        }
        Button("Im Planer öffnen", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
            plan(PlannerRequest(placeID: place.id))
        }.wanderPrimaryButton()
        Button("Fotos", systemImage: "photo.on.rectangle") { model.sheet = .gallery }.buttonStyle(.bordered)
        if !place.photos.isEmpty { photoStrip(place.photos) }
    }

    private func photoStrip(_ images: [String]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack {
                ForEach(images.prefix(12), id: \.self) { path in
                    Button { model.preview = [path] + images.filter { $0 != path }; model.sheet = .photos } label: {
                        PhotoThumbnail(path: path).frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }
}

struct Layers: View {
    @ObservedObject var model: Explorer
    let ready: Bool

    var body: some View {
        Form {
            Section("Grundkarte") {
                ForEach(MapBase.allCases) { base in
                    Button {
                        model.settings.base = base
                    } label: {
                        HStack {
                            Label(base.rawValue, systemImage: base.symbol)
                            Spacer()
                            if model.settings.base == base { Image(systemName: "checkmark") }
                        }
                    }.disabled(base == .topo && !ready)
                }
                if !ready { Text("Für die Topokarte eine offline gesicherte Tour öffnen.").font(.caption) }
            }.wanderRow()
            Section("Ebenen") {
                Toggle("Touren", isOn: $model.settings.tours)
                Toggle("Orte", isOn: $model.settings.places)
                Toggle("Fotos", isOn: $model.settings.photos)
                Toggle("Aktive Route", isOn: $model.settings.route)
                Toggle("GPX-Spur", isOn: $model.settings.track)
                Toggle("Live-Gruppe", isOn: $model.settings.group)
            }.wanderRow()
            Section("Anzeige ab Zoomstufe") {
                Stepper("Touren · \(model.settings.tourZoom)", value: $model.settings.tourZoom, in: 0...19)
                Stepper("Tourennamen · \(model.settings.tourNames)", value: $model.settings.tourNames, in: 0...20)
                Stepper("Orte · \(model.settings.placeZoom)", value: $model.settings.placeZoom, in: 0...19)
                Stepper("Ortsnamen · \(model.settings.placeNames)", value: $model.settings.placeNames, in: 0...20)
                Stepper("OSM-Orte · \(model.settings.osmZoom)", value: $model.settings.osmZoom, in: 0...19)
                Stepper("OSM-Namen · \(model.settings.osmNames)", value: $model.settings.osmNames, in: 0...20)
                Text("0 bedeutet immer sichtbar, 20 blendet die Namen aus.").font(.caption)
            }.wanderRow()
            Section("OpenStreetMap") {
                Button("Auswahl aufheben") { model.settings.osm.removeAll() }
                ForEach(PlaceLayer.layers) { layer in
                    Toggle(isOn: Binding(get: { model.settings.osm.contains(layer.id) }, set: { enabled in
                        if enabled { model.settings.osm.insert(layer.id) }
                        else { model.settings.osm.remove(layer.id) }
                    })) { Label(layer.title, systemImage: layer.symbol) }
                }
            }.wanderRow()
        }.wanderList().navigationTitle("Karten und Ebenen").navigationBarTitleDisplayMode(.inline)
    }
}

struct AddressSearch: View {
    @ObservedObject var model: Explorer
    @EnvironmentObject private var server: WanderServer
    @State private var query = ""
    @State private var results: [MapLocation] = []
    @State private var status = "Mindestens drei Zeichen eingeben."

    var body: some View {
        List {
            if !status.isEmpty { Text(status).foregroundStyle(WanderTheme.mutedText).wanderRow() }
            ForEach(results) { item in
                Button(item.name) { model.show(item) }.wanderRow()
            }
        }
        .wanderList()
        .navigationTitle("Ort suchen").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Adresse oder Ort")
        .task(id: query) {
            results = []
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard q.count >= 3, let term = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
                status = "Mindestens drei Zeichen eingeben."
                return
            }
            status = "Suche läuft …"
            do {
                try await Task.sleep(for: .milliseconds(350))
                let response: [MapLocation] = try await server.query("/api/geocode?q=" + term)
                try Task.checkCancellation()
                results = response.filter(\.valid)
                status = results.isEmpty ? "Keine Treffer" : ""
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
}
