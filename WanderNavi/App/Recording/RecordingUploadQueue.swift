import Foundation

@MainActor
protocol RecordingUploadService: AnyObject {
    var scope: String? { get }
    var signedIn: Bool { get }
    func refresh() async throws
    func upload(gpx: Data, recordingID: UUID, assignment: RecordingUpload) async throws
}

@MainActor
protocol RecordingUploadArchive: AnyObject {
    var recordings: [Recording] { get }
    var transmitting: UUID? { get set }
    func gpx(for item: Recording) async throws -> Data
    func finishUpload(_ item: Recording, status: RecordingUpload.Status) -> Bool
}

@MainActor
final class RecordingUploadQueue {
    enum Waiting: Equatable {
        case retry(String)
        case authentication(String)
    }

    private(set) var waiting: Waiting?
    private let retryAfter: Duration
    private var timer: Task<Void, Never>?
    private var running = false
    private var requested = false

    init(retryAfter: Duration = .seconds(90)) {
        self.retryAfter = retryAfter
    }

    // Connectivity, foreground and sign-in events can coincide. Drain one queue at a time.
    func run(_ archive: RecordingUploadArchive, using server: RecordingUploadService) async {
        guard !running else { requested = true; return }
        timer?.cancel()
        timer = nil
        guard let scope = server.scope, archive.recordings.contains(where: { $0.pendingUpload(for: scope) != nil }) else {
            waiting = nil
            return
        }
        if waiting == .authentication(scope), !server.signedIn { return }
        waiting = nil
        running = true
        defer {
            archive.transmitting = nil
            running = false
            if requested, waiting != .retry(scope) || server.scope != scope {
                Task { await run(archive, using: server) }
            }
            requested = false
        }

        // After an offline launch only the last account is known. Verify the session first.
        if !server.signedIn {
            do { try await server.refresh() }
            catch {
                _ = suspendIfNeeded(error, for: scope, archive: archive, server: server)
                return
            }
        }
        for item in archive.recordings {
            guard !Task.isCancelled, server.scope == scope, server.signedIn else { return }
            guard let upload = item.pendingUpload(for: scope), archive.recordings.contains(item) else { continue }
            archive.transmitting = item.id
            let status: RecordingUpload.Status
            do {
                let data = try await archive.gpx(for: item)
                guard !Task.isCancelled, server.scope == scope, server.signedIn else { return }
                try await server.upload(gpx: data, recordingID: item.id, assignment: upload)
                status = .uploaded
            } catch {
                if suspendIfNeeded(error, for: scope, archive: archive, server: server) { return }
                // Never silently change the approved revision or occupied visit.
                status = .review(error.localizedDescription)
            }
            guard server.scope == scope, archive.finishUpload(item, status: status) else { return }
        }
    }

    private func suspendIfNeeded(_ error: Error, for scope: String, archive: RecordingUploadArchive,
                                 server: RecordingUploadService) -> Bool {
        guard server.scope == scope else { return true }
        switch error {
        case WanderError.authentication, WanderError.http(401, _):
            // Losing the session also cancels the foreground task that observed it.
            waiting = .authentication(scope)
            return true
        case is CancellationError: return true
        case let error as URLError where error.code == .cancelled: return true
        case WanderError.http(500...599, _): break
        case let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut,
            .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed].contains(error.code):
            break
        default: return Task.isCancelled
        }
        // The server can recover without a change of network interface.
        waiting = .retry(scope)
        timer = Task { [weak self, weak archive, weak server, retryAfter] in
            do { try await Task.sleep(for: retryAfter) } catch { return }
            guard !Task.isCancelled, let self, let archive, let server, server.scope == scope else { return }
            self.timer = nil
            await self.run(archive, using: server)
        }
        return true
    }
}
