import SwiftUI
import Charts

struct TourRow: View {
    let tour: Tour
    var primary: TourSortField? = nil
    var offlineOnly = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var visibility: (symbol: String, title: String) {
        switch tour.visibility {
        case "public": return ("globe", "Öffentlich")
        case "group": return ("person.2", "Gruppe")
        default: return ("lock", "Privat")
        }
    }

    private var loop: Bool? {
        guard let start = tour.overview.first?.first, let finish = tour.overview.last?.last,
              tour.overview.count > 1 || (tour.overview.first?.count ?? 0) > 1 else { return nil }
        return tour.isLoop ?? (start.latitude == finish.latitude && start.longitude == finish.longitude)
    }

    private func date(_ raw: String?) -> String? {
        guard let raw, let date = Tour.instant(raw) else { return nil }
        if raw.count == 10 { return raw.split(separator: "-").reversed().joined(separator: ".") }
        return date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().locale(Locale(identifier: "de_DE")))
    }

    private var extra: String? {
        switch primary {
        case .createdAt: return date(tour.createdAt).map { "Tourdatum " + $0 }
        case .updatedAt: return date(tour.updatedAt).map { "Geändert " + $0 }
        case .lastVisit: return date(tour.lastVisit).map { "Zuletzt begangen " + $0 }
        case .descent: return "Abstieg \(Int(tour.descent.rounded())) m"
        case .activity where !tour.location.isEmpty: return tour.activityTitle
        default: return nil
        }
    }

    private var distance: String {
        if tour.distance < 1000 { return "\(Int(tour.distance.rounded())) m" }
        return (tour.distance / 1000).formatted(.number.locale(Locale(identifier: "de_DE")).precision(.fractionLength(1))) + " km"
    }

    private var duration: String {
        let minutes = Int((tour.duration / 60).rounded())
        return minutes < 60 ? "\(minutes) Min." : String(format: "%d:%02d Std.", minutes / 60, minutes % 60)
    }

    @ViewBuilder private var metadata: some View {
        HStack(spacing: 5) {
            if tour.activity != "other" {
                Image(systemName: tour.activity == "hike" ? "figure.hiking" : "bicycle")
                    .accessibilityLabel(tour.activityTitle)
            }
            if let loop {
                Image(systemName: loop ? "arrow.clockwise" : "arrow.right")
                    .accessibilityLabel(loop ? "Rundweg" : "Einwegstrecke")
            }
            Text(tour.location.isEmpty ? tour.activityTitle : tour.location).lineLimit(1)
        }.foregroundStyle(WanderTheme.secondaryText)
        if tour.planned {
            HStack(spacing: 3) {
                Image(systemName: "bookmark")
                Text(date(tour.plannedDate) ?? "Geplant")
            }.foregroundStyle(WanderTheme.accent).layoutPriority(1)
        }
        if tour.completed > 0 {
            HStack(spacing: 2) {
                Image(systemName: tour.openStage ? "checkmark" : "checkmark.circle.fill")
                Text(String(tour.completed))
            }
            .foregroundStyle(tour.openStage ? WanderTheme.gold : WanderTheme.success)
            .padding(.horizontal, tour.openStage ? 4 : 0)
            .background(tour.openStage ? WanderTheme.night : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tour.openStage ? "\(tour.completed). Begehung noch offen" : "\(tour.completed) Mal abgeschlossen")
        }
    }

    @ViewBuilder private var metrics: some View {
        Label(distance, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        Label(duration, systemImage: "clock")
        Label("\(Int(tour.ascent.rounded())) m", systemImage: "arrow.up.right")
    }

    var body: some View {
        let compact = widthClass != .regular
        let size: CGFloat = compact ? 62 : 78
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                  : AnyLayout(HStackLayout(spacing: compact ? 9 : 12))
        layout {
            TourThumbnail(tour: tour, offlineOnly: offlineOnly).frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 4) {
                layout { metadata }.font(.caption)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: visibility.symbol).font(.caption).foregroundStyle(WanderTheme.accent)
                        .accessibilityLabel(visibility.title)
                    Text(tour.name).font(.headline.bold().width(.condensed)).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                if let extra { Text(extra).font(.caption).foregroundStyle(WanderTheme.secondaryText) }
                if tour.distance > 0 {
                    layout { metrics }
                        .labelStyle(CompactMetricStyle())
                        .font(.footnote.bold().width(.condensed)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Text("Ohne Strecke").font(.caption).foregroundStyle(WanderTheme.secondaryText)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !compact && !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(WanderTheme.mutedText)
            }
        }
        .foregroundStyle(WanderTheme.text)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
        .contentShape(Rectangle())
    }
}

private struct CompactMetricStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.foregroundStyle(WanderTheme.accent)
            configuration.title
        }
    }
}

private extension View {
    func filterBox(active: Bool) -> some View {
        self.font(.subheadline)
            .foregroundStyle(active ? WanderTheme.accent : WanderTheme.text)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(active ? WanderTheme.panel : WanderTheme.control, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? WanderTheme.accent : WanderTheme.border))
            .contentShape(Rectangle())
    }
}

private struct FilterMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var highlight = true

    var body: some View {
        let label = options.first { $0.0 == selection }?.1 ?? title
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { i in Text(options[i].1).tag(options[i].0) }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(label).multilineTextAlignment(.leading).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption2)
            }.filterBox(active: highlight && options.first?.0 != selection)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label)
    }
}

// Keep the PWA's 4:5 column ratio, switching to one column for large text sizes.
private struct FilterPair<Left: View, Right: View>: View {
    let left: Left
    let right: Right
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 40

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 6) { left; right }
        } else {
            GeometryReader { proxy in
                HStack(spacing: 6) {
                    left.frame(width: max(0, proxy.size.width - 6) * 4 / 9)
                    right
                }
            }.frame(height: max(40, height))
        }
    }
}

private extension TourSortField {
    var title: String {
        switch self {
        case .createdAt: return "Tourdatum"
        case .updatedAt: return "Geändert"
        case .name: return "Name"
        case .location: return "Region"
        case .distance: return "Strecke"
        case .ascent: return "Aufstieg"
        case .descent: return "Abstieg"
        case .duration: return "Dauer"
        case .activity: return "Aktivität"
        case .plannedDate: return "Termin"
        case .lastVisit: return "Zuletzt begangen"
        case .completed: return "Begehungen"
        }
    }

    func direction(descending: Bool) -> String {
        switch self {
        case .name, .location, .activity: return descending ? "Z–A" : "A–Z"
        case .createdAt, .updatedAt, .lastVisit: return descending ? "Neueste" : "Älteste"
        case .plannedDate: return descending ? "Späte" : "Frühe"
        case .distance, .duration: return descending ? "Längste" : "Kürzeste"
        default: return descending ? "Meiste" : "Wenigste"
        }
    }
}

private struct TourSorting: View {
    let order: [TourCriterion]
    let guest: Bool
    let change: ([TourCriterion]) -> Void
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var unused: [TourSortField] {
        TourSortField.available(guest: guest).filter { field in !order.contains { $0.field == field } }
    }

    private var summary: String {
        order.map { $0.field.title + ($0.descending ? " ↓" : " ↑") }.joined(separator: " · ")
    }

    private func row(_ index: Int) -> some View {
        let item = order[index]
        let fields = TourSortField.available(guest: guest).filter { $0 == item.field || unused.contains($0) }
        let selection = Binding(get: { item.field }, set: { field in
            var next = order
            next[index] = TourCriterion(field)
            change(next)
        })
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                  : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            if index > 0 {
                Button {
                    var next = order
                    next.swapAt(index, index - 1)
                    change(next)
                } label: {
                    HStack(spacing: 2) { Image(systemName: "chevron.up"); Text(String(index + 1)) }
                        .frame(minWidth: 28, minHeight: 40)
                }.accessibilityLabel(item.field.title + " eine Ebene nach oben")
            } else {
                Text("1").frame(width: 28).foregroundStyle(WanderTheme.secondaryText)
            }
            FilterMenu(title: "Sortierkriterium \(index + 1)", selection: selection,
                       options: fields.map { ($0, $0.title) }, highlight: false)
            Button {
                var next = order
                next[index].descending.toggle()
                change(next)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: item.descending ? "arrow.down" : "arrow.up")
                    Text(item.field.direction(descending: item.descending))
                }
                .frame(minWidth: 68, minHeight: 40)
            }
            .accessibilityLabel(item.field.title + (item.descending ? " absteigend" : " aufsteigend"))
            .accessibilityHint("Sortierrichtung wechseln")
            if order.count > 1 {
                Button {
                    change(order.filter { $0.field != item.field })
                } label: {
                    Image(systemName: "xmark").frame(minWidth: 30, minHeight: 40)
                }.accessibilityLabel(item.field.title + " entfernen")
            }
        }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 6) {
                ForEach(order.indices, id: \.self) { index in row(index) }
                HStack {
                    Button("Kriterium", systemImage: "plus") {
                        if let field = unused.first { change(order + [TourCriterion(field)]) }
                    }.disabled(unused.isEmpty)
                    Spacer()
                    Button("Zurücksetzen", systemImage: "arrow.counterclockwise") {
                        change([TourCriterion(.createdAt)])
                    }.accessibilityLabel("Sortierung zurücksetzen")
                }.frame(minHeight: 40)
            }
        } label: {
            HStack {
                Label("Sortierung", systemImage: "arrow.up.arrow.down").foregroundStyle(WanderTheme.text)
                Spacer(minLength: 4)
                Text(summary).foregroundStyle(WanderTheme.accent).lineLimit(1)
            }.frame(minHeight: 40)
        }
        .padding(.horizontal, 9)
        .font(.subheadline)
        .background(WanderTheme.bar, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(WanderTheme.border))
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
            Button("Laden") { Task { await offline.save(tour, server: server) } }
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

private struct WaypointNumber: View {
    let symbol: String
    var endpoint = false

    var body: some View {
        Text(symbol).font(.subheadline.bold()).lineLimit(1)
            .foregroundStyle(endpoint ? Color.white : WanderTheme.night)
            .padding(.horizontal, 3).frame(minWidth: 26, minHeight: 26)
            .background(endpoint ? Color(uiColor: WanderTheme.rgb(0x123d4c)) : WanderTheme.gold, in: Capsule())
    }
}

struct ResultsDrawer: View {
    @ObservedObject var model: Explorer
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var recorder: Recorder
    let connect: () -> Void
    let allTours: [Tour]
    let tours: [Tour]
    let places: [MapPlace]
    let progress: Double?
    let open: (Tour) -> Void
    let navigate: (Tour) -> Void
    let plan: (PlannerRequest) -> Void
    @State private var filters = true

    private var selectedMarker: WaypointMarker? {
        guard let stop = model.waypoint else { return nil }
        return model.selected?.waypointMarkers.first { $0.stop?.id == stop.id }
    }

    private var title: String {
        if let stop = model.waypoint { return stop.name.isEmpty ? (selectedMarker?.title ?? "Wegpunkt") : stop.name }
        if let name = model.selected?.name ?? model.place?.name ?? model.pin?.name { return name }
        return model.tab.rawValue + " · \(model.tab == .tours ? tours.count : places.count)"
    }

    private var details: Bool { model.selected != nil || model.place != nil || model.pin != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if details {
                    Button(model.waypoint == nil ? "Zur Liste" : "Zur Tour", systemImage: "chevron.left") {
                        if model.waypoint != nil { model.waypoint = nil }
                        else {
                            if let tour = model.selected, recorder.current == nil, model.active?.id == tour.id {
                                model.activate(nil)
                            }
                            model.clear()
                        }
                    }.frame(width: 32, height: 42)
                }
                Button {
                    withAnimation(.snappy) { model.level = (model.level + 1) % 3 }
                } label: {
                    HStack {
                        if let marker = selectedMarker {
                            WaypointNumber(symbol: marker.symbol, endpoint: marker.endpoint)
                        }
                        Text(title).font(.headline).lineLimit(1)
                        if model.waypoint?.role == "note" { Image(systemName: "info.circle").accessibilityLabel("Hinweis") }
                        Spacer()
                        Image(systemName: model.level == 2 ? "chevron.down" : "chevron.up").font(.caption)
                    }.frame(height: 44).contentShape(Rectangle())
                }.foregroundStyle(WanderTheme.text)
                if !details {
                    Button("Filter", systemImage: filters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                        filters = model.level == 0 || !filters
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
        .background(WanderTheme.background)
        .onChange(of: model.tab, initial: true) { _,tab in filters = tab == .tours }
    }

    private var titleKey: String {
        model.tab.rawValue + (details ? title : "")
    }

    @ViewBuilder private var results: some View {
        if server.origin == nil || (!server.signedIn && server.session?.publicRead != true) {
            Button("Server und Anmeldung", systemImage: "person.crop.circle") { connect() }
        }
        if model.tab == .tours {
            tourResults
        } else {
            search("Orte suchen", query: $model.settings.placeQuery)
            if filters {
                FilterMenu(title: "Kategorie", selection: $model.settings.category,
                           options: [(0, "Alle Kategorien")] + categories.map { ($0.categoryID, $0.category) })
                FilterMenu(title: "Stempel", selection: $model.settings.stamps,
                           options: [("Alle", "Alle Stempel"), ("Gesammelt", "Gesammelt"), ("Offen", "Offen")])
            }
            areaButton($model.settings.placeArea)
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

    private func search(_ title: String, query: Binding<String>) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(WanderTheme.mutedText)
            TextField(title, text: query).textFieldStyle(.plain).autocorrectionDisabled()
            if !query.wrappedValue.isEmpty {
                Button("Suche löschen", systemImage: "xmark.circle.fill") { query.wrappedValue = "" }
                    .labelStyle(.iconOnly).foregroundStyle(WanderTheme.secondaryText)
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(WanderTheme.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(WanderTheme.border))
    }

    private func areaButton(_ area: Binding<Bool>) -> some View {
        Button { area.wrappedValue.toggle() } label: {
            Label("Nur im Kartenausschnitt", systemImage: "viewfinder").filterBox(active: area.wrappedValue)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(area.wrappedValue ? .isSelected : [])
    }

    private var currentYear: Int { Calendar.current.component(.year, from: Date()) }

    private var yearOptions: [(Int, String)] {
        let current = currentYear
        var years = Tour.yearOptions(allTours, currentYear: current)
        let year = model.settings.year
        if year > 0 && !years.contains(year) { years.append(year); years.sort(by: >) }
        return [(-1, "\(current - 1)–\(current)"), (0, "Alle Jahre")] + years.map { ($0, String($0)) }
    }

    private var hiddenByYear: Bool {
        var settings = model.settings
        guard settings.year != 0 else { return false }
        settings.year = 0
        let year = currentYear
        return allTours.contains { settings.matches($0, currentYear: year) && (!settings.tourArea || model.window.contains($0)) }
    }

    @ViewBuilder private var tourFilters: some View {
        if server.userID != nil {
            FilterPair(
                left: FilterMenu(title: "Status", selection: $model.settings.status,
                                 options: [("Alle", "Alle"), ("Geplant", "Geplant"), ("Absolviert", "Tourenbuch"), ("Meine", "Eigene")]),
                right: FilterMenu(title: "Sichtbarkeit", selection: $model.settings.visibility,
                                  options: [("", "Alle Sichtbarkeiten"), ("public", "Öffentlich"), ("group", "Gruppe"), ("private", "Privat")])
            )
        }
        FilterPair(
            left: FilterMenu(title: "Sportart", selection: $model.settings.activity,
                             options: [("", "Alle Sportarten")] + Tour.activities),
            right: FilterMenu(title: "Jahr", selection: $model.settings.year, options: yearOptions)
        )
    }

    @ViewBuilder private var tourResults: some View {
        let guest = server.userID == nil
        let order = model.settings.criteria(guest: guest)
        search("Touren suchen", query: $model.settings.tourQuery)
        VStack(spacing: 6) {
            if filters { tourFilters }
            areaButton($model.settings.tourArea)
            if model.settings.hasTourFilters {
                Button("Alle Filter zurücksetzen", systemImage: "line.3.horizontal.decrease") {
                    model.settings.resetTourFilters()
                }.font(.subheadline).frame(minHeight: 38)
            }
        }
        TourSorting(order: order, guest: guest) { model.settings.tourOrder = $0 }
        if tours.isEmpty {
            if hiddenByYear {
                Text("Für die gewählten Jahre gibt es keine passenden Touren.")
                Button("Alle Jahre anzeigen") { model.settings.year = 0 }.buttonStyle(.bordered)
            } else if model.settings.tourArea {
                Text("Keine passende Tour im Kartenausschnitt. Verschiebe die Karte oder zoome heraus.")
            } else {
                Text(model.settings.hasTourFilters ? "Keine Tour passt zu deiner Suche." : "Hier sind noch keine Touren sichtbar.")
            }
        } else {
            ForEach(TourCriterion.sorted(tours, by: order)) { tour in
                Button { open(tour) } label: {
                    TourRow(tour: tour, primary: order.first?.field, offlineOnly: !model.online)
                        .padding(9)
                        .background(WanderTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(WanderTheme.border))
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func tourDetails(_ tour: Tour) -> some View {
        Metrics(distance: tour.distance, seconds: tour.duration, ascent: tour.ascent)
        if model.loading != nil { ProgressView("Route laden …") }
        if tour.isDetail {
            if recorder.current == nil {
                Button(tour.hasNavigableRoute ? "Live navigieren" : "GPX für diese Tour aufzeichnen",
                       systemImage: tour.hasNavigableRoute ? "location.north.fill" : "record.circle") { navigate(tour) }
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
            waypointList(tour.waypointRows)
            Divider()
            PackageControls(tour: tour)
            if recorder.current == nil && model.active?.id == tour.id {
                Button("Route ausblenden", systemImage: "eye.slash") { model.activate(nil); model.clear() }
            }
        }
    }

    @ViewBuilder private func waypointList(_ stops: [TourWaypoint]) -> some View {
        if !stops.isEmpty {
            Text("Wegpunkte · \(stops.count)").font(.headline)
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                Button {
                    model.waypoint = stop
                    model.level = 1
                    model.following = false
                    model.center(stop.latitude, stop.longitude)
                } label: {
                    HStack(spacing: 10) {
                        WaypointNumber(symbol: String(index + 1))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(stop.name.isEmpty ? "Wegpunkt \(index + 1)" : stop.name).fontWeight(.semibold)
                            if !stop.description.isEmpty {
                                Text(stop.description).font(.footnote).foregroundStyle(WanderTheme.secondaryText)
                            }
                        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        if stop.role == "note" { Image(systemName: "info.circle").accessibilityLabel("Hinweis") }
                        Image(systemName: "mappin.and.ellipse").accessibilityLabel("Auf der Karte zeigen")
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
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
                ForEach(images.indices.prefix(12), id: \.self) { i in
                    Button { model.showPhotos(images, at: i) } label: {
                        PhotoThumbnail(path: images[i]).frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 10))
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
