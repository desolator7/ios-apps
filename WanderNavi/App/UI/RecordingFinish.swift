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
                    Label(summary.startedAt.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(WanderTheme.secondaryText)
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
                if !fromArchive { localActions }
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

    private var assignment: some View {
        Section {
            if let selection {
                VStack(alignment: .leading, spacing: 10) {
                    field("Ausgewählte Tour", value: selection.name)
                    secondaryButton("Andere Tour wählen", systemImage: "arrow.left.arrow.right") { choose = true }
                }
                VStack(alignment: .leading, spacing: 12) {
                    if let replacement {
                        Label("Die Route wurde inzwischen geändert.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(WanderTheme.warning)
                        Button { select(replacement) } label: {
                            actionLabel("Aktuelle Version von „\(replacement.name)“ wählen", systemImage: "arrow.clockwise")
                        }.wanderPrimaryButton()
                    } else {
                        visitField(selection.visits)
                        if checking { ProgressView("Begehungen prüfen …") }
                        Button { confirming = true } label: {
                            actionLabel("Tour zuordnen", systemImage: "book.closed")
                        }
                        .wanderPrimaryButton().disabled(checking)
                    }
                }
            } else {
                Button { choose = true } label: {
                    actionLabel("Tour wählen", systemImage: "map")
                }.wanderPrimaryButton()
            }
        } header: {
            Text("Tourenbuch").font(.title3.bold()).textCase(nil)
                .foregroundStyle(WanderTheme.text).accessibilityAddTraits(.isHeader)
        }
        .controlSize(.large).wanderRow()
    }

    @ViewBuilder private func visitField(_ visits: [RecordingTour.Visit]) -> some View {
        let newVisit = "Neue Begehung · \(visitDate(summary.day))"
        if visits.isEmpty {
            field("Begehung", value: newVisit)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Begehung").accessibilityHidden(true)
                Picker("Begehung", selection: $visitID) {
                    Text(newVisit).tag(Int?.none)
                    ForEach(visits) { visit in
                        Text("\(visit.date.map(visitDate) ?? "Ohne Datum") · #\(visit.id)").tag(Optional(visit.id))
                    }
                }
                .labelsHidden().pickerStyle(.menu).menuIndicator(.visible)
                .buttonStyle(.bordered).tint(WanderTheme.accent)
            }
        }
    }

    private func visitDate(_ day: String) -> String {
        day.split(separator: "-").reversed().joined(separator: ".")
    }

    private var localActions: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                secondaryButton("GPX unzugeordnet speichern", systemImage: "archivebox") { save(nil) }
                Text("Die GPX bleibt auf diesem iPhone. Du kannst sie später im Archiv zuordnen oder teilen.")
                    .font(.footnote).foregroundStyle(WanderTheme.mutedText)
            }
            secondaryButton("Verwerfen", systemImage: "trash", role: .destructive) { discarding = true }
        }
        .controlSize(.large).wanderRow()
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(WanderTheme.secondaryText)
    }

    private func field(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldLabel(title)
            Text(value).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.titleAndIcon).font(.body.weight(.semibold))
            .multilineTextAlignment(.center).lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
    }

    private func secondaryButton(_ title: String, systemImage: String, role: ButtonRole? = nil,
                                 action: @escaping () -> Void) -> some View {
        let color = role == .destructive ? WanderTheme.error : WanderTheme.accent
        return Button(role: role, action: action) {
            actionLabel(title, systemImage: systemImage)
        }
        .buttonStyle(.bordered).tint(color).foregroundStyle(color)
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
