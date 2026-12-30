import SwiftUI

struct RecordingFinish: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    @Environment(\.dismiss) private var dismiss
    let summary: Recording
    var fromArchive = false
    var navigation = false
    @State private var tour: RecordingTour?
    @State private var visitID: Int?
    @State private var choose = false
    @State private var query = ""
    @State private var checking = false
    @State private var replacement: RecordingTour?
    @State private var confirming = false
    @State private var discarding = false
    @State private var message: String?

    private var scope: String? { server.userID == nil ? nil : server.scope }
    private var selection: RecordingTour? { tour?.scope == scope ? tour : nil }

    private var available: [Tour] {
        let online = server.signedIn ? server.tours : []
        let known = Set(online.map(\.id))
        let cached = offline.scope == scope ? offline.packages.map(\.tour).filter { !known.contains($0.id) } : []
        return (online + cached).filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.location.localizedCaseInsensitiveContains(query)
        }
    }

    private var title: String {
        if fromArchive { return "Tour zuordnen" }
        return navigation ? "Live-Navigation beendet" : "Aufzeichnung beendet"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(summary.startedAt.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                    Metrics(distance: summary.distance, seconds: summary.duration(at: .now), ascent: summary.ascent)
                }.wanderRow()
                if !summary.canUpload {
                    Text("Für eine Begehung brauchst du mindestens zwei GPS-Punkte in einem Abschnitt.")
                        .foregroundStyle(WanderTheme.warning).wanderRow()
                } else if scope == nil {
                    Text("Melde dich an, um die GPX später unter „Menü“ → „GPX-Aufzeichnungen“ einer Tour zuzuordnen.")
                        .foregroundStyle(WanderTheme.secondaryText).wanderRow()
                } else {
                    assignment
                }
                if let message {
                    Text(message).foregroundStyle(WanderTheme.error).wanderRow()
                }
                if !fromArchive {
                    Section {
                        Button("GPX unzugeordnet speichern") { save(nil) }
                        Button("Verwerfen", role: .destructive) { discarding = true }
                    } footer: {
                        Text("Die GPX bleibt auf diesem iPhone. Du kannst sie später im Archiv zuordnen oder teilen.")
                            .foregroundStyle(WanderTheme.mutedText)
                    }.wanderRow()
                }
            }
            .wanderList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!fromArchive)
            .toolbar {
                if fromArchive {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                }
            }
            .navigationDestination(isPresented: $choose) { picker }
            .onChange(of: scope, initial: true) { _, account in
                let initial = summary.upload?.target ?? summary.startedTour
                tour = initial?.scope == account ? initial : nil
                visitID = tour == nil ? nil : summary.upload?.visitID
                replacement = nil
                confirming = false
                choose = false
            }
            .task(id: selection.map { "\($0.scope)/\($0.id)/\($0.revision)" }) {
                await currentVisits()
            }
            .alert("Private GPX zuordnen?", isPresented: $confirming, presenting: selection) { target in
                Button("Zuordnen") { save(target) }
                Button("Abbrechen", role: .cancel) {}
            } message: { target in
                let effect = visitID == nil
                    ? "Die neue Begehung entfernt die Tour aus „Geplant“."
                    : "Die Werte der gewählten Begehung werden aktualisiert."
                let account = server.userName ?? "Konto #\(server.userID ?? 0)"
                Text("\(target.name) · \(account) auf \(server.origin?.host ?? "")\n\(effect)\nOhne Verbindung wird die GPX bei der nächsten Gelegenheit übertragen.")
            }
            .confirmationDialog("Aufzeichnung endgültig verwerfen?", isPresented: $discarding, titleVisibility: .visible) {
                Button("GPX vom iPhone löschen", role: .destructive) {
                    if recorder.delete(summary) { dismiss() }
                    else { message = "Die Aufzeichnung konnte nicht gelöscht werden." }
                }
                Button("Abbrechen", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private var assignment: some View {
        Section("Tourenbuch") {
            if let selection {
                Text(selection.name).font(.headline)
                Button("Andere Tour wählen") { choose = true }
                if let replacement {
                    Text("Die Route wurde inzwischen geändert.").foregroundStyle(WanderTheme.warning)
                    Button("Aktuelle Version von „\(replacement.name)“ wählen") { select(replacement) }
                } else {
                    Picker("Begehung", selection: $visitID) {
                        Text("Neue Begehung · \(summary.day)").tag(Int?.none)
                        ForEach(selection.visits) { visit in
                            Text("\(visit.date ?? "Ohne Datum") · #\(visit.id)").tag(Optional(visit.id))
                        }
                    }.pickerStyle(.inline)
                    if checking { ProgressView("Begehungen prüfen …") }
                    Button("Tour zuordnen") { confirming = true }
                        .wanderPrimaryButton().disabled(checking)
                }
            } else {
                Button("Tour wählen") { choose = true }
            }
        }.wanderRow()
    }

    private var picker: some View {
        List {
            ForEach(available) { item in
                Button {
                    if let target = RecordingTour(item, scope: scope) {
                        select(target)
                        choose = false
                    }
                } label: { TourRow(tour: item) }
            }.wanderRow()
        }
        .wanderList().navigationTitle("Tour wählen")
        .searchable(text: $query, prompt: "Tour oder Region")
        .overlay {
            if available.isEmpty {
                ContentUnavailableView("Keine passenden Touren", systemImage: "map",
                                       description: Text("Offline kannst du gespeicherte Touren wählen."))
            }
        }
    }

    private func select(_ target: RecordingTour) {
        tour = target
        visitID = nil
        replacement = nil
        message = nil
    }

    private func currentVisits() async {
        checking = false
        guard let selection, server.signedIn else { return }
        checking = true
        defer { if !Task.isCancelled { checking = false } }
        do {
            let latest = try await server.detail(selection.id)
            guard !Task.isCancelled, selection.scope == scope,
                  let refreshed = RecordingTour(latest, scope: scope) else { return }
            if selection.revision != refreshed.revision {
                replacement = refreshed
            } else {
                tour = refreshed
                if let visitID, !refreshed.visits.contains(where: { $0.id == visitID }) {
                    self.visitID = nil
                    message = "Die gewählte Begehung ist nicht mehr frei. Bitte prüfe die Zuordnung."
                }
            }
        } catch {
            if !Task.isCancelled {
                message = "Die Begehungen konnten nicht aktualisiert werden. Die App prüft die Zuordnung beim Übertragen."
            }
        }
    }

    private func save(_ target: RecordingTour?) {
        do {
            try recorder.assign(summary, to: target, visitID: visitID, using: server)
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
