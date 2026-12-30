import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import WanderCore

final class ServerTests: XCTestCase {
    private let config = try! ServerConfiguration(origin: "WANDER.example.org/", authentik: "https://id.example.org")

    func testStrictOrigins() throws {
        XCTAssertEqual(config.origin.absoluteString, "https://wander.example.org")
        for value in ["", "http://wander.example.org", "https://wander.example.org/x", "wander.example.org#foo",
                      "https://username@wander.example.org", "https://id.example.org?a=1", "host:65536"] {
            XCTAssertThrowsError(try ServerConfiguration(origin: value), value)
        }
    }

    func testAuthentikRedirects() throws {
        func destination(_ input: String) throws -> ServerConfiguration.LoginDestination {
            config.destination(try XCTUnwrap(URL(string: input)))
        }
        XCTAssertEqual(try destination("https://wander.example.org/auth/login/"), .allow)
        XCTAssertEqual(try destination("https://id.example.org/application/o/authorize/?state=test"), .allow)
        XCTAssertEqual(try destination("https://id.example.org/if/flow/default-authentication-flow/"), .allow)
        XCTAssertEqual(try destination("https://wander.example.org/auth/callback/?code=test&state=test"), .allow)
        XCTAssertEqual(try destination("https://wander.example.org/"), .complete)
        for other in ["http://id.example.org/", "https://id.example.org:8443/", "https://id.example.org.other.invalid/",
                      "https://wander.example.org/api/tours", "https://id.example.org@third.example.org/", "file:///"] {
            XCTAssertEqual(try destination(other), .reject, other)
        }
    }

    func testTransferOnlyHostSpecificProtectedDjangoCookie() throws {
        func cookie(_ origin: URL, attributes: String = "Secure; HttpOnly") throws -> HTTPCookie {
            let line = "sessionid=fixture; Path=/; Expires=Wed, 01 Jan 2042 00:00:00 GMT; SameSite=Lax; " + attributes
            return try XCTUnwrap(HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": line], for: origin).first)
        }
        let otherCookies = try [
            cookie(XCTUnwrap(config.authentik)),
            cookie(config.origin, attributes: "HttpOnly"),
            cookie(config.origin, attributes: "Secure"),
            cookie(config.origin, attributes: "Secure; HttpOnly; Domain=.example.org")
        ]
        XCTAssertNil(config.djangoCookie(in: otherCookies))
        let appCookie = try cookie(config.origin)
        let accepted = config.djangoCookie(in: otherCookies + [appCookie])
        XCTAssertEqual(accepted?.domain, config.origin.host)
        XCTAssertEqual(accepted?.name, "sessionid")
    }

    func testSessionContractAndCSRF() throws {
        let data = Data(#"{"auth":"oidc","user":{"id":7,"name":"Nora"},"groups":[{"id":2,"name":"Familie"}],"csrf":"test","public":true}"#.utf8)
        let session = try JSONDecoder().decode(WanderSession.self, from: data)
        XCTAssertEqual(session.user?.id, 7)
        XCTAssertEqual(session.groups?.first?.name, "Familie")
        XCTAssertEqual(session.auth, .oidc)
        XCTAssertEqual(session.publicRead, true)
        let body = Data("{}".utf8)
        for path in ["https://other.example.org", "//other.example.org", "/api/../../target"] {
            XCTAssertThrowsError(try config.request(path, body: body, csrf: session.csrf))
        }
        XCTAssertThrowsError(try config.request("/api/logout", body: body))
        let request = try config.request("/api/logout", body: body, csrf: session.csrf)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), config.origin.absoluteString)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-CSRFToken"), "test")
        let search = try config.request("/api/geocode?q=Bad%20Harzburg")
        XCTAssertEqual(search.url?.query, "q=Bad%20Harzburg")
        XCTAssertNil(search.value(forHTTPHeaderField: "X-CSRFToken"))
    }

    private func tour() throws -> Tour {
        let json = #"""
        {"id":5,"revision":11,"name":"Berg","line":[[[10,49],[11,50]]],
         "segments":[{"points":[[10,49,null,0],[10.5,49.5,750,500],[11,50,680,600]]}],
         "waypoints":[{"id":0,"name":"Tal","lat":49,"lon":10},{"id":0,"name":"Gipfel","lat":50,"lon":11}],
         "visits":[{"id":1,"date":"2026-03-01","track":null},{"id":2,"date":null,"track":"/api/assets/1"}]}
        """#
        return try JSONDecoder().decode(Tour.self, from: Data(json.utf8))
    }

    func testDetailsPreferFullSegments() throws {
        let tour = try tour()
        XCTAssertTrue(tour.isDetail)
        XCTAssertEqual(tour.lines[0].count, 3)
        XCTAssertEqual(tour.lines[0][1].latitude, 49.5)
        XCTAssertEqual(tour.lines[0][1].elevation, 750)
        XCTAssertNotEqual(tour.waypoints[0].id, tour.waypoints[1].id)
        XCTAssertEqual(try JSONDecoder().decode(Tour.self, from: JSONEncoder().encode(tour)), tour)
        XCTAssertThrowsError(try JSONDecoder().decode(RoutePoint.self, from: Data("[10,91]".utf8)))
        let oversized = Data(#"{"id":1,"revision":1,"name":"X","duration":1e300}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(Tour.self, from: oversized))
    }

    func testGPXToExistingOrNewVisit() throws {
        func upload(_ visit: Int?) throws -> (String?, String) {
            let request = try config.upload(gpx: Data("<gpx/>".utf8), to: tour(), date: Date(), visitID: visit, csrf: "test")
            let type = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
            XCTAssertTrue(type.hasPrefix("multipart/form-data; boundary="))
            let boundary = try XCTUnwrap(type.split(separator: "=").last)
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(body.contains("name=\"track\"; filename=\"Tour.gpx\""))
            XCTAssertTrue(body.hasSuffix("\r\n\r\n<gpx/>\r\n--\(boundary)--\r\n"))
            return (request.url?.path, body)
        }
        let (newPath, newBody) = try upload(nil)
        XCTAssertEqual(newPath, "/api/tours/5/visits")
        XCTAssertTrue(newBody.contains("name=\"revision\"\r\n\r\n11\r\n"))
        XCTAssertTrue(newBody.contains("name=\"date\""))
        let (path, body) = try upload(1)
        XCTAssertEqual(path, "/api/visits/1/track")
        XCTAssertFalse(body.contains("revision"))
        XCTAssertThrowsError(try upload(2))
        XCTAssertThrowsError(try upload(3))
    }
}
