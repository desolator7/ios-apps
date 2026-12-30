import Foundation
import XCTest
@testable import WanderCore

final class SharedTests: XCTestCase {
    func testSharedRoute() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("shared/route.json"))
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
}
