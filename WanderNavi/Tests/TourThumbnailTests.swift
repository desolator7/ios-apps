import XCTest
@testable import WanderCore

final class TourThumbnailTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func tour(id: Int = 7, revision: Int = 12, photo: Int = 0, path: String? = nil) throws -> Tour {
        let value: [String: Any] = [
            "id": id, "revision": revision, "name": "Talweg", "is_loop": true, "open_stage": true,
            "updated_at": "2026-12-01T10:00:00Z", "last_visit": "2026-12-03",
            "cover": path ?? "/api/tours/\(id)/thumbnail?v=\(revision)-\(photo)"
        ]
        return try JSONDecoder().decode(Tour.self, from: JSONSerialization.data(withJSONObject: value))
    }

    private func cache(account: String = "first", budget: Int = 4096) -> TourThumbnailCache {
        TourThumbnailCache(directory: folder.appendingPathComponent(account), budget: budget) { $0.first == 1 }
    }

    func testListFieldsSurviveOfflineRoundTrip() throws {
        let item = try tour(photo: 3)
        XCTAssertEqual(item.updatedAt, "2026-12-01T10:00:00Z")
        XCTAssertEqual(item.lastVisit, "2026-12-03")
        XCTAssertEqual(item.isLoop, true)
        XCTAssertTrue(item.openStage)
        XCTAssertEqual(item.cover, "/api/tours/7/thumbnail?v=12-3")
        XCTAssertEqual(try JSONDecoder().decode(Tour.self, from: JSONEncoder().encode(item)), item)
        let minimal = try JSONDecoder().decode(Tour.self, from: Data(#"{"id":7,"revision":12,"name":"Talweg"}"#.utf8))
        XCTAssertFalse(minimal.openStage)
        XCTAssertNil(TourCover(minimal))
    }

    func testOnlyCanonicalThumbnailForCurrentTourIsAccepted() throws {
        let path = "/api/tours/7/thumbnail?v=12-0"
        XCTAssertEqual(try TourCover(tour())?.path, path)
        for invalid in ["https://example.org" + path, "//example.org" + path, "/api/assets/1",
                        "/api/tours/8/thumbnail?v=12-0", "/api/tours/7/thumbnail?v=11-0",
                        path + "#a", path + "&url=foo", path + "0", path + "/..", path + "%00"] {
            XCTAssertNil(try TourCover(tour(path: invalid)), invalid)
        }
    }

    func testPhotoChangeReplacesOldImageButPreservesSavedRouteAcrossLaunches() async throws {
        let first = try tour()
        let old = try XCTUnwrap(TourCover(first))
        let changed = try XCTUnwrap(TourCover(tour(photo: 12)))
        let revised = try XCTUnwrap(TourCover(tour(revision: 13)))
        let initial = cache()
        await initial.pin([first])
        _ = try await initial.image(old, offline: false) { Data([1]) }
        let fresh = try await initial.image(changed, offline: false) { Data([1, 2]) }
        XCTAssertEqual(fresh, Data([1, 2]))
        let reopened = cache()
        await reopened.pin([first])
        let saved = try await reopened.image(old, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertEqual(saved, fresh)
        let otherRevision = try await reopened.image(revised, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(otherRevision)
        let other = cache(account: "second")
        let unrelated = try await other.image(changed, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(unrelated)
    }

    func testOfflinePackageSurvivesEvictionUntilExplicitlyRemoved() async throws {
        let saved = try tour()
        let cover = try XCTUnwrap(TourCover(saved))
        let other = try XCTUnwrap(TourCover(tour(id: 8)))
        let limited = cache(budget: 0)
        await limited.pin([saved])
        _ = try await limited.image(cover, offline: false) { Data([1]) }
        _ = try await limited.image(other, offline: false) { Data([1, 2]) }
        let hit = try await limited.image(cover, offline: false) { XCTFail("Duplicate fetch"); return Data() }
        let miss = try await limited.image(other, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertEqual(hit, Data([1]))
        XCTAssertNil(miss)
        await limited.remove(cover)
        let removed = try await limited.image(cover, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(removed)
    }

    func testChangingPhotoToMapNeverResurrectsPreviousImageWhilePending() async throws {
        let photo = try tour(photo: 42), map = try tour()
        let old = try XCTUnwrap(TourCover(photo)), current = try XCTUnwrap(TourCover(map))
        let initial = cache()
        await initial.pin([photo])
        _ = try await initial.image(old, offline: false) { Data([1, 42]) }

        // Even if the app stops between manifest and image writes, a new pin
        // must never grant the previous photo as an offline fallback.
        let reopened = cache()
        await reopened.pin([map])
        let stale = try await reopened.image(current, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(stale)
        await reopened.prepareUpdate(map)
        do {
            _ = try await reopened.image(current, offline: false) { throw TourThumbnailCache.Failure.pending }
            XCTFail("Expected pending generation")
        } catch TourThumbnailCache.Failure.pending {}

        let restarted = cache()
        await restarted.pin([map])
        let missing = try await restarted.image(old, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(missing)
        _ = try await restarted.image(current, offline: false) { Data([1, 0]) }
        let final = cache()
        await final.pin([map])
        let refreshed = try await final.image(current, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertEqual(refreshed, Data([1, 0]))
    }

    func testRemovingLastCoverCancelsOlderDownloadAndClearsPin() async throws {
        let initial = try tour(photo: 1), next = try tour(photo: 2)
        let empty = try JSONDecoder().decode(Tour.self, from: Data(#"{"id":7,"revision":12,"name":"Talweg","cover":null}"#.utf8))
        let first = try XCTUnwrap(TourCover(initial)), second = try XCTUnwrap(TourCover(next))
        let store = cache()
        await store.pin([initial])
        _ = try await store.image(first, offline: false) { Data([1]) }
        await store.prepareUpdate(empty)
        let deleted = try await store.image(first, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(deleted)

        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let task = Task {
            try await store.image(second, offline: false) {
                started.continuation.finish()
                for await _ in release.stream {}
                return Data([1, 2])
            }
        }
        for await _ in started.stream {}
        await store.prepareUpdate(empty)
        release.continuation.finish()
        do {
            _ = try await task.value
            XCTFail("A superseded thumbnail was accepted")
        } catch is CancellationError {}
        let reopened = cache()
        let missing = try await reopened.image(second, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(missing)
    }

    func testInvalidImagesAreNotStoredAndPendingGenerationIsThrottled() async throws {
        let cover = try XCTUnwrap(TourCover(tour()))
        let store = cache()
        for bytes in [Data(), Data([2]), Data(repeating: 1, count: TourThumbnailCache.maximumImageBytes + 1)] {
            do {
                _ = try await store.image(cover, offline: false) { bytes }
                XCTFail("Invalid image was accepted")
            } catch WanderError.invalidResponse {}
        }
        do {
            _ = try await store.image(cover, offline: false) { throw TourThumbnailCache.Failure.pending }
            XCTFail("Missing retry signal")
        } catch TourThumbnailCache.Failure.pending {}
        do {
            _ = try await store.image(cover, offline: false) { XCTFail("Retried too early"); return Data() }
            XCTFail("Missing retry signal")
        } catch TourThumbnailCache.Failure.pending {}
        let miss = try await store.image(cover, offline: true) { XCTFail("Offline fetch"); return Data() }
        XCTAssertNil(miss)
    }

    func testConcurrentRowsShareOneDownload() async throws {
        actor Counter {
            private(set) var count = 0
            func fetch() async throws -> Data {
                count += 1
                try await Task.sleep(for: .milliseconds(10))
                return Data([1])
            }
        }
        let cover = try XCTUnwrap(TourCover(tour()))
        let store = cache()
        let counter = Counter()
        async let first = store.image(cover, offline: false) { try await counter.fetch() }
        async let second = store.image(cover, offline: false) { try await counter.fetch() }
        let values = try await (first, second)
        let count = await counter.count
        XCTAssertEqual(values.0, values.1)
        XCTAssertEqual(count, 1)
    }
}
