import SwiftUI

private struct DownloadState: View {
    let package: OfflinePackage
    var body: some View {
        VStack(alignment: .leading) {
            if !package.ready {
                ProgressView(value: Double(package.count), total: Double(max(1, package.total)))
            }
            let size = ByteCountFormatter.string(fromByteCount: Int64(package.bytes), countStyle: .file)
            Text(package.ready ? "Offline bereit · \(size)" : "\(package.count) / \(package.total) Kacheln · \(size)")
                .font(.caption).foregroundStyle(package.ready ? WanderTheme.success : WanderTheme.secondaryText)
        }
    }
}

struct PackageControls: View {
    @EnvironmentObject private var server: WanderServer
    @EnvironmentObject private var offline: OfflineStore
    let tour: Tour
    @State private var missing: Int?
    @State private var deleting = false

    private var package: OfflinePackage? {
        offline.packages.first { $0.id == tour.id && $0.tour.revision == tour.revision }
    }
    private var canDownload: Bool {
        offline.scope == server.scope && offline.downloadingID == nil
    }

    var body: some View {
        Group {
            if let package { DownloadState(package: package) }
            if offline.downloadingID == tour.id {
                Button("Download pausieren") { offline.cancel() }
            } else if package?.ready != true {
                Button(package == nil ? "Offline sichern" : "Download fortsetzen") {
                    Task { missing = await offline.plan(tour) }
                }.disabled(!canDownload)
            }
            if package != nil {
                Button("Offline-Paket entfernen", role: .destructive) { deleting = true }
                    .tint(WanderTheme.error).disabled(!canDownload)
            }
        }
        .buttonStyle(.bordered)
        .alert("Offline sichern?", isPresented: .init(get: { missing != nil }, set: { if !$0 { missing = nil } })) {
            Button("Laden") { Task { await offline.save(tour, server: server) } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\(missing ?? 0) neue Kacheln, höchstens 60 MiB je Paket. OpenTopoMap erhält die Kartenausschnitte. Eine ältere lokale Version dieser Tour wird ersetzt. Lass die App beim Laden geöffnet.")
        }
        .confirmationDialog("Lokale Kopie löschen?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) { Task { await offline.delete(tour) } }
        }
    }
}
