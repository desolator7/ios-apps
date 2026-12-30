import Combine
import CoreLocation
import Foundation
import Network

@MainActor
final class Recorder: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var current: Recording?
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var isRecording = false
    @Published private(set) var location: CLLocation?
    @Published var message: String?
    @Published var finished: Recording?
    private(set) var finishedNavigation = false
    @Published private(set) var transmitting: UUID?

    private let manager = CLLocationManager()
    private let store = RecordingStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("Aufzeichnungen"),
        exports: URL.temporaryDirectory.appendingPathComponent("WanderNavi-GPX")
    )
    private var waitingForPermission = false
    private var startTour: RecordingTour?
    private var syncing = false
    private var retryRequested = false
    private var connectionMonitor: NWPathMonitor?
    private var delayedRetry: Task<Void, Never>?

    private weak var routingServer: WanderServer?
    private var routingTask: Task<Void, Never>?
    @Published private(set) var routing = false
    @Published private(set) var closing = false

    init(server: WanderServer) {
        routingServer = server
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        do {
            try store.prepare()
            current = try store.recover()
            if current != nil {
                message = "Aufzeichnung wiederhergestellt. Du kannst sie fortsetzen oder beenden."
            }
            recordings = try store.history()
        } catch {
            message = "Aufzeichnungen konnten nicht vollständig geladen werden. " + error.localizedDescription
        }
    }

    func setSharing(_ enabled: Bool) {
        manager.distanceFilter = enabled ? kCLDistanceFilterNone : 5
    }

    func start(tour: Tour?, scope: String?) {
        guard current == nil, !waitingForPermission else { return }
        startTour = tour.flatMap { RecordingTour($0, scope: scope) }
        requestLocation()
    }

    func resume() {
        guard current != nil, !isRecording, !closing else { return }
        requestLocation()
    }

    private func requestLocation() {
        waitingForPermission = false
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            guard manager.accuracyAuthorization == .fullAccuracy else {
                message = "Bitte aktiviere „Genauer Standort“ für WanderNavi in den iPhone-Einstellungen."
                return
            }
            do {
                if current != nil {
                    try store.resume(&current!, at: Date())
                } else {
                    current = try store.start(at: Date(), tour: startTour, scope: routingServer?.scope)
                    startTour = nil
                }
                message = nil
                location = nil
                isRecording = true
                manager.allowsBackgroundLocationUpdates = true
                manager.startUpdatingLocation()
            } catch {
                message = "Aufzeichnung konnte nicht starten. " + error.localizedDescription
            }
        default:
            message = "Bitte erlaube den Standortzugriff beim Verwenden der App in den iPhone-Einstellungen."
        }
    }

    private func stopUpdates() {
        waitingForPermission = false
        isRecording = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        location = nil
    }

    func pause() {
        guard isRecording, current != nil else { return }
        stopUpdates()
        let date = Date()
        do {
            try store.pause(&current!, at: date)
        } catch {
            current?.pause(at: date)
            message = "Aufzeichnung pausiert. Die Pausenzeit konnte nicht gespeichert werden."
        }
    }

    private func route(_ gap: RecordingGap, for item: Recording) {
        guard let server = routingServer, server.signedIn,
              (item.originScope ?? item.startedTour?.scope) == server.scope else { return }
        routing = true
        routingTask = Task {
            defer { routing = false; routingTask = nil }
            guard current?.id == item.id, server.scope == (item.originScope ?? item.startedTour?.scope) else { return }
            // The straight connection is already durable, including during network failures.
            guard let result: RecordingGap.Response = try? await server.post(
                "/api/route", data: gap.request(activity: item.startedTour?.activity)
            ), let route = gap.routed(result), current?.id == item.id else { return }
            do { try store.route(route, in: &current!) }
            catch { message = "Die Route konnte nicht gespeichert werden. Die Luftlinie bleibt erhalten." }
        }
    }

    func finish(navigation: Bool) {
        guard !closing else { return }
        waitingForPermission = false
        pause()
        if let routingTask {
            closing = true
            Task {
                await routingTask.value
                closing = false
                finish(navigation: navigation)
            }
            return
        }
        guard let current else { return }
        do {
            if let completed = try store.finish(current, at: Date()) {
                recordings.insert(completed, at: 0)
                // Archive before presenting choices. An interrupted sheet cannot lose a track.
                finishedNavigation = navigation
                finished = completed
            } else {
                message = "Es gab noch keine GPS-Punkte zum Speichern."
            }
            self.current = nil
        } catch {
            message = "Abschluss fehlgeschlagen. Die Aufzeichnung bleibt pausiert. " + error.localizedDescription
        }
    }

    @discardableResult
    func delete(_ recording: Recording) -> Bool {
        guard transmitting != recording.id else { return false }
        do {
            try store.delete(recording)
            recordings.removeAll { $0.id == recording.id }
            return true
        } catch {
            message = "Löschen fehlgeschlagen. " + error.localizedDescription
            return false
        }
    }

    func assign(_ summary: Recording, to target: RecordingTour?, visitID: Int?, using server: WanderServer) throws {
        guard let index = recordings.firstIndex(of: summary), summary.id != transmitting,
              summary.upload?.status != .uploaded else {
            throw WanderError.message("Öffne die Aufzeichnung erneut, um ihren aktuellen Status zu sehen.")
        }
        var item = summary
        if let target {
            guard target.scope == server.scope, server.userID != nil, summary.canUpload else {
                throw WanderError.message("Bitte prüfe die Aufzeichnung und das angemeldete Konto.")
            }
            item.upload = try RecordingUpload(target: target, visitID: visitID, day: item.day)
        } else {
            item.upload = nil
        }
        item.startedTour = nil
        try store.update(item)
        recordings[index] = item
        Task { await retryPending(using: server) }
    }

    // Connectivity, foreground, and sign-in events can coincide. Drain one queue at a time.
    func retryPending(using server: WanderServer) async {
        guard !syncing else { retryRequested = true; return }
        syncing = true
        delayedRetry?.cancel()
        delayedRetry = nil
        defer {
            transmitting = nil
            syncing = false
            if retryRequested {
                retryRequested = false
                Task { await retryPending(using: server) }
            }
        }
        guard let scope = server.scope, server.userID != nil,
              recordings.contains(where: { $0.pendingUpload(for: scope) != nil }) else {
            stopMonitoring()
            return
        }
        // After an offline launch only the last account is known. Verify the session first.
        if server.session == nil {
            do { try await server.refresh() }
            catch is URLError { waitForNetwork(using: server); return }
            catch { stopMonitoring(); return }
        }
        guard server.signedIn, server.scope == scope else { stopMonitoring(); return }
        for item in recordings {
            guard let upload = item.pendingUpload(for: scope), recordings.contains(item) else { continue }
            guard !Task.isCancelled, server.scope == scope, server.signedIn else { return }
            transmitting = item.id
            var result = item
            do {
                let data = try await Task.detached(priority: .utility) { [store] in
                    try store.load(item).gpx()
                }.value
                try Task.checkCancellation()
                try await server.upload(gpx: data, recordingID: item.id, assignment: upload)
                result.upload?.status = .uploaded
            } catch is CancellationError {
                return
            } catch WanderError.authentication {
                stopMonitoring()
                return
            } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut,
                .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed].contains(error.code) {
                waitForNetwork(using: server)
                return
            } catch {
                guard !Task.isCancelled, server.scope == scope else { return }
                // In particular, never silently change the approved revision or occupied visit.
                result.upload?.status = .review(error.localizedDescription)
            }
            guard let index = recordings.firstIndex(of: item) else { continue }
            do {
                try store.update(result)
                recordings[index] = result
            } catch {
                message = "Der Übertragungsstatus konnte nicht gespeichert werden. Die GPX bleibt auf dem iPhone."
                return
            }
        }
        stopMonitoring()
    }

    private func waitForNetwork(using server: WanderServer) {
        if connectionMonitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self, weak server] path in
                guard path.status == .satisfied else { return }
                Task { @MainActor in
                    if let server { await self?.retryPending(using: server) }
                }
            }
            monitor.start(queue: DispatchQueue(label: "WanderNavi.GPX"))
            connectionMonitor = monitor
        }
        // A server can become reachable again without any change of network interface.
        delayedRetry = Task { [weak self, weak server] in
            do { try await Task.sleep(for: .seconds(90)) } catch { return }
            guard !Task.isCancelled, let self, let server, connectionMonitor?.currentPath.status == .satisfied else { return }
            delayedRetry = nil
            await retryPending(using: server)
        }
    }

    private func stopMonitoring() {
        connectionMonitor?.cancel()
        connectionMonitor = nil
    }

    func load(_ recording: Recording) -> Recording? {
        do {
            return try store.load(recording)
        } catch {
            message = "Die Aufzeichnung konnte nicht gelesen werden. " + error.localizedDescription
            return nil
        }
    }

    func export(_ recording: Recording) -> URL? {
        do {
            return try store.export(recording)
        } catch {
            message = "GPX-Export fehlgeschlagen. " + error.localizedDescription
            return nil
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if waitingForPermission, manager.authorizationStatus != .notDetermined {
            requestLocation()
        } else if isRecording {
            let allowed = manager.authorizationStatus == .authorizedAlways ||
                manager.authorizationStatus == .authorizedWhenInUse
            if !allowed || manager.accuracyAuthorization != .fullAccuracy {
                pause()
                message = "Aufzeichnung pausiert. Der genaue Standort ist nicht mehr freigegeben."
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isRecording, current != nil else { return }
        let now = Date()
        for fix in locations where (0...50).contains(fix.horizontalAccuracy) {
            let point = TrackPoint(
                latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                altitude: fix.verticalAccuracy >= 0 ? fix.altitude : nil, time: fix.timestamp
            )
            guard current?.isFresh(point, at: now, after: location?.timestamp) == true else { continue }
            do {
                if manager.distanceFilter != kCLDistanceFilterNone || current?.shouldSample(point) == true {
                    let interrupted = current?.interrupted == true
                    try store.append(point, to: &current!)
                    if interrupted, let item = current, let gap = item.gaps.last, gap.end == point {
                        route(gap, for: item)
                    }
                }
                location = fix
            } catch {
                pause()
                message = "Speichern fehlgeschlagen. Die Aufzeichnung wurde pausiert. " + error.localizedDescription
                return
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard isRecording else { return }
        if (error as? CLError)?.code == .locationUnknown { return }
        pause()
        message = "GPS-Aufzeichnung pausiert. " + error.localizedDescription
    }
}
