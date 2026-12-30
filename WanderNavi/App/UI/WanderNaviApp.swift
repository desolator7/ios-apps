import SwiftUI
import CoreLocation
import UIKit

// Keep the PWA palette in sRGB. UIKit resolves these colors again on an appearance change.
enum WanderTheme {
    private static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat(value >> 16) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in rgb(traits.userInterfaceStyle == .dark ? dark : light) })
    }

    private static let nightRGB: UInt32 = 0x101921
    private static let paperRGB: UInt32 = 0xfffdf5
    private static let goldRGB: UInt32 = 0xffc327
    static let night = Color(uiColor: rgb(nightRGB))
    static let paper = Color(uiColor: rgb(paperRGB))
    static let gold = Color(uiColor: rgb(goldRGB))
    static let background = adaptive(light: paperRGB, dark: nightRGB)
    static let bar = adaptive(light: 0xffffff, dark: 0x101c25)
    static let surface = adaptive(light: 0xffffff, dark: 0x192b36)
    static let control = adaptive(light: 0xf1eddf, dark: 0x253947)
    static let panel = adaptive(light: 0xfff7df, dark: 0x14232d)
    static let accent = adaptive(light: 0x734e00, dark: goldRGB)
    static let text = adaptive(light: nightRGB, dark: paperRGB)
    static let secondaryText = adaptive(light: 0x405560, dark: 0xc9d6dd)
    static let mutedText = adaptive(light: 0x52616a, dark: 0xa6b9c3)
    static let border = adaptive(light: 0xc3cdd0, dark: 0x415965)
    static let success = adaptive(light: 0x14633e, dark: 0x72dfa4)
    static let warning = adaptive(light: 0x8b4700, dark: 0xffb56b)
    static let error = adaptive(light: 0xad2431, dark: 0xff8686)

    // Map symbols keep their identity on both Apple Maps and light offline tiles.
    static let routeOutline = Color(uiColor: rgb(0x172734))
    static let track = Color(uiColor: rgb(0xee4163))
    static let waypoint = Color(uiColor: rgb(0x193849))
    static let position = Color(uiColor: rgb(0x1676eb))
    static let mapStart = Color(uiColor: rgb(0x168c64))
    static let mapGoal = Color(uiColor: rgb(0xb42a50))
}

extension View {
    func wanderScreen() -> some View {
        foregroundStyle(WanderTheme.text)
            .background(WanderTheme.background)
            .toolbarBackground(WanderTheme.bar, for: .navigationBar, .tabBar)
            .toolbarBackground(.visible, for: .navigationBar, .tabBar)
    }

    func wanderList() -> some View {
        scrollContentBackground(.hidden).wanderScreen()
    }

    func wanderRow() -> some View {
        listRowBackground(WanderTheme.surface).listRowSeparatorTint(WanderTheme.border)
    }

    func wanderPanel() -> some View {
        background(WanderTheme.panel)
            .overlay(alignment: .top) { WanderTheme.gold.frame(height: 2).allowsHitTesting(false) }
    }

    func wanderPrimaryButton() -> some View {
        buttonStyle(.borderedProminent).tint(WanderTheme.gold).foregroundStyle(WanderTheme.night)
    }
}

@main
@MainActor
struct WanderNaviApp: App {
    @StateObject private var server: WanderServer
    @StateObject private var recorder: Recorder
    @StateObject private var live: LiveSharing
    @StateObject private var offline = OfflineStore()

    init() {
        let segments = UISegmentedControl.appearance()
        segments.backgroundColor = UIColor(WanderTheme.control)
        segments.selectedSegmentTintColor = UIColor(WanderTheme.gold)
        segments.setTitleTextAttributes([.foregroundColor: UIColor(WanderTheme.text)], for: .normal)
        segments.setTitleTextAttributes([.foregroundColor: UIColor(WanderTheme.night)], for: .selected)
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
                .tint(WanderTheme.accent)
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
            Text(label).font(.caption).foregroundStyle(WanderTheme.secondaryText)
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
                    .controlSize(.large).background(WanderTheme.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(WanderTheme.border).allowsHitTesting(false) }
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
                        if ready && useTopo { Image(systemName: "arrow.down.circle.fill").foregroundStyle(WanderTheme.success) }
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
                        }.font(.caption).foregroundStyle(offCourse ? WanderTheme.warning : WanderTheme.secondaryText)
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
                                if !recorder.isRecording { Text("Pausiert").foregroundStyle(WanderTheme.warning) }
                                else if let fix = recorder.location, tick.date.timeIntervalSince(fix.timestamp) < 30 {
                                    Text("GPS ±\(Int(fix.horizontalAccuracy)) m").foregroundStyle(WanderTheme.success)
                                } else { Text("Warte auf GPS …").foregroundStyle(WanderTheme.mutedText) }
                                Spacer()
                                if let group = live.audience {
                                    Button("Teilen beenden · \(group.name)") { live.stop() }.tint(WanderTheme.error)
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
                        }.tint(WanderTheme.error)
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
                    .wanderPrimaryButton().controlSize(.large)
                }
            }.padding().frame(maxWidth: .infinity).wanderPanel()
        }
        .wanderScreen()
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
