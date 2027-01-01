import Foundation
import XCTest
@testable import WanderCore

final class SharedTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent("shared/\(name).json"))
    }

    func testSharedRoute() throws {
        let data = try fixture("route")
        let tour = try JSONDecoder().decode(Tour.self, from: data)
        let path = Course(tour.lines, durations: tour.segmentDurations, total: tour.duration, stops: tour.waypoints)
        XCTAssertEqual(path.length, 3335.85, accuracy: 0.01)
        XCTAssertEqual(path.remaining(at: 1111.95), 800, accuracy: 0.1)
        XCTAssertEqual(path.next(after: 0)?.1, "Hütte")
        XCTAssertEqual(tour.photoInfo["/api/assets/10"]?.photoID, 5)
        XCTAssertEqual(tour.visits.first?.id, 4)
        XCTAssertGreaterThan(try XCTUnwrap(path.project(lat: 0, lon: 0.03, previous: nil)).offset, 1100)
        XCTAssertEqual(try OfflineTile.corridor(tour).first?.z, 12)
    }

    private struct Maintenance: Decodable {
        struct Photo: Decodable {
            let id, photoId: Int
            let lon, lat: Double
        }

        struct Goal: Decodable {
            let id, categoryId: Int
            let goal: String
            let done: Bool

            func place() throws -> MapPlace {
                let values: [String: Any] = [
                    "id": id, "name": id == 2 ? "Winter" : "Sommer", "description": "", "location": "",
                    "category": "Wandern", "category_id": categoryId, "goal": goal, "primary": "stamp",
                    "values": ["stamp": done], "color": "#fff", "icon": "star", "lat": 51, "lon": 10,
                    "version": 1, "visibility": "private", "editable": true, "photos": [], "photo_info": [:]
                ]
                let data = try JSONSerialization.data(withJSONObject: values)
                return try JSONDecoder().decode(MapPlace.self, from: data)
            }
        }

        let heights: [Double?]
        let ascent: Double
        let statuses: [Int]
        let results: [String]
        let photos: [Photo]
        let markerIDs: [Int]
        let goals: [Goal]
        let openIDs: [Int]
    }

    private func maintenance() throws -> Maintenance {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Maintenance.self, from: fixture("maintenance"))
    }

    func testSharedMissingHeight() throws {
        let input = try maintenance()
        let start = Date(timeIntervalSince1970: 0)
        var track = Recording(startedAt: start)
        for (index, height) in input.heights.enumerated() {
            track.append(TrackPoint(latitude: 51, longitude: 10 + Double(index) / 1000, altitude: height,
                                    time: start.addingTimeInterval(Double(index) * 5)))
        }
        XCTAssertEqual(track.pointCount, input.heights.count)
        XCTAssertEqual(track.ascent, input.ascent)
    }

    func testSharedMarkerPositions() throws {
        let input = try maintenance()
        let photos = input.photos.reversed().map { p in
            PhotoInfo(id: p.id, photoID: p.photoId, own: true, takenAt: nil,
                      position: PhotoPosition(lat: p.lat, lon: p.lon, source: p.id == 1 ? "place" : "waypoint"),
                      assigned: nil, removable: true, distance: nil)
        }
        XCTAssertEqual(PhotoMarkers.distinct(photos).map(\.id), input.markerIDs)
    }

    func testSharedOpenGoals() throws {
        let input = try maintenance()
        var places = try input.goals.map { try $0.place() }
        var settings = ExplorerSettings()
        settings.stamps = "Offen"
        XCTAssertEqual(settings.matchingPlaces(places).map(\.id), input.openIDs)
        settings.placeQuery = "Winter"
        XCTAssertTrue(settings.matchingPlaces(places).isEmpty)
        settings.stamps = "Offene Standorte"
        XCTAssertEqual(settings.matchingPlaces(places).map(\.id), [2])
        settings.placeQuery = ""
        settings.stamps = "Gesammelt"
        XCTAssertEqual(settings.matchingPlaces(places).map(\.id), [1, 8])
        places.append(try Maintenance.Goal(id: 9, categoryId: 6, goal: "A", done: false).place())
        settings.stamps = "Offen"
        XCTAssertEqual(settings.matchingPlaces(places).map(\.id), input.openIDs + [9])
    }

    @MainActor
    func testSharedUploadRecovery() async throws {
        let input = try maintenance()
        let scope = "https://wander.example.org#4"
        let tour = try JSONDecoder().decode(Tour.self, from: fixture("route"))
        let target = try XCTUnwrap(RecordingTour(tour, scope: scope))
        var item = Recording(startedAt: Date(timeIntervalSince1970: 0))
        item.finish(at: Date(timeIntervalSince1970: 60))
        item.upload = try RecordingUpload(target: target, visitID: nil, day: item.day)
        XCTAssertEqual(input.statuses.count, input.results.count)
        let cases = Array(zip(input.statuses, input.results)) + [(0, "retry"), (500, "retry"), (599, "retry")]
        for (status, expected) in cases {
            let client = UploadScenario(item, scope: scope, status: status)
            let queue = RecordingUploadQueue(retryAfter: .milliseconds(5))
            await queue.run(client, using: client)
            XCTAssertNil(client.transmitting)
            switch expected {
            case "retry":
                XCTAssertEqual(queue.waiting, .retry(scope))
                XCTAssertEqual(client.recordings[0].pendingUpload(for: scope), item.upload)
                let done = expectation(description: "Retry after \(status)")
                client.status = 200
                client.finished = { done.fulfill() }
                await fulfillment(of: [done], timeout: 2)
            case "auth":
                XCTAssertEqual(queue.waiting, .authentication(scope))
                await queue.run(client, using: client)
                XCTAssertEqual(client.requests.count, 1)
                XCTAssertEqual(client.refreshCount, 0)
                client.signedIn = true
                client.status = 200
                await queue.run(client, using: client)
            case "review":
                XCTAssertEqual(client.recordings[0].upload?.status, .review("Konflikt"))
                await queue.run(client, using: client)
                XCTAssertEqual(client.requests, [item.id])
                continue
            case "uploaded": break
            default: XCTFail("Unknown outcome: \(expected)")
            }
            XCTAssertEqual(client.recordings[0].upload?.status, .uploaded)
            XCTAssertEqual(client.requests, expected == "uploaded" ? [item.id] : [item.id, item.id])
            XCTAssertNil(queue.waiting)
        }
        let switched = UploadScenario(item, scope: scope, status: 200)
        switched.changeAccount = true
        await RecordingUploadQueue().run(switched, using: switched)
        XCTAssertTrue(switched.requests.isEmpty)
        XCTAssertEqual(switched.recordings[0].upload, item.upload)
    }
}

@MainActor
private final class UploadScenario: RecordingUploadService, RecordingUploadArchive {
    var scope: String?
    var signedIn = true
    var status: Int
    var recordings: [Recording]
    var transmitting: UUID?
    var requests: [UUID] = []
    var refreshCount = 0
    var changeAccount = false
    var finished: (() -> Void)?

    init(_ item: Recording, scope: String, status: Int) {
        self.scope = scope
        self.status = status
        recordings = [item]
    }

    func refresh() async throws { refreshCount += 1 }

    func gpx(for item: Recording) async throws -> Data {
        if changeAccount { scope = "https://wander.example.org#5" }
        return Data("<gpx/>".utf8)
    }

    func upload(gpx: Data, recordingID: UUID, assignment: RecordingUpload) async throws {
        XCTAssertEqual(assignment, recordings[0].upload)
        XCTAssertEqual(transmitting, recordingID)
        requests.append(recordingID)
        if status == 0 { throw URLError(.timedOut) }
        if status == 401 {
            signedIn = false
            throw WanderError.authentication
        }
        if status != 200 { throw WanderError.http(status, "Konflikt") }
    }

    func finishUpload(_ item: Recording, status: RecordingUpload.Status) -> Bool {
        recordings[0].upload?.status = status
        finished?()
        return true
    }
}
