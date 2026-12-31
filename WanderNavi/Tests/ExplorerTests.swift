import CoreGraphics
import Foundation
import XCTest
@testable import WanderCore

final class ExplorerTests: XCTestCase {
    private func tour(_ fields: [String: Any]) throws -> Tour {
        var object: [String: Any] = ["id": 8, "revision": 15, "name": "Waldweg"]
        object.merge(fields) { _, value in value }
        return try JSONDecoder().decode(Tour.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testViewportFindsCrossingEdgesButDoesNotJoinDisconnectedSegments() throws {
        let window = MapWindow(latitude: 0, longitude: 0, zoom: 10, width: 300, height: 300)
        XCTAssertFalse(window.contains(lat: 0, lon: -1))
        XCTAssertFalse(window.contains(lat: 0, lon: 1))
        XCTAssertTrue(window.contains(try tour(["line": [[[-1, 0], [1, 0]]]])))
        XCTAssertTrue(window.contains(try tour(["line": [[[0, 1], [0, -1]]]])))
        XCTAssertTrue(window.contains(try tour(["line": [[[1, 1], [-1, -1]]]])))
        XCTAssertFalse(window.contains(try tour(["line": [[[-1, 0], [0, 1]]]])))
        XCTAssertFalse(window.contains(try tour(["line": [[[-1, 0], [-0.2, 0]], [[0.2, 0], [1, 0]]]])))
        XCTAssertFalse(window.contains(try tour([:])))
    }

    func testPhotoGroupsStayStableWhilePanning() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        for offset in stride(from: CGFloat(-70), through: 80, by: 0.5) {
            var markers = PhotoMarkers(bounds: bounds)
            for (path, x) in [("a", 124), ("b", 104), ("c", 64), ("d", 94)] {
                markers.add(path, at: CGPoint(x: CGFloat(x) + offset, y: 80 + offset))
            }
            XCTAssertEqual(markers.groups.map { $0.paths }, [["a", "b", "d"], ["c"]])
            XCTAssertEqual(markers.groups.first?.point.x, 124 + offset)
        }
        var separated = PhotoMarkers(bounds: bounds)
        separated.add("a", at: CGPoint(x: 100, y: 80))
        separated.add("b", at: CGPoint(x: 124, y: 112))
        XCTAssertEqual(separated.groups.count, 2)
    }

    func testWaypointMarkersAndRows() throws {
        func stop(_ id: Int, _ lon: Double, _ role: String = "via", _ name: String = "") -> [String: Any] {
            ["id": id, "lat": 0, "lon": lon, "role": role, "name": name]
        }
        func route(_ points: [[String: Any]], loop: Bool = false) throws -> Tour {
            try tour(["line": [[[0, 0], [1, 0]]], "waypoints": points, "is_loop": loop])
        }
        let item = try route([stop(1, 0, "shape"), stop(2, 0.2, "shape"), stop(3, 0.4, "note"),
                              stop(4, 0.7, "via", "Hütte"), stop(5, 1), stop(6, 1, "note")])
        XCTAssertEqual(item.waypointMarkers.map(\.symbol), ["S", "3", "4", "Z", "6"])
        XCTAssertEqual(item.waypointMarkers[1].title, "Wegpunkt 3")
        XCTAssertEqual(item.waypointMarkers[1].stop?.role, "note")
        XCTAssertEqual(item.waypointRows.map(\.id), [3, 4, 5, 6])
        let single = try route([stop(1, 0.4)]).waypointMarkers
        XCTAssertEqual(single.map(\.symbol), ["S", "Z", "1"])
        XCTAssertNil(single.first?.stop)
        XCTAssertEqual(try route([stop(1, 1)]).waypointMarkers.map(\.symbol), ["S", "Z"])
        let loop = [stop(1, 0), stop(2, 0.5), stop(3, 0, "via", "Ziel")]
        XCTAssertEqual(try route(loop, loop: true).waypointMarkers.map(\.symbol), ["S/Z", "2"])
        XCTAssertEqual(try route(loop, loop: true).waypointRows.map(\.id), [1, 2])
        var detailed = loop
        detailed[2]["photos"] = ["/api/assets/1"]
        XCTAssertEqual(try route(detailed, loop: true).waypointRows.map(\.id), [1, 2, 3])
    }

    func testFittingUsesTheEntireLineAndWaypoints() throws {
        var window = MapWindow()
        let item = try tour(["line": [[[10.0, 51.0], [10.5, 51.2]]],
                             "waypoints": [["id": 4, "name": "Gipfel", "lat": 52.0, "lon": 11.0]]])
        window.fit(item.lines, pins: item.waypoints)
        XCTAssertTrue(window.contains(lat: 52, lon: 11))
        XCTAssertTrue(window.contains(lat: 51, lon: 10))
        XCTAssertEqual(window.longitude, 10.5, accuracy: 0.0001)
        let previous = window
        window.fit([])
        XCTAssertEqual(window, previous)
        XCTAssertEqual(MapWindow.latitude(MapWindow.y(51.5)), 51.5, accuracy: 0.0001)
    }

    func testYearFilterDistinguishesVisitsFromUpcomingPlans() throws {
        let item = try tour(["created_at": "2015-03-01", "visit_years": [2018, 2019],
                             "planned": true, "planned_date": "2026-06-03", "completed": 2])
        var settings = ExplorerSettings()
        XCTAssertFalse(settings.matches(item, currentYear: 2026))
        XCTAssertTrue(settings.matches(try tour(["created_at": "2025-01-01"]), currentYear: 2026))
        XCTAssertTrue(settings.matches(try tour([:]), currentYear: 2026))
        settings.status = "Geplant"
        XCTAssertTrue(settings.matches(item, currentYear: 2026))
        XCTAssertFalse(settings.matches(try tour([:]), currentYear: 2026))
        settings.year = 2018
        XCTAssertFalse(settings.matches(item, currentYear: 2026))
        settings.status = "Absolviert"
        XCTAssertTrue(settings.matches(item, currentYear: 2026))
        settings.year = 0
        XCTAssertFalse(settings.matches(try tour(["completed": 0]), currentYear: 2026))
        settings.status = "Meine"
        XCTAssertFalse(settings.matches(item, currentYear: 2026))
        let own = try tour(["owner": true, "visibility": "group", "activity": "mtb", "location": "Harz"])
        settings.activity = "mtb"
        settings.visibility = "group"
        settings.tourQuery = "Harz"
        XCTAssertTrue(settings.matches(own, currentYear: 2026))
        settings.activity = "hike"
        XCTAssertFalse(settings.matches(own, currentYear: 2026))
    }

    func testTourYearsIncludeRecentYearsAndSeparateVisitsAndAppointments() throws {
        let items = [
            try tour(["planned": true, "planned_date": "2027-01-03", "visit_years": [2018, 2019]]),
            try tour(["last_visit": "2020-06-07", "created_at": "2011-01-02"]),
            try tour(["created_at": "2024-06-01T22:15:35.450Z"])
        ]
        XCTAssertEqual(Tour.yearOptions(items, currentYear: 2026), [2027, 2026, 2025, 2024, 2020, 2019, 2018])
        XCTAssertEqual(items[0].years(plansOnly: true), [2027])
        XCTAssertEqual(items[1].years(plansOnly: false), [2020])
    }

    func testResettingTourFiltersKeepsMapPlaceAndOrderPreferences() {
        var saved = ExplorerSettings()
        saved.base = .hybrid
        saved.category = 17
        saved.placeArea = true
        saved.placeQuery = "Wasser"
        saved.stamps = "Offen"
        saved.tourOrder = [TourCriterion(.activity), TourCriterion(.distance, descending: true)]
        var editing = saved
        editing.year = 2023
        editing.tourArea = true
        editing.tourQuery = "Gipfel"
        editing.status = "Meine"
        editing.visibility = "group"
        editing.activity = "hike"
        XCTAssertTrue(editing.hasTourFilters)
        editing.resetTourFilters()
        XCTAssertFalse(editing.hasTourFilters)
        XCTAssertEqual(editing, saved)
    }

    func testTourOrderIsOptionalAndOmitsDuplicatesAndPrivateCriteriaForGuests() throws {
        var settings = ExplorerSettings()
        settings.tourZoom = 11
        let oldData = try JSONEncoder().encode(settings)
        let old = try JSONDecoder().decode(ExplorerSettings.self, from: oldData)
        XCTAssertEqual(old.tourZoom, 11)
        XCTAssertEqual(old.criteria(guest: false), [TourCriterion(.createdAt, descending: true)])
        settings.tourOrder = [TourCriterion(.lastVisit), TourCriterion(.name), TourCriterion(.name, descending: true)]
        let data = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(ExplorerSettings.self, from: data)
        XCTAssertEqual(restored.criteria(guest: false), [TourCriterion(.lastVisit), TourCriterion(.name)])
        XCTAssertEqual(restored.criteria(guest: true), [TourCriterion(.name)])
    }

    func testTourSortBreaksTiesByNextCriterionThenIDAndLeavesMissingDatesLast() throws {
        let items = [
            try tour(["id": 1, "name": "Weg 10", "distance": 50, "planned_date": "2026-03-01"]),
            try tour(["id": 2, "name": "Weg 2", "distance": 50]),
            try tour(["id": 3, "name": "Weg 1", "distance": 80, "planned_date": "2026-01-01"]),
            try tour(["id": 4, "name": "Weg 2", "distance": 50])
        ]
        let order = [TourCriterion(.distance), TourCriterion(.name)]
        XCTAssertEqual(TourCriterion.sorted(items, by: order).map(\.id), [4, 2, 1, 3])
        XCTAssertEqual(TourCriterion.sorted(items, by: [TourCriterion(.plannedDate)]).map(\.id), [3, 1, 4, 2])
        let descending = [TourCriterion(.plannedDate, descending: true)]
        XCTAssertEqual(TourCriterion.sorted(items, by: descending).map(\.id), [1, 3, 4, 2])
    }

    func testStampUsesOnlyThePrimaryFieldAndFallsBackToTheCategoryIcon() throws {
        func place(primary: String?, values: [String: Bool]) throws -> MapPlace {
            var data: [String: Any] = [
                "id": 1, "name": "Hütte", "description": "", "location": "Harz", "lat": 51.7, "lon": 10.8,
                "category_id": 7, "category": "Stempel", "category_icon": "stamp", "icon": "", "color": "#ffc327",
                "visibility": "group", "editable": false, "photos": [], "photo_info": [String: Any](),
                "version": 3, "values": values
            ]
            if let primary { data["primary"] = primary }
            return try JSONDecoder().decode(MapPlace.self, from: JSONSerialization.data(withJSONObject: data))
        }
        let mark = try place(primary: "visited", values: ["visited": true, "other": false])
        XCTAssertEqual(mark.collected, true)
        XCTAssertEqual(mark.icon, "stamp")
        XCTAssertEqual(try place(primary: "visited", values: ["other": true]).collected, false)
        XCTAssertNil(try place(primary: nil, values: ["visited": true]).collected)
    }

    func testRemainingTimeUsesElapsedValuesAndSkipsShapingPointsAndNotes() throws {
        let raw = Data(#"""
        {"id":5,"revision":11,"name":"Waldweg",
         "segments":[{"points":[[0,0,null,0],[0.01,0,null,100],[0.02,0,null,500]]},
                     {"duration":100,"points":[[0.03,0,null,null],[0.04,0,null,null]]}],
         "waypoints":[{"id":1,"name":"Start","lat":0,"lon":0},
                      {"id":2,"name":"Form","role":"shape","lat":0,"lon":0.001},
                      {"id":3,"name":"Notiz","role":"note","lat":0,"lon":0.002},
                      {"id":4,"name":"Brunnen","lat":0,"lon":0.01},
                      {"id":5,"name":"Ziel","lat":0,"lon":0.04}]}
        """#.utf8)
        let item = try JSONDecoder().decode(Tour.self, from: raw)
        let course = Course(item.lines, durations: item.segmentDurations, total: 600, stops: item.waypoints)
        XCTAssertEqual(course.duration, 600, accuracy: 0.01)
        XCTAssertEqual(course.remaining(at: course.length / 3), 500, accuracy: 0.01)
        XCTAssertEqual(course.remaining(at: course.length / 2), 300, accuracy: 0.01)
        XCTAssertEqual(course.remaining(at: course.length + 1), 0)
        let stop = try XCTUnwrap(course.next(after: 0))
        XCTAssertEqual(stop.1, "Brunnen")
        XCTAssertEqual(course.next(after: stop.0)?.1, "Ziel")
        XCTAssertNil(course.next(after: course.length))
    }
}
