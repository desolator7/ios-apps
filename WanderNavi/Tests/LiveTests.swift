import XCTest
@testable import WanderCore

final class LiveTests: XCTestCase {
    func testNoFictitiousConnectionAcrossGap() throws {
        let a = RoutePoint(latitude: 0, longitude: 0)
        let b = RoutePoint(latitude: 0, longitude: 0.01)
        let course = Course([[a, a, b], [RoutePoint(latitude: 50, longitude: 2)]])
        XCTAssertEqual(course.length, 1112, accuracy: 1)
        let match = try XCTUnwrap(course.project(lat: 0.001, lon: 0.005, previous: nil))
        XCTAssertEqual(match.distance, 556, accuracy: 1)
        XCTAssertEqual(match.offset, 111, accuracy: 1)
        XCTAssertNil(Course([[a]]).project(lat: 0, lon: 0, previous: nil))
    }

    func testOutAndBack() throws {
        let a = RoutePoint(latitude: 0, longitude: 0)
        let b = RoutePoint(latitude: 0, longitude: 0.01)
        let course = Course([[a,b,a]])
        XCTAssertEqual(try XCTUnwrap(course.project(lat: 0, lon: 0.005, previous: nil)).distance, 556, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(course.project(lat: 0, lon: 0.005, previous: 1600)).distance, 1668, accuracy: 1)
    }
}
