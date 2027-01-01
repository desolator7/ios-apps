import SwiftUI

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
                           options: [("Alle", "Alle Stempel"), ("Gesammelt", "Gesammelt"),
                                     ("Offen", "Offene Ziele"), ("Offene Standorte", "Offene Standorte")])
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
