import Combine
import CoreLocation
import SwiftUI
import MapKit

@MainActor
final class LiveSharing: ObservableObject {
    @Published private(set) var audience: WanderGroup?
    @Published private(set) var sending = false
    @Published private(set) var sentAt: Date?
    @Published var warning: String?
    private var handle: UUID?
    private var timeout: Task<Void, Never>?
    private var scope: String?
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
            guard let self, let group = self.audience else { return }
            if session?.groups?.contains(group) != true { self.stop() }
        }.store(in: &listeners)
    }

    func start(_ group: WanderGroup) async {
        guard !sending, audience == nil, recorder.isRecording, server.signedIn,
              server.groups.contains(group), let scope = server.scope else { return }
        warning = nil
        self.scope = scope
        audience = group
        sending = true
        do {
            let response: LiveHandle = try await server.post("/api/live/start", data: ["group": group.id])
            sending = false
            guard audience == group, recorder.isRecording, scope == server.scope else { return }
            handle = response.handle
            scheduleTimeout()
            recorder.setSharing(true)
            if let fix = recorder.location { send(fix) }
        } catch {
            sending = false
            stop()
            warning = "Freigabe konnte nicht starten. " + error.localizedDescription
        }
    }

    private func send(_ fix: CLLocation) {
        guard let handle, !sending, scope == server.scope,
              abs(fix.timestamp.timeIntervalSinceNow) < 30,
              sentAt.map({ Date().timeIntervalSince($0) >= 15 }) ?? true else { return }
        sending = true
        Task {
            defer { sending = false }
            guard self.handle == handle, scope == server.scope else { return }
            do {
                let _: LiveReply = try await server.post("/api/live/update", data: [
                    "handle": handle.uuidString, "lat": fix.coordinate.latitude,
                    "lon": fix.coordinate.longitude, "accuracy": fix.horizontalAccuracy
                ])
                if self.handle == handle {
                    sentAt = Date()
                    scheduleTimeout()
                }
            } catch {
                guard self.handle == handle else { return }
                stop()
                warning = "Freigabe beendet. " + error.localizedDescription
            }
        }
    }

    private func scheduleTimeout() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) }
            catch { return }
            self?.stop()
            self?.warning = "Keine aktuelle Position gesendet. Die Freigabe ist abgelaufen."
        }
    }

    func stop() {
        guard audience != nil else { return }
        timeout?.cancel()
        recorder.setSharing(false)
        audience = nil
        sentAt = nil
        guard let handle, let scope else { return }
        self.handle = nil
        Task {
            do {
                guard scope == server.scope else { throw WanderError.authentication }
                let _: LiveReply = try await server.post("/api/live/stop", data: ["handle": handle.uuidString])
            } catch {
                warning = "Senden gestoppt. Die letzte Position kann noch bis zu zwei Minuten sichtbar sein."
            }
        }
    }
}

struct GroupView: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var live: LiveSharing
    @Environment(\.scenePhase) private var phase
    @State private var choice: WanderGroup?
    @State private var people: [GroupPosition] = []
    @State private var received = Date()
    @State private var error: String?
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        List {
            Section {
                if let group = live.audience {
                    Label(group.name, systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(WanderTheme.success)
                    if let time = live.sentAt {
                        LabeledContent("Zuletzt gesendet") { Text(time, style: .relative) }
                    } else { Text("Warte auf GPS …").foregroundStyle(WanderTheme.mutedText) }
                    Button("Freigabe beenden", role: .destructive) { live.stop() }.tint(WanderTheme.error)
                } else if !server.signedIn {
                    Text("Melde dich unter „Menü“ → „Server und Anmeldung“ an.")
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
            } header: { Text("Standort teilen") } footer: {
                Text("Nur die gewählte Gruppe sieht deinen letzten Standort. Eine Pause beendet die Freigabe. Die GPX-Datei bleibt auf dem iPhone.")
                    .foregroundStyle(WanderTheme.mutedText)
            }.wanderRow()
            if server.signedIn {
                Section("Live in meinen Gruppen") {
                    if let error { Text(error).foregroundStyle(WanderTheme.error) }
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let visible = people.filter { received.addingTimeInterval($0.remaining) > tick.date }
                        if visible.isEmpty {
                            Text("Keine aktuellen Positionen").foregroundStyle(WanderTheme.mutedText)
                        } else {
                            Map(position: $camera) {
                                ForEach(visible) { person in
                                    Marker(person.name, coordinate: .init(latitude: person.lat, longitude: person.lon))
                                        .tint(WanderTheme.position)
                                }
                            }.frame(height: 245).clipShape(RoundedRectangle(cornerRadius: 14))
                            ForEach(visible) { person in
                                Button {
                                    camera = .region(.init(center: .init(latitude: person.lat, longitude: person.lon),
                                                           latitudinalMeters: 800, longitudinalMeters: 800))
                                } label: {
                                    LabeledContent(person.name, value: "\(person.group) · ±\(Int(person.accuracy)) m")
                                }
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
            Button("Jetzt teilen") { Task { await live.start(group) } }
        } message: { _ in
            Text("Dein genauer Standort wird auch bei gesperrtem iPhone für bis zu 8 Stunden gesendet. Ohne Aktualisierung endet die Freigabe nach 2 Minuten.")
        }
        .task(id: phase == .active && server.signedIn) {
            people = []
            guard phase == .active, server.signedIn else { return }
            while !Task.isCancelled {
                let request = Date()
                do {
                    let result = try await server.positions()
                    guard !Task.isCancelled else { return }
                    received = request
                    people = result
                    error = nil
                } catch {
                    people = []
                    self.error = error.localizedDescription + " Für Live-Gruppen muss das Servermodul wanderlive installiert sein."
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
}
