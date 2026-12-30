import SwiftUI

struct ArchiveView: View {
    @EnvironmentObject private var recorder: Recorder
    @State private var removing: Recording?

    var body: some View {
        List {
            Section {
                ForEach(recorder.recordings) { recording in
                    NavigationLink { TrackDetails(summary: recording) } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(recording.startedAt.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                            Metrics(distance: recording.distance, seconds: recording.duration(at: .now), ascent: recording.ascent)
                        }
                    }
                    .swipeActions {
                        Button("Löschen", role: .destructive) { removing = recording }
                    }
                }
            } footer: {
                if !recorder.recordings.isEmpty {
                    Text("Lokale Aufzeichnungen sind für alle Benutzer dieses iPhones sichtbar. Sie werden erst nach deiner Bestätigung hochgeladen.")
                        .foregroundStyle(WanderTheme.mutedText)
                }
            }.wanderRow()
        }
        .wanderList()
        .navigationTitle("Aufzeichnungen")
        .overlay {
            if recorder.recordings.isEmpty {
                ContentUnavailableView("Noch keine GPX-Tracks", systemImage: "figure.hiking",
                                       description: Text("Starte und beende eine Aufzeichnung auf der Karte.").foregroundStyle(WanderTheme.mutedText))
                    .foregroundStyle(WanderTheme.text)
            }
        }
        .confirmationDialog("Aufzeichnung vom iPhone löschen?", isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing) { track in
            Button("Löschen", role: .destructive) { recorder.delete(track) }
        }
    }
}

private struct TrackDetails: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var server: WanderServer
    let summary: Recording
    @State private var track: Recording?
    @State private var file: URL?

    var body: some View {
        List {
            if let track {
                TrailMap(tour: nil, recording: track, tiles: nil, centerRequest: 0, archived: true)
                    .frame(height: 270).listRowInsets(EdgeInsets()).wanderRow()
                Metrics(distance: track.distance, seconds: track.duration(at: .now), ascent: track.ascent)
                    .wanderRow()
                LabeledContent("GPS-Punkte", value: String(track.pointCount)).wanderRow()
                LabeledContent("Abschnitte", value: String(track.segments.count)).wanderRow()
            }
            if let file {
                ShareLink(item: file) { Label("GPX teilen oder sichern", systemImage: "square.and.arrow.up") }
                    .wanderRow()
                if server.signedIn {
                    NavigationLink { VisitUpload(summary: summary, file: file) } label: {
                        Label("Ins Tourenbuch übertragen", systemImage: "book.closed")
                    }.disabled(summary.pointCount < 2).wanderRow()
                } else {
                    Text("Melde dich unter „Server“ an, um die GPX einer Tour zuzuordnen.").font(.footnote)
                        .foregroundStyle(WanderTheme.mutedText).wanderRow()
                }
            }
        }
        .wanderList()
        .navigationTitle(summary.startedAt.formatted(date: .numeric, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            track = recorder.load(summary)
            file = recorder.export(summary)
        }
    }
}

private struct VisitUpload: View {
    @EnvironmentObject private var server: WanderServer
    let summary: Recording
    let file: URL
    @State private var tour: Tour?
    @State private var visitID: Int?
    @State private var query = ""
    @State private var confirming = false
    @State private var busy = false
    @State private var message: String?
    @State private var sent = false

    var body: some View {
        List {
            if busy { ProgressView().wanderRow() }
            if let message { Text(message).foregroundStyle(WanderTheme.error).wanderRow() }
            if sent {
                Label("Im Tourenbuch gespeichert", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(WanderTheme.success).wanderRow()
            } else if let tour {
                Section {
                    TourRow(tour: tour)
                    Button("Andere Tour wählen") { self.tour = nil; message = nil }
                }.wanderRow()
                Section("Begehung ohne GPX") {
                    ForEach(tour.visits.filter { $0.track == nil }) { visit in
                        Button("\(visit.date ?? "Ohne Datum") · #\(visit.id)") {
                            visitID = visit.id
                            confirming = true
                        }
                    }
                    Button("Neue Begehung erstellen") {
                        visitID = nil
                        confirming = true
                    }
                }.wanderRow()
            } else {
                Section("Zieltour wählen") {
                    ForEach(server.tours.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { item in
                        Button {
                            busy = true
                            message = nil
                            Task {
                                defer { busy = false }
                                do { tour = try await server.detail(item.id) }
                                catch { message = error.localizedDescription }
                            }
                        } label: { TourRow(tour: item) }
                    }
                }.wanderRow().searchable(text: $query, prompt: "Tour suchen")
            }
        }
        .wanderList()
        .navigationTitle("Tourenbuch").disabled(busy)
        .alert("Private GPX hochladen?", isPresented: $confirming) {
            Button("Hochladen") { Task { await upload() } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            let effect = visitID == nil ? "Die Tour gilt danach als abgeschlossen und verschwindet aus „Geplant“." : "Die Werte der Begehung werden aktualisiert."
            Text("\(tour?.name ?? "") · \(server.userName ?? "") auf \(server.origin?.host ?? "")\n\(effect)")
        }
    }

    private func upload() async {
        guard let tour, !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            _ = try await server.upload(gpx: Data(contentsOf: file), to: tour, date: summary.startedAt, visitID: visitID)
            sent = true
        } catch {
            message = error.localizedDescription + " Prüfe vor einem erneuten Versuch das Tourenbuch."
        }
    }
}
