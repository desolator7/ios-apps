import XCTest
@testable import WanderCore

final class PhotoLibraryTests: XCTestCase {
    private func galleryTour(editable: Bool = true) throws -> Tour {
        let json = #"""
        {"id":7,"revision":3,"name":"Runde","visibility":"group","editable":\#(editable),
         "cover":"/api/tours/7/thumbnail?v=3-4","thumbnail_photo":4,"planned":true,"completed":1,
         "line":[[[10,50],[11,51]]],"segments":[{"points":[[10,50],[10.5,50.5],[11,51]]}],
         "photos":["/api/assets/4","/api/assets/9"],
         "waypoints":[{"id":2,"name":"See","lat":50.2,"lon":10.2,"photos":["/api/assets/11"]}],
         "visits":[{"id":5,"date":"2026-12-30","photos":["/api/assets/4"]}],
         "photo_info":{
            "/api/assets/4":{"id":4,"photo_id":64,"own":true,"removable":false,
                             "position":{"lat":50.1,"lon":10.1,"source":"gps"}},
            "/api/assets/9":{"id":9,"photo_id":69,"own":false},
            "/api/assets/11":{"id":11,"photo_id":71,"own":true,
                              "position":{"lat":50.2,"lon":10.2,"source":"waypoint"}}
         }}
        """#
        return try JSONDecoder().decode(Tour.self, from: Data(json.utf8))
    }

    private func assertBody(_ data: Data, _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(actual, expected as NSDictionary, file: file, line: line)
    }

    func testSummaryRetainsTheUpdatedCoverAndOverviewOnly() throws {
        let tour = try galleryTour()
        let summary = tour.asSummary()
        XCTAssertEqual(summary.cover, "/api/tours/7/thumbnail?v=3-4")
        XCTAssertEqual(summary.thumbnailPhoto, 4)
        XCTAssertEqual(summary.lines, tour.overview)
        XCTAssertEqual(summary.lines.first?.count, 2)
        XCTAssertTrue(summary.editable && summary.planned)
        XCTAssertEqual(summary.completed, 1)
        XCTAssertFalse(summary.isDetail)
        XCTAssertTrue(summary.photos.isEmpty && summary.photoInfo.isEmpty)
        XCTAssertTrue(summary.visits.isEmpty && summary.waypoints.isEmpty)
        XCTAssertEqual(tour.lines.first?.count, 3)
        XCTAssertTrue(tour.isDetail)
        XCTAssertEqual(tour.photos.count, 2)
        let cleared = Data(#"{"id":7,"revision":3,"name":"Runde","cover":null,"thumbnail_photo":null}"#.utf8)
        let withoutCover = try JSONDecoder().decode(Tour.self, from: cleared).asSummary()
        XCTAssertNil(withoutCover.cover)
        XCTAssertNil(withoutCover.thumbnailPhoto)
    }

    func testTourAndVisitCoverUsesAssetIDWithoutVisitScope() throws {
        let albums = PhotoAlbum.albums(for: try galleryTour())
        let main = try XCTUnwrap(albums.first)
        let visit = try XCTUnwrap(albums.last)
        let direct = try XCTUnwrap(main.photoInfo["/api/assets/9"])
        let inherited = try XCTUnwrap(visit.photoInfo["/api/assets/4"])
        XCTAssertEqual(main.paths, [inherited.url, direct.url])
        XCTAssertEqual(Set(main.photoInfo.keys), Set(main.paths))
        XCTAssertEqual(visit.thumbnailPhoto, inherited.id)
        XCTAssertTrue(main.canUseAsCover(direct))
        XCTAssertTrue(main.canAttach(direct))
        XCTAssertFalse(main.canEditPosition(direct))
        XCTAssertThrowsError(try main.positionBody(direct, point: RoutePoint(latitude: 50, longitude: 10)))
        try assertBody(main.coverBody(direct), ["action": "thumbnail", "photo": 9])
        try assertBody(main.deletionBody(direct, expectedLast: true), ["action": "delete", "photo": 9, "expected_last": true])
        try assertBody(visit.coverBody(inherited), ["action": "thumbnail", "photo": NSNull()])
        XCTAssertFalse(main.canRemove(inherited))
        XCTAssertThrowsError(try main.deletionBody(inherited, expectedLast: false))
        XCTAssertTrue(visit.canRemove(inherited))
        try assertBody(visit.deletionBody(inherited, expectedLast: false),
                       ["action": "delete", "photo": 4, "visit_id": 5, "expected_last": false])
        XCTAssertThrowsError(try visit.deletionBody(direct, expectedLast: true))
        let cleared = Data(#"{"id":7,"revision":3,"name":"Runde","thumbnail_photo":null}"#.utf8)
        let refreshed = try XCTUnwrap(main.updated(from: cleared).first)
        XCTAssertNil(refreshed.thumbnailPhoto)
        XCTAssertFalse(refreshed.canRemove(direct))
    }

    func testReadOnlyTourStillAllowsManagingAnOwnVisitButNotReusingIt() throws {
        let albums = PhotoAlbum.albums(for: try galleryTour(editable: false))
        let main = try XCTUnwrap(albums.first)
        let visit = try XCTUnwrap(albums.last)
        let photo = try XCTUnwrap(visit.photoInfo["/api/assets/4"])
        XCTAssertFalse(visit.parentEditable)
        XCTAssertTrue(visit.editable)
        XCTAssertFalse(main.canEditPosition(photo))
        XCTAssertFalse(visit.canAttach(photo))
        XCTAssertThrowsError(try visit.coverBody(photo))
        XCTAssertTrue(visit.canEditPosition(photo))
        try assertBody(visit.positionBody(photo, point: nil),
                       ["action": "position", "photo": 4, "visit_id": 5, "position": NSNull()])
        try assertBody(visit.deletionBody(photo, expectedLast: true),
                       ["action": "delete", "photo": 4, "visit_id": 5, "expected_last": true])
    }

    func testWaypointPositionUsesOnlyCoordinatesAndCannotClearAFallback() throws {
        let albums = PhotoAlbum.albums(for: try galleryTour())
        let point = try XCTUnwrap(albums.first { $0.id == .waypoint(tour: 7, id: 2) })
        let photo = try XCTUnwrap(point.photoInfo["/api/assets/11"])
        XCTAssertFalse(photo.hasExactPosition)
        XCTAssertTrue(point.canEditPosition(photo))
        XCTAssertThrowsError(try point.positionBody(photo, point: nil))
        XCTAssertThrowsError(try point.positionBody(photo, point: RoutePoint(latitude: 91, longitude: 0)))
        XCTAssertThrowsError(try point.positionBody(photo, point: RoutePoint(latitude: 0, longitude: .nan)))
        let position = RoutePoint(latitude: -15, longitude: 21, elevation: 19, elapsed: 40)
        try assertBody(point.positionBody(photo, point: position),
                       ["action": "position", "photo": 11, "waypoint_id": 2, "position": ["lat": -15, "lon": 21]])
        try assertBody(point.deletionBody(photo, expectedLast: false),
                       ["action": "delete", "photo": 11, "waypoint_id": 2, "expected_last": false])
        XCTAssertThrowsError(try point.coverBody(photo))
        let main = try XCTUnwrap(albums.first)
        XCTAssertThrowsError(try main.coverBody(photo))
        XCTAssertFalse(main.canAttach(photo))
    }

    func testPlaceRefreshAndAssignmentsUseTheAuthorizedLink() throws {
        let place = PhotoAlbum.place(id: 8, name: "Ort", visibility: "private", editable: false,
                                     latitude: 0, longitude: 0, photos: [])
        let json = """
        {"id":8,"name":"See","description":"","location":"","category":"Wasser","category_id":3,
         "color":"#fff","icon":"star","lat":50,"lon":10,"version":0,"visibility":"group","editable":true,
         "photos":["/api/assets/42"],"photo_info":{"/api/assets/42":{"id":42,"photo_id":8,"own":true,
            "position":{"lat":51,"lon":11,"source":"manual"}}}}
        """
        let updated = try XCTUnwrap(place.updated(from: Data(json.utf8)).first)
        XCTAssertNil(try place.editableSnapshot(from: Data(json.utf8)))
        XCTAssertNotNil(try updated.editableSnapshot(from: Data(json.utf8)))
        let changed = json.replacingOccurrences(of: "group", with: "public")
        XCTAssertNil(try updated.editableSnapshot(from: Data(changed.utf8)))
        let photo = try XCTUnwrap(updated.photoInfo["/api/assets/42"])
        XCTAssertEqual(photo.assignmentsPath, "/api/assets/42/assignments")
        XCTAssertTrue(updated.parentEditable && updated.canAttach(photo))
        XCTAssertFalse(updated.canUseAsCover(photo))
        try assertBody(updated.positionBody(photo, point: nil), ["action": "position", "photo": 42, "position": NSNull()])
        let links = Data(#"{"items":[{"kind":"place","name":"See","visibility":"group"}],"last":false}"#.utf8)
        let result = try JSONDecoder().decode(PhotoAssignments.self, from: links)
        XCTAssertEqual(result.items, [.init(kind: "place", name: "See", visibility: "group")])
        XCTAssertFalse(result.last)
        try assertBody(updated.deletionBody(photo, expectedLast: result.last),
                       ["action": "delete", "photo": 42, "expected_last": false])
        let foreign = json.replacingOccurrences(of: #""id":8"#, with: #""id":9"#)
        XCTAssertThrowsError(try place.updated(from: Data(foreign.utf8)))
    }

    func testInvalidOrMismatchedLinksCannotBeUsedForWrites() throws {
        let json = #"""
        {"id":1,"revision":2,"name":"Tour","editable":true,
         "photos":["/api/assets/3","/api/assets/5","/api/assets/0"],
         "photo_info":{"/api/assets/3":{"id":4,"photo_id":55,"own":true},
                       "/api/assets/5":{"id":5,"photo_id":0,"own":true},
                       "/api/assets/0":{"id":0,"photo_id":57,"own":true}}}
        """#
        let tour = try JSONDecoder().decode(Tour.self, from: Data(json.utf8))
        let album = try XCTUnwrap(PhotoAlbum.albums(for: tour).first)
        XCTAssertTrue(album.photoInfo.isEmpty)
        for photo in tour.photoInfo.values {
            XCTAssertThrowsError(try album.coverBody(photo))
            XCTAssertThrowsError(try album.deletionBody(photo, expectedLast: true))
            XCTAssertFalse(album.canEditPosition(photo))
            XCTAssertFalse(album.canAttach(photo))
        }
        let valid = try XCTUnwrap(galleryTour().photoInfo["/api/assets/4"])
        let invalid: [PhotoTarget] = [.tour(0), .place(-1), .visit(tour: -1, id: 1), .waypoint(tour: 1, id: 0)]
        for target in invalid {
            XCTAssertThrowsError(try target.attachment([valid]))
            XCTAssertThrowsError(try target.upload(Data([1])))
            XCTAssertThrowsError(try target.library(.all, radius: 250, source: nil, offset: 0))
        }
    }

    func testLibraryUsesAuthorizedAssetForPreviewAndReuse() throws {
        let json = #"""
        {"items":[{"id":42,"photo_id":5,"own":true,"taken_at":"2026-03-20T14:09:17+00:00",
                   "position":{"lat":50.1,"lon":10.2,"source":"gps"},"assigned":false,"distance":32},
                  {"id":43,"photo_id":6,"own":false,"assigned":true}],"next":48}
        """#
        let page = try JSONDecoder().decode(PhotoPage.self, from: Data(json.utf8))
        let photo = try XCTUnwrap(page.items.first)
        XCTAssertEqual(photo.url, "/api/assets/42")
        XCTAssertEqual(photo.photoID, 5)
        XCTAssertEqual(photo.position, PhotoPosition(lat: 50.1, lon: 10.2, source: "gps"))
        XCTAssertEqual(photo.distance, 32)
        XCTAssertEqual(page.next, 48)
        XCTAssertEqual(try PhotoInfo.preview(photo.url, size: 300), "/api/assets/42?size=300")
        let album = PhotoTarget.waypoint(tour: 8, id: 11)
        let data = try album.attachment([photo])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["action"] as? String, "attach")
        XCTAssertEqual(body["waypoint_id"] as? Int, 11)
        XCTAssertEqual(body["photos"] as? [Int], [42])
        XCTAssertNil(body["visit_id"])
        XCTAssertThrowsError(try album.attachment(page.items))
        XCTAssertThrowsError(try album.attachment([photo, photo]))
        XCTAssertThrowsError(try album.attachment([]))
    }

    func testAssetPreviewsRequireCanonicalLocalPath() {
        for path in ["https://example.org/api/assets/7", "/api/assets/7?url=1", "/api/assets/7/../8",
                     "/api/assets/0", "/api/assets/-1", "/api/assets/007", "/api/tours/7", ""] {
            XCTAssertThrowsError(try PhotoInfo.preview(path, size: 300))
        }
        XCTAssertThrowsError(try PhotoInfo.preview("/api/assets/7", size: 4096))
    }

    func testGalleryTargetsAndRadii() throws {
        let point = PhotoTarget.waypoint(tour: 1, id: 2)
        let visit = PhotoTarget.visit(tour: 1, id: 3)
        let place = PhotoTarget.place(4)
        XCTAssertEqual(PhotoFilter.radii, [50, 250, 1000, 5000])
        for radius in PhotoFilter.radii {
            XCTAssertEqual(try point.library(.nearby, radius: radius, source: nil, offset: 0),
                           "/api/photos?mode=nearby&offset=0&radius=\(radius)&tour_id=1&waypoint_id=2")
        }
        XCTAssertEqual(try visit.library(.route, radius: 250, source: nil, offset: 48),
                       "/api/photos?mode=route&offset=48&radius=250&tour_id=1&visit_id=3")
        XCTAssertEqual(try place.library(.tour, radius: 250, source: 5, offset: 0),
                       "/api/photos?mode=tour&offset=0&poi_id=4&source_id=5")
        XCTAssertThrowsError(try point.library(.nearby, radius: 20, source: nil, offset: 0))
        XCTAssertThrowsError(try place.library(.tour, radius: 50, source: nil, offset: 0))
        XCTAssertThrowsError(try visit.library(.nearby, radius: 50, source: nil, offset: 0))
        XCTAssertThrowsError(try place.library(.route, radius: 50, source: nil, offset: 0))
        XCTAssertThrowsError(try point.library(.all, radius: 50, source: nil, offset: -1))
        XCTAssertEqual(visit.endpoint, "/api/tours/1/photos")
        XCTAssertEqual(place.endpoint, "/api/pois/4/photos")
    }

    func testMultipartUploadCarriesOnlyDestinationAndJPEG() throws {
        let visit = PhotoTarget.visit(tour: 12, id: 34)
        let bytes = Data([0xff, 0xd8, 0xff, 0xd9])
        let upload = try visit.upload(bytes)
        let boundary = try XCTUnwrap(upload.contentType.split(separator: "=").last)
        let body = String(decoding: upload.body, as: UTF8.self)
        XCTAssertTrue(body.hasPrefix("--\(boundary)\r\n"))
        XCTAssertTrue(body.hasSuffix("\r\n--\(boundary)--\r\n"))
        XCTAssertTrue(body.contains("name=\"visit_id\"\r\n\r\n34\r\n"))
        XCTAssertTrue(body.contains("name=\"photos\"; filename=\"Foto.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"))
        XCTAssertNotNil(upload.body.range(of: bytes))
        XCTAssertFalse(body.contains("waypoint_id"))
        XCTAssertThrowsError(try visit.upload(Data()))
    }

    func testSharedTourIncludesPersonalVisitsAndSkipsUnsavedWaypoints() throws {
        let json = #"""
        {"id":7,"revision":3,"name":"Runde","visibility":"group","editable":false,
         "waypoints":[{"id":0,"name":"","lat":50.1,"lon":10.1},
                      {"id":2,"name":"Ziel","lat":50.2,"lon":10.2,"photos":["/api/assets/4"]}],
         "visits":[{"id":5,"date":"2026-12-30","photos":["/api/assets/6"]}]}
        """#
        let bytes = Data(json.utf8)
        let tour = try JSONDecoder().decode(Tour.self, from: bytes)
        let albums = PhotoAlbum.albums(for: tour)
        XCTAssertEqual(albums.map(\.id), [.tour(7), .waypoint(tour: 7, id: 2), .visit(tour: 7, id: 5)])
        XCTAssertEqual(albums.map(\.editable), [false, false, true])
        XCTAssertEqual(albums.last?.visibility, "group")
        XCTAssertEqual(albums.last?.paths, ["/api/assets/6"])
        let visit = try XCTUnwrap(albums.last)
        XCTAssertEqual(try visit.updated(from: bytes).map(\.id), albums.map(\.id))
        let foreign = json.replacingOccurrences(of: #""id":7"#, with: #""id":8"#)
        XCTAssertThrowsError(try visit.updated(from: Data(foreign.utf8)))
    }

    func testSpatialSearchIncludesPointAndRouteButDoesNotBridgeGaps() {
        let first = RoutePoint(latitude: 0, longitude: 0)
        let nearby = PhotoSearchArea(lines: [[first]], radius: 50)
        XCTAssertEqual(nearby.distance(lat: 0.0004, lon: 0), 44)
        XCTAssertNil(nearby.distance(lat: 0.0005, lon: 0))
        let line = (0...70).map { RoutePoint(latitude: 0, longitude: Double($0) / 100) }
        let route = PhotoSearchArea(lines: [line, [], [RoutePoint(latitude: 0, longitude: 1)]], radius: 250)
        XCTAssertEqual(route.distance(lat: 0.001, lon: 0.645), 111)
        XCTAssertNil(route.distance(lat: 0, lon: 0.85))
        XCTAssertEqual(route.distance(lat: 0, lon: 1), 0)
        let dateLine = PhotoSearchArea(lines: [[RoutePoint(latitude: 0, longitude: 179.999)]], radius: 250)
        XCTAssertEqual(dateLine.distance(lat: 0, lon: -179.999), 222)
    }
}
