import Combine
import CoreLocation
import SwiftUI
import MapKit

@MainActor
final class LiveSharing: ObservableObject {
    @Published private(set) var audience: WanderGroup?
    @Published private(set) var sending = false
    @Published private(set) var sentAt: Date?
    @Published private(set) var people: [GroupPosition] = []
    @Published private(set) var readError: String?
    @Published var warning: String?
    private var handle: UUID?
    private var timeout: Task<Void, Never>?
    private var scope: String?
    private var deadline = ContinuousClock.Instant.now
    private var expires = ContinuousClock.Instant.now
    private var stoppedAt: ContinuousClock.Instant? = .now
    private var listeners = Set<AnyCancellable>()
    private let recorder: Recorder
    private let server: WanderServer

    init(recorder: Recorder, server: WanderServer) {
        self.recorder = recorder
        self.server = server
        // GPS delivery continues when SwiftUI isn't rendering (e.g. locked screen).
        recorder.$location.compactMap { $0 }.sink { [weak self] in self?.send($0) }.store(in: &listeners)
        recorder.$isRecording.filter { !$0 }.sink { [weak self] _ in self?.stop() }.store(in: &listeners)
        server.$session.sink { [weak self] session in
            guard let self else { return }
            guard let user = session?.user, user.id == self.server.userID else {
                self.people = []
                self.readError = nil
                self.stop(notify: false)
                return
            }
            guard let group = self.audience else { return }
            guard let current = session?.groups?.first(where: { $0.id == group.id }) else {
                self.stop()
                return
            }
            if group != current { self.audience = current }
        }.store(in: &listeners)
    }

    func start(_ group: WanderGroup) async {
        guard !sending, audience == nil, recorder.isRecording, server.signedIn,
              server.groups.contains(group), let scope = server.scope, let account = server.userID else { return }
        warning = nil
        self.scope = scope
        audience = group
        sending = true
        let started = ContinuousClock.Instant.now
        deadline = started.advanced(by: .seconds(8 * 3600))
        do {
            let response: LiveHandle = try await server.post("/api/live/start", data: [
                "group": group.id, "expected_user_id": account
            ])
            sending = false
            guard audience?.id == group.id, recorder.isRecording, scope == server.scope else {
                // A pause or stop can finish before the start request returns.
                close(response.handle, scope: scope)
                return
            }
            handle = response.handle
            scheduleTimeout(from: started)
            recorder.setSharing(true)
            if let fix = recorder.location { send(fix) }
        } catch {
            sending = false
            guard audience != nil else { return }
            stop()
            warning = "Freigabe konnte nicht starten. " + error.localizedDescription
        }
    }

    private func send(_ fix: CLLocation) {
        guard let handle, !sending, scope == server.scope, server.signedIn, recorder.isRecording,
              ContinuousClock.Instant.now < expires,
              abs(fix.timestamp.timeIntervalSinceNow) < 30,
              sentAt.map({ Date().timeIntervalSince($0) >= 15 }) ?? true else { return }
        sending = true
        Task {
            defer { sending = false }
            let started = ContinuousClock.Instant.now
            guard self.handle == handle, scope == server.scope, let account = server.userID, started < expires else { return }
            do {
                let result: LiveReply = try await server.post("/api/live/update", data: [
                    "handle": handle.uuidString, "expected_user_id": account, "lat": fix.coordinate.latitude,
                    "lon": fix.coordinate.longitude, "accuracy": fix.horizontalAccuracy
                ])
                guard result.ok else { throw WanderError.invalidResponse }
                if self.handle == handle, ContinuousClock.Instant.now < expires {
                    sentAt = Date()
                    scheduleTimeout(from: started)
                }
            } catch WanderError.inactiveShare {
                guard self.handle == handle else { return }
                stoppedAt = .now
                people.removeAll { $0.id == server.userID }
                stop(notify: false)
                warning = WanderError.inactiveShare.localizedDescription
            } catch {
                guard self.handle == handle else { return }
                stop()
                warning = "Freigabe beendet. " + error.localizedDescription
            }
        }
    }

    private func scheduleTimeout(from update: ContinuousClock.Instant) {
        timeout?.cancel()
        expires = min(deadline, update.advanced(by: .seconds(120)))
        let limit = expires
        timeout = Task { [weak self] in
            do { try await Task.sleep(until: limit, clock: .continuous) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.stop()
            self.warning = limit == self.deadline ? "Die Freigabe ist nach acht Stunden abgelaufen."
                : "Zwei Minuten ohne aktuelle Position. Die Freigabe ist abgelaufen."
        }
    }

    func stop(notify: Bool = true) {
        guard audience != nil else { return }
        timeout?.cancel()
        recorder.setSharing(false)
        audience = nil
        sentAt = nil
        let previous = handle
        self.handle = nil
        if notify, let previous, let scope { close(previous, scope: scope) }
        self.scope = nil
    }

    private func close(_ key: UUID, scope: String) {
        guard scope == server.scope, server.signedIn, let account = server.userID else { return }
        people.removeAll { $0.id == server.userID }
        stoppedAt = nil
        Task {
            defer { stoppedAt = .now }
            guard scope == server.scope, server.signedIn else { return }
            do {
                let result: LiveReply = try await server.post("/api/live/stop", data: [
                    "handle": key.uuidString, "expected_user_id": account
                ])
                guard result.ok else { throw WanderError.invalidResponse }
            } catch WanderError.inactiveShare {
                return
            } catch {
                guard scope == server.scope, server.signedIn, audience == nil, warning == nil else { return }
                warning = "Senden gestoppt. Die letzte Position kann noch bis zu zwei Minuten sichtbar sein."
            }
        }
    }

    // The map and group sheet share one reader. A slow request must not extend a marker's lifetime.
    func watch(_ groups: [WanderGroup]) async {
        people = []
        readError = nil
        guard !groups.isEmpty, server.signedIn else { return }
        let account = server.scope
        var expiry: Task<Void, Never>?
        defer { expiry?.cancel() }
        while !Task.isCancelled {
            let start = ContinuousClock.Instant.now
            do {
                let result = try await server.positions()
                guard !Task.isCancelled, account == server.scope, groups == server.groups else { return }
                expiry?.cancel()
                let now = ContinuousClock.Instant.now
                people = result.filter {
                    ($0.id != server.userID || stoppedAt.map { start >= $0 } == true) &&
                    (-90...90).contains($0.lat) && (-180...180).contains($0.lon) && (0...100_000).contains($0.accuracy) &&
                    $0.remaining > 0 && $0.remaining <= 120 && start.advanced(by: .seconds($0.remaining)) > now
                }
                readError = nil
                expiry = Task {
                    while let next = people.map(\.remaining).min() {
                        do { try await Task.sleep(until: start.advanced(by: .seconds(next)), clock: .continuous) }
                        catch { return }
                        guard !Task.isCancelled else { return }
                        people.removeAll { start.advanced(by: .seconds($0.remaining)) <= .now }
                    }
                }
            } catch {
                guard !Task.isCancelled, account == server.scope, server.signedIn else { return }
                expiry?.cancel()
                people = []
                readError = error.localizedDescription
            }
            try? await Task.sleep(for: .seconds(15))
        }
    }
}

struct GroupView: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var live: LiveSharing
    @ObservedObject var model: Explorer
    @State private var choice: WanderGroup?
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        List {
            Section {
                if let group = live.audience {
                    Label(group.name, systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(WanderTheme.success)
                    if let time = live.sentAt {
                        LabeledContent("Zuletzt gesendet") { Text(time, style: .relative) }
                    } else {
                        Text(live.sending ? "Freigabe startet …" : "Warte auf GPS …").foregroundStyle(WanderTheme.mutedText)
                    }
                    Button("Freigabe beenden", role: .destructive) { live.stop() }.tint(WanderTheme.error)
                } else if !server.signedIn {
                    Text("Melde dich unter „Menü“ → „Server und Anmeldung“ an.")
                } else if !model.online {
                    Text("Für Live-Standorte brauchst du eine Internetverbindung.")
                } else if !recorder.isRecording {
                    Text("Starte auf der Karte die Live-Navigation oder eine freie Aufzeichnung.")
                } else if server.groups.isEmpty {
                    Text("Dein Konto gehört keiner WanderNavi-Gruppe an.")
                } else {
                    ForEach(server.groups) { group in
                        Button { choice = group } label: { Label(group.name, systemImage: "person.2") }
                            .disabled(live.sending)
                    }
                }
                if let warning = live.warning { Text(warning).foregroundStyle(WanderTheme.error) }
            } header: { Text("Standort teilen") } footer: {
                Text("Nur die gewählte Gruppe sieht deinen letzten Standort. Eine Pause beendet die Freigabe. Die GPX-Datei bleibt auf dem iPhone.")
                    .foregroundStyle(WanderTheme.mutedText)
            }.wanderRow()
            if server.signedIn && model.online {
                Section("Live in meinen Gruppen") {
                    if let error = live.readError {
                        Text(error).foregroundStyle(WanderTheme.error)
                    } else if live.people.isEmpty {
                        Text("Keine aktuellen Positionen").foregroundStyle(WanderTheme.mutedText)
                    } else {
                        Map(position: $camera) {
                            ForEach(live.people) { person in
                                Marker(person.name, coordinate: .init(latitude: person.lat, longitude: person.lon))
                                    .tint(WanderTheme.position)
                            }
                        }.frame(height: 245).clipShape(RoundedRectangle(cornerRadius: 14))
                        ForEach(live.people) { person in
                            Button {
                                camera = .region(.init(center: .init(latitude: person.lat, longitude: person.lon),
                                                       latitudinalMeters: 800, longitudinalMeters: 800))
                            } label: {
                                LabeledContent(person.name, value: "\(person.group) · ±\(Int(person.accuracy)) m")
                            }
                        }
                    }
                    if let origin = server.origin {
                        ShareLink(item: origin.appending(path: "live/")) {
                            Label("Link zur Gruppenansicht", systemImage: "square.and.arrow.up")
                        }
                    }
                }.wanderRow()
            }
        }
        .wanderList()
        .navigationTitle("Live-Gruppe")
        .confirmationDialog("Standort mit „\(choice?.name ?? "")“ teilen?",
                            isPresented: .init(get: { choice != nil }, set: { if !$0 { choice = nil } }),
                            titleVisibility: .visible, presenting: choice) { group in
            Button("Jetzt teilen") { Task { if model.online { await live.start(group) } } }
        } message: { _ in
            Text("Auch neue Mitglieder sehen deinen Namen, deinen genauen Standort und die GPS-Genauigkeit. Diese Freigabe ersetzt eine laufende Freigabe. Sie läuft auch bei gesperrtem iPhone und endet nach spätestens acht Stunden oder zwei Minuten ohne Aktualisierung.")
        }
        .onChange(of: model.online) { _,online in if !online { choice = nil; camera = .automatic } }
        .onChange(of: recorder.isRecording) { _,running in if !running { choice = nil } }
    }
}

// MARK: - Group membership

private struct GroupList: Decodable {
    let groups: [ManagedGroup]
}

private struct GroupPerson: Decodable, Identifiable {
    let id: Int
    let name: String
    let admin: Bool?
}

private struct ManagedGroup: Decodable, Identifiable {
    enum Status: String, Decodable { case none, requested, invited, member, admin }
    enum Mode: String, Decodable { case open, moderated }
    let id, count, pending: Int
    let name: String
    let mode: Mode
    let status: Status
    let members, requests, invitations: [GroupPerson]?

    var subtitle: String {
        let access = mode == .open ? "Offen" : "Moderiert"
        let size = count == 1 ? "1 Mitglied" : "\(count) Mitglieder"
        return "\(access) · \(size)"
    }
}

struct GroupDirectory: View {
    @EnvironmentObject private var server: WanderServer
    let refresh: () async -> Void
    @State private var groups: [ManagedGroup] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    GroupDetails(groupID: nil, changed: changed)
                } label: { Label("Gruppe erstellen", systemImage: "plus.circle") }
            }.wanderRow()
            if loading { ProgressView() }
            if let error {
                Text(error).foregroundStyle(WanderTheme.error)
                Button("Erneut versuchen") { Task { await load() } }
            }
            section("Einladungen", [.invited])
            section("Meine Gruppen", [.admin, .member])
            section("Meine Anfragen", [.requested])
            section("Gruppen entdecken", [.none])
            if groups.isEmpty && !loading && error == nil { Text("Noch keine Gruppen vorhanden.").wanderRow() }
        }
        .wanderList()
        .navigationTitle("Gruppen")
        .task(id: server.scope) { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder private func section(_ title: String, _ states: [ManagedGroup.Status]) -> some View {
        let items = groups.filter { states.contains($0.status) }
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    NavigationLink {
                        GroupDetails(groupID: item.id, changed: changed)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.headline)
                            Text(item.subtitle + (item.status == .admin ? " · Admin" : ""))
                                .font(.subheadline).foregroundStyle(WanderTheme.secondaryText)
                            if item.pending > 0 {
                                Text(item.pending == 1 ? "1 Anfrage" : "\(item.pending) Anfragen")
                                    .font(.caption.bold()).foregroundStyle(WanderTheme.accent)
                            }
                        }
                    }
                }
            }.wanderRow()
        }
    }

    private func changed(_ group: ManagedGroup) async {
        groups = (groups.filter { $0.id != group.id } + [group]).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let membership = group.status == .admin || group.status == .member
        if server.groups.first(where: { $0.id == group.id })?.name != (membership ? group.name : nil) {
            await refresh()
        }
    }

    private func load() async {
        guard server.signedIn, !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result: GroupList = try await server.query("/api/groups")
            groups = result.groups
            let current = Dictionary(uniqueKeysWithValues: server.groups.map { ($0.id, $0.name) })
            if groups.contains(where: {
                let member = $0.status == .admin || $0.status == .member
                return current[$0.id] != (member ? $0.name : nil)
            }) { await refresh() }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct GroupDetails: View {
    @EnvironmentObject private var server: WanderServer
    let groupID: Int?
    let changed: (ManagedGroup) async -> Void
    @State private var group: ManagedGroup?
    @State private var name = ""
    @State private var mode = ManagedGroup.Mode.moderated
    @State private var username = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirmation: Decision?

    private struct Decision {
        let title, action: String
        let user: Int?
    }

    var body: some View {
        List {
            if let group {
                Section {
                    Text(group.subtitle).foregroundStyle(WanderTheme.secondaryText)
                    membership(group)
                }.wanderRow()
                if group.status == .admin {
                    moderation(group)
                    Section("Gruppeneinstellungen") { settings }.wanderRow()
                }
                if let members = group.members, !members.isEmpty {
                    Section("Mitglieder") {
                        ForEach(members) { person in member(person, in: group) }
                    }.wanderRow()
                    Section {
                        if group.status == .admin && members.filter({ $0.admin == true }).count == 1 {
                            Text("Ernenne vor dem Austritt ein weiteres Mitglied zum Admin.")
                                .font(.footnote).foregroundStyle(WanderTheme.secondaryText)
                        } else {
                            Button("Gruppe verlassen", role: .destructive) {
                                confirmation = Decision(title: "„\(group.name)“ verlassen?", action: "leave", user: nil)
                            }
                        }
                    }.wanderRow()
                }
            } else if groupID == nil {
                Section("Neue Gruppe") { settings }.wanderRow()
            } else if !busy {
                Button("Erneut versuchen") { Task { await reload() } }
            }
        }
        .wanderList()
        .navigationTitle(group?.name ?? (groupID == nil ? "Gruppe erstellen" : "Gruppe"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .task { if group == nil { await reload() } }
        .refreshable { await reload() }
        .alert("Gruppen", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
        .confirmationDialog(confirmation?.title ?? "", isPresented: .init(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible, presenting: confirmation) { decision in
            Button("Bestätigen", role: .destructive) { submit(decision.action, user: decision.user) }
            Button("Abbrechen", role: .cancel) {}
        } message: { decision in
            if decision.action == "leave" { Text("Deine Freigaben für die Gruppe bleiben bestehen.") }
        }
    }

    @ViewBuilder private var settings: some View {
        TextField("Gruppenname", text: $name)
        Picker("Beitritt", selection: $mode) {
            Text("Offen").tag(ManagedGroup.Mode.open)
            Text("Moderiert").tag(ManagedGroup.Mode.moderated)
        }.pickerStyle(.segmented)
        Text(mode == .open ? "Alle angemeldeten Personen können beitreten." : "Admins entscheiden über Beitrittsanfragen.")
            .font(.footnote).foregroundStyle(WanderTheme.secondaryText)
        Button(group == nil ? "Gruppe erstellen" : "Speichern") {
            submit("update", fields: ["name": name, "mode": mode.rawValue])
        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 150 ||
                   (name == group?.name && mode == group?.mode))
    }

    @ViewBuilder private func membership(_ group: ManagedGroup) -> some View {
        switch group.status {
        case .invited:
            Button("Einladung annehmen") { submit("accept") }
            Button("Einladung ablehnen", role: .destructive) { submit("decline") }
        case .none:
            Button(group.mode == .open ? "Beitreten" : "Beitritt anfragen") { submit("join") }
        case .requested:
            Text("Deine Anfrage ist offen.")
            Button("Anfrage zurückziehen") { submit("withdraw") }
        case .admin, .member: EmptyView()
        }
    }

    @ViewBuilder private func moderation(_ group: ManagedGroup) -> some View {
        if let requests = group.requests, !requests.isEmpty {
            Section("Beitrittsanfragen") {
                ForEach(requests) { person in
                    VStack(alignment: .leading) {
                        Text(person.name)
                        HStack {
                            Button("Annehmen") { submit("approve", user: person.id) }
                            Button("Ablehnen", role: .destructive) { submit("reject", user: person.id) }
                        }.buttonStyle(.borderless)
                    }
                }
            }.wanderRow()
        }
        Section("Einladen") {
            TextField("Genauer Benutzername", text: $username)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Einladung senden") { submit("invite", fields: ["username": username]) }
                .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || username.count > 301)
            ForEach(group.invitations ?? []) { person in
                HStack {
                    Text(person.name)
                    Spacer()
                    Button("Zurückziehen") { submit("revoke", user: person.id) }.buttonStyle(.borderless)
                }
            }
        }.wanderRow()
    }

    private func member(_ person: GroupPerson, in group: ManagedGroup) -> some View {
        HStack {
            Text(person.name)
            Spacer()
            if person.admin == true { Text("Admin").font(.caption.bold()).foregroundStyle(WanderTheme.secondaryText) }
            if group.status == .admin && person.id != server.userID {
                Menu {
                    if person.admin == true {
                        Button("Adminrechte entziehen") {
                            confirmation = Decision(title: "\(person.name) die Adminrechte entziehen?", action: "demote", user: person.id)
                        }
                    } else {
                        Button("Zum Admin machen") {
                            confirmation = Decision(title: "\(person.name) zum Admin machen?", action: "promote", user: person.id)
                        }
                        Button("Entfernen", role: .destructive) {
                            confirmation = Decision(title: "\(person.name) aus der Gruppe entfernen?", action: "remove", user: person.id)
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 40, height: 40) }
                .accessibilityLabel("Mitglied verwalten")
            }
        }
    }

    private func show(_ item: ManagedGroup) {
        group = item
        name = item.name
        mode = item.mode
    }

    private func reload() async {
        guard !busy, let id = group?.id ?? groupID else { return }
        busy = true
        defer { busy = false }
        do {
            let item: ManagedGroup = try await server.query("/api/groups/\(id)")
            show(item)
            await changed(item)
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func submit(_ action: String, user: Int? = nil, fields: [String: Any] = [:]) {
        guard !busy, let account = server.userID, server.signedIn else { return }
        var body = fields
        body["expected_user_id"] = account
        let path = group.map { "/api/groups/\($0.id)" } ?? "/api/groups"
        if group != nil { body["action"] = action }
        if let user { body["user_id"] = user }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result: ManagedGroup = try await server.post(path, data: body)
                show(result)
                if action == "invite" { username = "" }
                await changed(result)
            } catch { self.error = error.localizedDescription }
        }
    }
}
