import SwiftUI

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
