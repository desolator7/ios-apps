import SwiftUI
import UIKit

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
        let gps = Recorder(server: api)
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

struct Home: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var live: LiveSharing
    @Environment(\.scenePhase) private var phase
    @State private var connection = false

    var body: some View {
        Dashboard(connection: $connection)
            .id(server.scope ?? "local")
            .sheet(isPresented: $connection) {
                NavigationStack {
                    ServerSettings(server: server)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { connection = false } } }
                }
            }
            .sheet(item: $recorder.finished) { item in RecordingFinish(summary: item, navigation: recorder.finishedNavigation) }
            .task(id: [server.scope, server.signedIn ? "in" : nil, phase == .active ? "active" : nil]) {
                if phase == .active { await recorder.retryPending(using: server) }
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
