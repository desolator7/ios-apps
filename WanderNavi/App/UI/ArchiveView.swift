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
                            Metrics(distance: recording.totalDistance, seconds: recording.duration(at: .now), ascent: recording.ascent)
                            RecordingStatus(item: recording)
                        }
                    }
                    .swipeActions {
                        Button("Löschen", role: .destructive) { removing = recording }
                            .disabled(recorder.transmitting == recording.id)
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
    @State private var assigning: Recording?
    @State private var cancel = false
    @State private var message: String?

    private var item: Recording { recorder.recordings.first { $0.id == summary.id } ?? summary }

    var body: some View {
        List {
            if let track {
                TrailMap(tour: nil, recording: track, tiles: nil, centerRequest: 0, archived: true)
                    .frame(height: 270).listRowInsets(EdgeInsets()).wanderRow()
                Metrics(distance: track.totalDistance, seconds: track.duration(at: .now), ascent: track.ascent)
                    .wanderRow()
                if let estimate = track.gapDescription {
                    Text(estimate).font(.caption).foregroundStyle(WanderTheme.warning).wanderRow()
                }
                LabeledContent("GPS-Punkte", value: String(track.pointCount)).wanderRow()
                LabeledContent("Abschnitte", value: String(track.segments.count)).wanderRow()
            }
            if let file {
                ShareLink(item: file) { Label("GPX teilen oder sichern", systemImage: "square.and.arrow.up") }
                    .wanderRow()
            }
            Section("Tourenbuch") {
                RecordingStatus(item: item)
                if let upload = item.upload {
                    if upload.target.scope == server.scope {
                        Text(upload.target.name).font(.headline)
                        switch upload.status {
                        case .pending:
                            Button("Jetzt erneut versuchen") {
                                Task { await recorder.retryPending(using: server) }
                            }.disabled(recorder.transmitting != nil)
                            Button("Übertragung abbrechen", role: .destructive) { cancel = true }
                                .disabled(recorder.transmitting == item.id)
                        case .review(let problem):
                            Text(problem).foregroundStyle(WanderTheme.error)
                            Button("Zuordnung prüfen") { assigning = item }
                        case .uploaded:
                            EmptyView()
                        }
                    }
                } else if server.userID != nil {
                    Button("Tour zuordnen", systemImage: "book.closed") { assigning = item }
                        .disabled(!item.canUpload)
                } else {
                    Text("Melde dich an, um die GPX einer Tour zuzuordnen.").font(.footnote)
                        .foregroundStyle(WanderTheme.mutedText)
                }
                if let message { Text(message).foregroundStyle(WanderTheme.error) }
            }.wanderRow()
        }
        .wanderList()
        .navigationTitle(summary.startedAt.formatted(date: .numeric, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            track = recorder.load(summary)
            file = recorder.export(summary)
        }
        .sheet(item: $assigning) { RecordingFinish(summary: $0, fromArchive: true) }
        .confirmationDialog("Automatische Übertragung abbrechen?", isPresented: $cancel, titleVisibility: .visible) {
            Button("Abbrechen und lokal behalten", role: .destructive) {
                guard item.pendingUpload(for: server.scope) != nil else { return }
                do { try recorder.assign(item, to: nil, visitID: nil, using: server) }
                catch { message = error.localizedDescription }
            }
        } message: {
            Text("Bereits im Tourenbuch gespeicherte Begehungen bleiben erhalten.")
        }
    }
}

private struct RecordingStatus: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var recorder: Recorder
    let item: Recording

    var body: some View {
        Group {
            if let upload = item.upload {
                if upload.target.scope != server.scope {
                    Label("Anderes Konto", systemImage: "person.crop.circle")
                } else if recorder.transmitting == item.id {
                    Label("Wird übertragen …", systemImage: "arrow.up.circle")
                } else {
                    switch upload.status {
                    case .pending:
                        Label(server.signedIn ? "Übertragung vorgemerkt" : "Wartet auf Verbindung oder Anmeldung",
                              systemImage: "clock")
                            .foregroundStyle(WanderTheme.warning)
                    case .uploaded:
                        Label("Im Tourenbuch gespeichert", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(WanderTheme.success)
                    case .review:
                        Label("Zuordnung prüfen", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(WanderTheme.error)
                    }
                }
            } else {
                Label("Nur auf diesem iPhone", systemImage: "iphone")
            }
        }
        .font(.subheadline)
        .foregroundStyle(WanderTheme.mutedText)
    }
}
