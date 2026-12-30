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
        XCTAssertEqual(match.nearest.latitude, 0, accuracy: 0.000001)
        XCTAssertEqual(match.nearest.longitude, 0.005, accuracy: 0.000001)
        XCTAssertNil(Course([[a]]).project(lat: 0, lon: 0, previous: nil))
    }

    func testOutAndBack() throws {
        let a = RoutePoint(latitude: 0, longitude: 0)
        let b = RoutePoint(latitude: 0, longitude: 0.01)
        let course = Course([[a,b,a]])
        XCTAssertEqual(try XCTUnwrap(course.project(lat: 0, lon: 0.005, previous: nil)).distance, 556, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(course.project(lat: 0, lon: 0.005, previous: 1600)).distance, 1668, accuracy: 1)
    }

    func testConnectorEndsOnTheNearestRealSegment() throws {
        let course = Course([
            [RoutePoint(latitude: 0, longitude: 0), RoutePoint(latitude: 0, longitude: 0.01)],
            [RoutePoint(latitude: 0, longitude: 0.02), RoutePoint(latitude: 0, longitude: 0.03)]
        ])
        let gap = try XCTUnwrap(course.project(lat: 0, lon: 0.012, previous: nil))
        XCTAssertEqual(gap.offset, 222, accuracy: 1)
        XCTAssertEqual(gap.nearest.longitude, 0.01, accuracy: 0.000001)
        XCTAssertNil(course.project(lat: .nan, lon: 0, previous: nil))
        XCTAssertNil(course.project(lat: 0, lon: 181, previous: nil))
    }

    func testNearestPointDoesNotJumpToTheProgressLeg() throws {
        let course = Course([
            [RoutePoint(latitude: 0, longitude: 0), RoutePoint(latitude: 0, longitude: 0.01)],
            [RoutePoint(latitude: 0.00006, longitude: 0.01), RoutePoint(latitude: 0.00006, longitude: 0)]
        ])
        // The second leg is about 7 m closer, but the hiker just followed the first.
        let match = try XCTUnwrap(course.project(lat: 0.00049, lon: 0.005, previous: 550))
        XCTAssertEqual(match.distance, 556, accuracy: 1)
        XCTAssertEqual(match.offset, 48, accuracy: 1)
        XCTAssertEqual(match.nearest.latitude, 0.00006, accuracy: 0.000001)
        XCTAssertEqual(match.nearest.longitude, 0.005, accuracy: 0.000001)
        XCTAssertTrue(match.showsDeviation(accuracy: 5))
        XCTAssertFalse(match.isOffCourse(accuracy: 5))
    }

    func testProjectionWrapsAtTheAntimeridian() throws {
        let course = Course([[RoutePoint(latitude: 0, longitude: 179.99),
                              RoutePoint(latitude: 0, longitude: -179.99)]])
        let match = try XCTUnwrap(course.project(lat: 0.001, lon: -179.995, previous: nil))
        XCTAssertEqual(match.distance, course.length * 0.75, accuracy: 0.01)
        XCTAssertEqual(match.nearest.longitude, -179.995, accuracy: 0.000001)
        XCTAssertEqual(match.offset, 111, accuracy: 1)
    }

    func testFixQualityAndDeviationThresholds() {
        func match(_ offset: Double) -> Course.Match {
            Course.Match(distance: 0, offset: offset, nearest: RoutePoint(latitude: 0, longitude: 0))
        }
        XCTAssertTrue(Course.acceptsFix(accuracy: 100, age: 30))
        XCTAssertFalse(Course.acceptsFix(accuracy: 1, age: 31))
        XCTAssertFalse(Course.acceptsFix(accuracy: 1, age: .nan))
        for invalid in [-1, 101, Double.nan, Double.infinity] {
            XCTAssertFalse(Course.acceptsFix(accuracy: invalid, age: 1))
            XCTAssertFalse(match(500).showsDeviation(accuracy: invalid))
            XCTAssertFalse(match(500).isOffCourse(accuracy: invalid))
        }
        XCTAssertFalse(match(14.99).showsDeviation(accuracy: 5))
        XCTAssertTrue(match(15).showsDeviation(accuracy: 5))
        XCTAssertFalse(match(39.99).showsDeviation(accuracy: 20))
        XCTAssertTrue(match(40).showsDeviation(accuracy: 20))
        XCTAssertFalse(match(50).isOffCourse(accuracy: 5))
        XCTAssertTrue(match(50.01).isOffCourse(accuracy: 5))
        XCTAssertFalse(match(75).isOffCourse(accuracy: 75))
        XCTAssertTrue(match(76).isOffCourse(accuracy: 75))
        XCTAssertTrue(match(76).showsDeviation(accuracy: 75))
    }

    func testDeviationZoomFramesEvenNearbyPointsAcrossTheAntimeridian() {
        var window = MapWindow()
        window.fitDeviation(from: RoutePoint(latitude: 50, longitude: 179.99985),
                            to: RoutePoint(latitude: 50, longitude: -179.99985))
        XCTAssertEqual(abs(window.longitude), 180, accuracy: 0.00001)
        XCTAssertEqual(window.latitude, 50, accuracy: 0.00001)
        XCTAssertGreaterThan(window.zoom, 15)
        XCTAssertLessThanOrEqual(window.zoom, 19)
        let span = 0.0003 / 360 * window.world
        XCTAssertGreaterThan(span, 50)
        XCTAssertLessThan(span, window.width)
    }

    func testCompassPrioritizesTrueThenMagneticHeadingBeforeMovingCourse() {
        XCTAssertEqual(Compass.direction(previous: nil, trueHeading: 0, magneticHeading: 9,
                                         headingAccuracy: 5, course: 80, speed: 2), 0)
        XCTAssertEqual(Compass.direction(previous: nil, trueHeading: -1, magneticHeading: 9,
                                         headingAccuracy: 5, course: 80, speed: 2), 9)
        XCTAssertEqual(Compass.direction(previous: nil, trueHeading: 10, magneticHeading: 9,
                                         headingAccuracy: -1, course: 80, speed: 1), 80)
        XCTAssertNil(Compass.direction(previous: 60, course: 90, speed: 0.99))
        XCTAssertNil(Compass.direction(previous: 60, trueHeading: .nan, magneticHeading: 361,
                                       headingAccuracy: 2, course: -1, speed: 2))
        XCTAssertNil(Compass.direction(previous: nil, trueHeading: 10, headingAccuracy: .infinity))
    }

    func testCompassSmoothsAcrossNorthOnTheShortestArc() throws {
        let east = try XCTUnwrap(Compass.direction(previous: 359, trueHeading: 5, headingAccuracy: 5))
        XCTAssertEqual(east, 360.92, accuracy: 0.0001)
        let west = try XCTUnwrap(Compass.direction(previous: 1, magneticHeading: 355, headingAccuracy: 5))
        XCTAssertEqual(west, -0.92, accuracy: 0.0001)
        let moving = try XCTUnwrap(Compass.direction(previous: east, course: 10, speed: 1.5))
        XCTAssertEqual(moving, 363.8256, accuracy: 0.0001)
        XCTAssertEqual(Compass.direction(previous: .nan, course: 10, speed: 2), 10)
    }
}
