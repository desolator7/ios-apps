import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import WanderCore

final class RecordingTests: XCTestCase {
    let epoch = Date(timeIntervalSince1970: 1_767_225_600)

    private func point(_ time: Double, lat: Double = 51, altitude: Double? = nil) -> TrackPoint {
        TrackPoint(latitude: lat, longitude: 10, altitude: altitude, time: epoch.addingTimeInterval(time))
    }

    private func makeStore() throws -> RecordingStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let store = RecordingStore(
            directory: root.appendingPathComponent("tracks"),
            exports: root.appendingPathComponent("export")
        )
        try store.prepare()
        return store
    }

    func testRoutedRestartSurvivesJournalReplayAndArchive() throws {
        let store = try makeStore()
        var item = try store.start(at: epoch, scope: "server#42")
        try store.append(point(1), to: &item)
        var resumed = try XCTUnwrap(store.recover())
        XCTAssertEqual(resumed.originScope, "server#42")
        try store.resume(&resumed, at: epoch.addingTimeInterval(10))
        var again = try XCTUnwrap(store.recover())
        try store.resume(&again, at: epoch.addingTimeInterval(12))
        try store.append(point(11, lat: 51.01), to: &again)
        try store.append(point(13, lat: 51.001), to: &again)
        let gap = try XCTUnwrap(again.gaps.first)
        XCTAssertEqual(gap.index, 1)
        XCTAssertEqual(gap.request(activity: "bike")["activity"] as? String, "bike")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("shared/recovery.json"))
        let response = try JSONDecoder().decode(RecordingGap.Response.self, from: data)
        let routed = try XCTUnwrap(gap.routed(response))
        XCTAssertTrue(routed.metres > gap.metres)
        try store.route(routed, in: &again)
        XCTAssertEqual(try store.recover()?.gaps, [routed])
        let summary = try XCTUnwrap(store.finish(again, at: epoch.addingTimeInterval(15)))
        XCTAssertTrue(summary.canUpload)
        let loaded = try store.load(summary)
        XCTAssertEqual(loaded.gaps, [routed])
        XCTAssertEqual(loaded.pointCount, 2)
        XCTAssertEqual(loaded.distance, 0)
        XCTAssertEqual(loaded.totalDistance, routed.metres)
        XCTAssertTrue(String(decoding: loaded.gpx(), as: UTF8.self).contains("geschätzt · Valhalla"))
    }

    func testManualPauseAndLossOfSignalNeverCreateEstimates() throws {
        let store = try makeStore()
        var item = try store.start(at: epoch)
        try store.append(point(1), to: &item)
        try store.pause(&item, at: epoch.addingTimeInterval(3))
        var resumed = try XCTUnwrap(store.recover())
        try store.resume(&resumed, at: epoch.addingTimeInterval(10))
        try store.append(point(11, lat: 52), to: &resumed)
        try store.append(point(200, lat: 53), to: &resumed)
        XCTAssertTrue(resumed.gaps.isEmpty)
        XCTAssertEqual(try store.recover()?.gaps, [])
        XCTAssertEqual(resumed.segments.count, 3)
    }

    func testInvalidRouteKeepsStraightConnection() {
        let gap = RecordingGap(index: 1, start: point(1), end: point(9, lat: 51.001))
        XCTAssertNil(gap.routed(.init(segments: [])))
        XCTAssertNil(gap.routed(.init(segments: [.init(mode: "straight", points: gap.line)])))
        XCTAssertNil(gap.routed(.init(segments: [.init(mode: "snap", points: gap.line.reversed())])))
        XCTAssertEqual(gap.source, "Luftlinie")
    }

    func testPauseAndSignalGapsDontBridgeDistanceOrElevation() {
        var item = Recording(startedAt: epoch)
        item.append(point(0, altitude: 10))
        item.append(point(5, lat: 51.001, altitude: 13))
        item.append(point(10, lat: 51.002, altitude: 16))
        item.pause(at: epoch.addingTimeInterval(11))
        item.append(point(12))
        item.resume(at: epoch.addingTimeInterval(21))
        item.append(point(20))
        item.append(point(23, lat: 52, altitude: 50))
        item.append(point(25, lat: 52.001, altitude: 55))
        item.append(point(146, lat: 53, altitude: 300))
        item.finish(at: epoch.addingTimeInterval(150))
        XCTAssertEqual(item.segments.map(\.count), [3, 2, 1])
        XCTAssertEqual(item.distance, 333.58, accuracy: 0.1)
        XCTAssertEqual(item.ascent, 11)
        XCTAssertEqual(item.duration(at: epoch.addingTimeInterval(300)), 140)
    }

    func testRejectsStaleDuplicateAndInvalidFixes() {
        var item = Recording(startedAt: epoch)
        item.append(point(-10))
        item.append(point(1))
        item.append(point(1, lat: 52))
        item.append(point(2, lat: 91))
        item.append(point(3, altitude: .infinity))
        XCTAssertEqual(item.points, [point(1)])
    }

    func testFreshStationaryFixesAreSharedButNotRepeatedInGPX() {
        var item = Recording(startedAt: epoch)
        item.append(point(0))
        let now = epoch.addingTimeInterval(60)
        XCTAssertFalse(item.isFresh(point(29), at: now, after: nil))
        XCTAssertFalse(item.isFresh(point(65), at: now, after: nil))
        XCTAssertFalse(item.isFresh(point(55), at: now, after: now))
        let stationary = point(59, lat: 51.00002)
        XCTAssertTrue(item.isFresh(stationary, at: now, after: nil))
        XCTAssertFalse(item.shouldSample(stationary))
        XCTAssertTrue(item.shouldSample(point(60, lat: 51.00005)))
        item.pause(at: now)
        item.resume(at: now.addingTimeInterval(2))
        XCTAssertTrue(item.shouldSample(point(63)))
    }

    func testRecoveryPauseResumeAndGPXRoundTrip() throws {
        let store = try makeStore()
        var item = try store.start(at: epoch)
        XCTAssertThrowsError(try store.start(at: epoch))
        try store.append(point(1, altitude: 121.5), to: &item)
        try store.append(point(2, lat: 51.001), to: &item)
        var recovered = try XCTUnwrap(store.recover())
        XCTAssertFalse(recovered.accepts(point(3)))
        XCTAssertEqual(recovered.duration(at: epoch.addingTimeInterval(30)), 2)
        try store.resume(&recovered, at: epoch.addingTimeInterval(31))
        try store.append(point(32, lat: 52), to: &recovered)
        try store.append(point(33, lat: 52.001), to: &recovered)
        try store.pause(&recovered, at: epoch.addingTimeInterval(35))
        let saved = try XCTUnwrap(store.finish(recovered, at: epoch.addingTimeInterval(60)))
        XCTAssertNil(try store.recover())
        XCTAssertEqual(try store.history(), [saved])
        XCTAssertEqual(saved.pointCount, 4)
        XCTAssertTrue(saved.points.isEmpty)
        let loaded = try store.load(saved)
        XCTAssertEqual(loaded.duration(at: epoch), 6)
        XCTAssertEqual(loaded.points, recovered.points)
        XCTAssertEqual(loaded.segments.map(\.count), [2, 2])
        XCTAssertEqual(loaded.summary, saved)

        let file = try store.export(saved)
        let data = try Data(contentsOf: file)
        XCTAssertTrue(XMLParser(data: data).parse())
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(xml.contains("creator=\"WanderNavi iOS\""))
        XCTAssertEqual(xml.components(separatedBy: "<trkseg>").count - 1, 3)
        XCTAssertEqual(xml.components(separatedBy: "<trkpt ").count - 1, 6)
        XCTAssertTrue(xml.contains("geschätzt · Luftlinie"))
        XCTAssertEqual(xml.components(separatedBy: "<time>").count - 1, 4)
        XCTAssertTrue(xml.contains("lat=\"51.0010000\" lon=\"10.0000000\""))
        XCTAssertTrue(xml.contains("<ele>121.5000000</ele><time>2026-01-01T00:00:01.000Z</time>"))

        try store.delete(saved)
        XCTAssertTrue(try store.history().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testPartialLastLineIsTruncatedBeforeResume() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RecordingStore(directory: root, exports: root.appendingPathComponent("export"))
        try store.prepare()
        var item = try store.start(at: epoch)
        try store.append(point(1), to: &item)
        let file = try FileHandle(forWritingTo: root.appendingPathComponent("active/track.jsonl"))
        try file.seekToEnd()
        try file.write(contentsOf: Data("{\"point\":{".utf8))
        try file.close()
        var recovered = try XCTUnwrap(store.recover())
        try store.resume(&recovered, at: epoch.addingTimeInterval(2))
        try store.append(point(3), to: &recovered)
        XCTAssertEqual(try store.recover()?.points, [point(1), point(3)])
    }

    func testOriginalTourAndConfirmedTransferSurviveRestartWithoutSharingAccounts() throws {
        let scope = "https://wander.example.org#4"
        let source = Data(#"""
        {"id":5,"revision":11,"name":"Waldweg","visits":[
            {"id":7,"date":"2026-03-01","track":null},{"id":9,"track":"/api/assets/1"}]}
        """#.utf8)
        let tour = try JSONDecoder().decode(Tour.self, from: source)
        XCTAssertNil(RecordingTour(tour, scope: nil))
        XCTAssertNil(RecordingTour(tour, scope: "https://wander.example.org#guest"))
        let target = try XCTUnwrap(RecordingTour(tour, scope: scope))
        XCTAssertEqual(target.visits.map(\.id), [7])
        let store = try makeStore()
        var item = try store.start(at: epoch, tour: target)
        try store.append(point(0), to: &item)
        try store.append(point(5, lat: 51.01), to: &item)
        let recovered = try XCTUnwrap(store.recover())
        XCTAssertEqual(recovered.startedTour, target)
        XCTAssertEqual(recovered.startedDay, item.startedDay)
        var saved = try XCTUnwrap(store.finish(recovered, at: epoch.addingTimeInterval(10)))
        XCTAssertTrue(saved.canUpload)
        XCTAssertNil(saved.pendingUpload(for: scope))
        XCTAssertNil(try store.history().first?.upload)
        let originalGPX = try store.load(saved).gpx()
        saved.upload = try RecordingUpload(target: target, visitID: 7, day: saved.day)
        try store.update(saved)
        var queued = try XCTUnwrap(store.history().first)
        XCTAssertEqual(queued.pendingUpload(for: scope)?.visitID, 7)
        XCTAssertNil(queued.pendingUpload(for: "https://wander.example.org#5"))
        XCTAssertNil(queued.pendingUpload(for: "https://other.example.org#4"))
        XCTAssertNil(queued.pendingUpload(for: nil))
        queued.upload?.status = .review("Konflikt")
        try store.update(queued)
        XCTAssertNil(try store.history().first?.pendingUpload(for: scope))
        queued.upload?.status = .uploaded
        try store.update(queued)
        XCTAssertNil(try store.history().first?.pendingUpload(for: scope))
        XCTAssertEqual(try store.load(queued).gpx(), originalGPX)
        let replayed = try store.load(queued)
        XCTAssertEqual(replayed.summary, queued)
        XCTAssertEqual(replayed.duration(at: epoch.addingTimeInterval(60)), 5)
    }

    func testIsolatedPointsAreNeverAnUploadableTrack() {
        var item = Recording(startedAt: epoch)
        item.append(point(0))
        item.append(point(130))
        XCTAssertFalse(item.canUpload)
        item.append(point(140))
        XCTAssertTrue(item.canUpload)
    }

    func testEmptyRecordingDoesNotClutterLibrary() throws {
        let store = try makeStore()
        let item = try store.start(at: epoch)
        XCTAssertNil(try store.finish(item, at: epoch))
        XCTAssertNil(try store.recover())
        XCTAssertTrue(try store.history().isEmpty)
    }
}
