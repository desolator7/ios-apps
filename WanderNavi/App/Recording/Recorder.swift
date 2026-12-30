import Combine
import CoreLocation
import Foundation

@MainActor
final class Recorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var current: Recording?
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var isRecording = false
    @Published private(set) var location: CLLocation?
    @Published var message: String?

    private let manager = CLLocationManager()
    private let store = RecordingStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("Aufzeichnungen"),
        exports: URL.temporaryDirectory.appendingPathComponent("WanderNavi-GPX")
    )
    private var waitingForPermission = false

    override init() {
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

    func start() {
        guard current == nil else { return }
        requestLocation()
    }

    func resume() {
        guard current != nil, !isRecording else { return }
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
                    current = try store.start(at: Date())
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

    func finish() {
        waitingForPermission = false
        pause()
        guard let current else { return }
        do {
            if let completed = try store.finish(current, at: Date()) {
                recordings.insert(completed, at: 0)
            } else {
                message = "Es gab noch keine GPS-Punkte zum Speichern."
            }
            self.current = nil
        } catch {
            message = "Abschluss fehlgeschlagen. Die Aufzeichnung bleibt pausiert. " + error.localizedDescription
        }
    }

    func delete(_ recording: Recording) {
        do {
            try store.delete(recording)
            recordings.removeAll { $0.id == recording.id }
        } catch {
            message = "Löschen fehlgeschlagen. " + error.localizedDescription
        }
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
                    try store.append(point, to: &current!)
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
