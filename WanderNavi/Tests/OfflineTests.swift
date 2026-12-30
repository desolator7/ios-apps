import XCTest
@testable import WanderCore

final class OfflineTests: XCTestCase {
    private func tour(_ id: Int = 1, points: String = "[[0,0,210,0],[0.001,0,260,90]]") throws -> Tour {
        let json = """
        {"id":\(id),"revision":5,"name":"Talweg","segments":[{"points":\(points)}],
         "waypoints":[{"id":7,"name":"Ziel","lon":0.001,"lat":0}]}
        """
        return try JSONDecoder().decode(Tour.self, from: Data(json.utf8))
    }

    func testEquatorialCorridorKeepsWholeZoomLevels() throws {
        let route = try tour()
        let tiles = try OfflineTile.corridor(route)
        // A short synthetic track at the origin meets four tiles per zoom level.
        let expected = (12...15).flatMap { zoom -> [String] in
            let middle = 1 << (zoom - 1)
            return [middle - 1, middle].flatMap { x in
                [middle - 1, middle].map { y in "/\(zoom)/\(x)/\(y).png" }
            }
        }
        XCTAssertEqual(tiles.map { $0.url.path }.sorted(), expected.sorted())
        XCTAssertEqual(try OfflineTile.corridor(route, limit: 15), Array(tiles.prefix(12)))
        XCTAssertThrowsError(try OfflineTile.corridor(route, limit: 1))
        XCTAssertThrowsError(try OfflineTile.corridor(tour(points: "[]")))
        let crossing = try tour(points: "[[179.999,0],[-179.999,0]]")
        let wrapped = try OfflineTile.corridor(crossing)
        XCTAssertTrue(wrapped.allSatisfy { $0.x == 0 || $0.x == (1 << $0.z) - 1 })
    }

    func testInterruptedDownloadRestoresTourAndReusesTilesOnlyWithinAccount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("first")
        let disk = OfflineDisk(directory: folder)
        let route = try tour(), second = try tour(2)
        _ = try await disk.restore()
        let initial = try await disk.plan(route)
        let first = try XCTUnwrap(initial.tiles.first)
        do {
            try await disk.download(route, fetch: { tile in
                guard tile == first else { throw OfflineError.throttled }
                return Data([1, 2])
            }, progress: { _ in })
            XCTFail("Expected rate limiting")
        } catch OfflineError.throttled { }

        let reopened = OfflineDisk(directory: folder)
        let packages = try await reopened.restore()
        let interrupted = try XCTUnwrap(packages.first)
        XCTAssertEqual(interrupted.tour, route)
        XCTAssertEqual(interrupted.count, 1)
        XCTAssertFalse(interrupted.ready)

        try await reopened.download(route, fetch: { tile in
            XCTAssertNotEqual(tile, first)
            return Data([3])
        }, progress: { _ in })
        try await reopened.download(second, fetch: { _ in
            XCTFail("Shared tile downloaded twice")
            throw OfflineError.missing
        }, progress: { _ in })
        let other = OfflineDisk(directory: root.appendingPathComponent("second"))
        let unrelated = try await other.restore()
        let unrelatedPlan = try await other.plan(route)
        XCTAssertTrue(unrelated.isEmpty)
        XCTAssertEqual(unrelatedPlan.count, 0)
        try await reopened.delete(route)
        let remaining = try await reopened.restore()
        XCTAssertEqual(remaining.map(\.id), [second.id])
        XCTAssertTrue(remaining[0].ready)
        XCTAssertEqual(remaining[0].bytes, initial.total + 1)

        try FileManager.default.removeItem(at: folder.appendingPathComponent(first.fileName))
        let missing = try await reopened.restore()
        XCTAssertFalse(missing[0].ready)
        try await reopened.delete(second)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testDamagedManifestCanBeReplacedWithoutLosingSharedTiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = OfflineDisk(directory: folder)
        _ = try await disk.restore()
        let route = try tour(), second = try tour(2)
        for item in [route, second] {
            try await disk.download(item, fetch: { _ in Data([1]) }, progress: { _ in })
        }
        try Data().write(to: folder.appendingPathComponent("2.json"))
        let remaining = try await disk.restore()
        XCTAssertEqual(remaining.map(\.id), [route.id])
        let warned = await disk.unreadable
        XCTAssertTrue(warned)
        try await disk.delete(route)
        try await disk.download(second, fetch: { _ in throw OfflineError.missing }, progress: { _ in })
        let restored = try await disk.restore()
        XCTAssertEqual(restored.first?.tour, second)
        XCTAssertEqual(restored.first?.ready, true)
    }
}
