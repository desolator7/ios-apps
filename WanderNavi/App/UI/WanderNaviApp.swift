import SwiftUI
import CoreLocation

@main
@MainActor
struct WanderNaviApp: App {
    @StateObject private var server: WanderServer
    @StateObject private var recorder: Recorder
    @StateObject private var live: LiveSharing
    @StateObject private var offline = OfflineStore()

    init() {
        let api = WanderServer()
        let gps = Recorder()
        _server = StateObject(wrappedValue: api)
        _recorder = StateObject(wrappedValue: gps)
        _live = StateObject(wrappedValue: LiveSharing(recorder: gps, server: api))
    }

    var body: some Scene {
        WindowGroup {
            Home()
                .environmentObject(server)
                .environmentObject(recorder)
                .environmentObject(live)
                .environmentObject(offline)
                .tint(Color(uiColor: .systemTeal))
        }
    }
}

enum Tab { case map, tours, archive, server }

struct Home: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var live: LiveSharing
    @State private var tab = Tab.map
    @State private var tour: Tour?
    @State private var loadError: String?
    @AppStorage("lastRoute") private var lastRoute = ""

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                Dashboard(tour: $tour, tab: $tab)
            }
            .id("map-" + (server.scope ?? ""))
            .tabItem { Label("Karte", systemImage: "map") }.tag(Tab.map)
            NavigationStack {
                Library(tab: $tab, loadError: $loadError) { route in
                    tour = route
                    tab = .map
                }
            }
            .id("tours-" + (server.scope ?? ""))
            .tabItem { Label("Touren", systemImage: "mountain.2") }.tag(Tab.tours)
            NavigationStack { ArchiveView() }
                .id("archive-" + (server.scope ?? ""))
                .tabItem { Label("GPX", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                .tag(Tab.archive)
            NavigationStack { ServerSettings(server: server) }
                .tabItem { Label("Server", systemImage: "person.crop.circle") }.tag(Tab.server)
        }
        .task {
            guard server.origin != nil else { return }
            do { try await server.refresh() } catch { loadError = error.localizedDescription }
        }
        .task(id: server.scope) {
            let scope = server.scope
            await offline.select(scope: scope)
            guard !Task.isCancelled, let scope, tour == nil else { return }
            tour = offline.packages.first { "\(scope)/\($0.id)/\($0.tour.revision)" == lastRoute }?.tour
        }
        .onChange(of: server.scope) { _, _ in
            tour = nil
            loadError = nil
            lastRoute = ""
        }
        .onChange(of: tour.map { "\($0.id)/\($0.revision)" }) { _, _ in
            if let scope = server.scope, let tour {
                lastRoute = "\(scope)/\(tour.id)/\(tour.revision)"
            } else { lastRoute = "" }
        }
        .alert("WanderNavi", isPresented: .init(get: {
            recorder.message != nil || offline.message != nil || live.warning != nil
        }, set: { showing in
            if !showing { recorder.message = nil; offline.message = nil; live.warning = nil }
        })) { Button("OK") {} } message: {
            Text([recorder.message, offline.message, live.warning].compactMap { $0 }.joined(separator: "\n"))
        }
    }
}

enum Units {
    static func km(_ meters: Double) -> String {
        (meters / 1000).formatted(.number.precision(.fractionLength(2))) + " km"
    }

    static func time(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

struct Metrics: View {
    let distance: Double
    let seconds: Double
    let ascent: Double

    var body: some View {
        HStack {
            value(Units.km(distance), "Strecke")
            Spacer()
            value(Units.time(seconds), "Dauer")
            Spacer()
            value("\(Int(ascent.rounded())) m", "Aufstieg")
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }

    private func value(_ number: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(number).font(.headline)
        }.accessibilityElement(children: .combine)
    }
}

struct Dashboard: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var live: LiveSharing
    @EnvironmentObject private var offline: OfflineStore
    @Binding var tour: Tour?
    @Binding var tab: Tab
    @State private var center = 0
    @State private var stop = false
    @State private var useTopo = true
    @State private var course = Course([])
    @State private var along: Double?
    @State private var offCourse = false
    @AppStorage("courseSession") private var session = ""
    @AppStorage("courseDistance") private var distance = 0.0

    private var courseSession: String {
        guard let id = recorder.current?.id, let scope = server.scope, let tour else { return "" }
        return "\(scope)/\(tour.id)/\(tour.revision)/\(id)"
    }

    private var ready: Bool {
        guard let tour, offline.scope == server.scope else { return false }
        return offline.packages.contains { $0.id == tour.id && $0.tour.revision == tour.revision && $0.ready }
    }

    var body: some View {
        VStack(spacing: 0) {
            TrailMap(tour: tour, recording: recorder.current,
                     tiles: ready && useTopo ? tour.flatMap { offline.overlay(for: $0) } : nil,
                     centerRequest: center)
                .overlay(alignment: .topTrailing) {
                    VStack(spacing: 12) {
                        Button { center += 1 } label: { Label("Zentrieren", systemImage: "location.fill") }
                        if ready {
                            Button { useTopo.toggle() } label: {
                                Label(useTopo ? "Apple Karten" : "Offline-Karte", systemImage: useTopo ? "network" : "square.stack.3d.up")
                            }
                        }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                    .controlSize(.large).background(.regularMaterial, in: Capsule())
                    .padding(.trailing, 12).padding(.top, 56)
                }
            if ready && useTopo {
                Link("OpenTopoMap (CC BY-SA 3.0) · © OpenStreetMap, SRTM",
                     destination: URL(string: "https://opentopomap.org/about")!)
                    .font(.caption2).padding(.vertical, 4)
            }
            VStack(spacing: 12) {
                if let tour {
                    HStack {
                        Text(tour.name).font(.headline).lineLimit(1)
                        if ready && useTopo { Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green) }
                        Spacer()
                        Button("Schließen", systemImage: "xmark.circle.fill") { self.tour = nil }.labelStyle(.iconOnly)
                    }
                    if course.length > 0 {
                        let fraction = min(1, (along ?? 0) / course.length)
                        ProgressView(value: fraction)
                        HStack {
                            Text(offCourse ? "Abseits der Route" : "\(Units.km(course.length * (1 - fraction))) übrig")
                            Spacer()
                            Text("Plan · \(Units.time(tour.duration * (1 - fraction)))")
                        }.font(.caption).foregroundStyle(offCourse ? Color.orange : Color.secondary)
                    }
                } else if recorder.current == nil {
                    Button { tab = server.origin == nil ? .server : .tours } label: {
                        Label(server.origin == nil ? "WanderNavi verbinden" : "Tour auswählen", systemImage: "mountain.2")
                    }
                }
                if let active = recorder.current {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        VStack(spacing: 8) {
                            Metrics(distance: active.distance, seconds: active.duration(at: tick.date), ascent: active.ascent)
                            HStack {
                                if !recorder.isRecording { Text("Pausiert") }
                                else if let fix = recorder.location, tick.date.timeIntervalSince(fix.timestamp) < 30 {
                                    Text("GPS ±\(Int(fix.horizontalAccuracy)) m")
                                } else { Text("Warte auf GPS …") }
                                Spacer()
                                if let group = live.audience {
                                    Button("Teilen beenden · \(group.name)") { live.stop() }.tint(.red)
                                } else {
                                    NavigationLink("Live teilen") { GroupView() }
                                }
                            }.font(.subheadline)
                        }
                    }
                    HStack {
                        Button {
                            if recorder.isRecording { recorder.pause() } else { recorder.resume() }
                        } label: {
                            Label(recorder.isRecording ? "Pause" : "Weiter",
                                  systemImage: recorder.isRecording ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
                        }
                        Button(role: .destructive) { stop = true } label: {
                            Label("Beenden", systemImage: "stop.fill").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    .confirmationDialog("Aufzeichnung beenden?", isPresented: $stop, titleVisibility: .visible) {
                        Button("Beenden und speichern") { recorder.finish() }
                    } message: { Text("Die Freigabe endet. Aufzeichnungen mit GPS-Punkten findest du unter GPX.") }
                } else {
                    Button { recorder.start() } label: {
                        Label("Aufzeichnung starten", systemImage: "record.circle").font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(Color(red: 1, green: 0.76, blue: 0.15))
                    .foregroundStyle(.black).controlSize(.large)
                }
            }.padding()
        }
        .navigationTitle("WanderNavi").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink { GeoExplorer() } label: { Label("Orte & Wege", systemImage: "magnifyingglass") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { GroupView() } label: {
                    Label("Live-Gruppe", systemImage: live.audience == nil ? "person.2" : "antenna.radiowaves.left.and.right")
                }
            }
        }
        .onChange(of: tour.map { "\($0.id)-\($0.revision)" }, initial: true) { _, _ in
            useTopo = true
            course = Course(tour?.lines ?? [])
            along = !session.isEmpty && session == courseSession ? distance : nil
            offCourse = false
            locate(recorder.location)
        }
        .onChange(of: recorder.location) { _, fix in locate(fix) }
        .onChange(of: recorder.current?.id) { _, id in if id == nil { along = nil; offCourse = false; session = "" } }
    }

    private func locate(_ fix: CLLocation?) {
        guard let fix, let match = course.project(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                                                  previous: along) else { return }
        offCourse = match.offset > max(50, fix.horizontalAccuracy)
        if !offCourse {
            along = match.distance
            if session != courseSession || abs(distance - match.distance) > 5 {
                session = courseSession
                distance = match.distance
            }
        }
    }
}
