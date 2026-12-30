import XCTest
@testable import WanderCore

final class PhotoLibraryTests: XCTestCase {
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
