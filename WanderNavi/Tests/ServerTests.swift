import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import WanderCore

final class ServerTests: XCTestCase {
    private let config = try! ServerConfiguration(origin: "WANDER.example.org/")

    func testPhotosRequireMatchingSessionAndGuestsCanOnlyReadPublicData() throws {
        func session(_ raw: String) throws -> WanderSession {
            try JSONDecoder().decode(WanderSession.self, from: Data(raw.utf8))
        }
        let member = try session(#"{"auth":"oidc","user":{"id":7,"name":"Nora"},"csrf":"test","public":true}"#)
        let guest = try session(#"{"auth":"oidc","csrf":"test","public":true}"#)
        let locked = try session(#"{"auth":"oidc","csrf":"test","public":false}"#)
        for writing in [true, false] {
            XCTAssertTrue(member.permitsPhotoRequest(account: 7, writing: writing))
            XCTAssertFalse(member.permitsPhotoRequest(account: nil, writing: writing))
            XCTAssertFalse(member.permitsPhotoRequest(account: 8, writing: writing))
            XCTAssertFalse(guest.permitsPhotoRequest(account: 7, writing: writing))
            XCTAssertFalse(locked.permitsPhotoRequest(account: nil, writing: writing))
        }
        XCTAssertFalse(guest.permitsPhotoRequest(account: nil, writing: true))
        XCTAssertTrue(guest.permitsPhotoRequest(account: nil, writing: false))
    }

    func testStrictOrigins() throws {
        XCTAssertEqual(config.origin.absoluteString, "https://wander.example.org")
        for value in ["", "http://wander.example.org", "https://wander.example.org/x", "wander.example.org#foo",
                      "https://username@wander.example.org", "https://id.example.org?a=1", "host:65536"] {
            XCTAssertThrowsError(try ServerConfiguration(origin: value), value)
        }
    }

    func testAppLoginUsesOnlyConfiguredServer() throws {
        let server = try ServerConfiguration(origin: "https://wander.example.org:8443/")
        let attempt = AppLoginAttempt()
        let next = AppLoginAttempt()
        XCTAssertNotEqual(attempt.state, next.state)
        XCTAssertNotEqual(attempt.verifier, next.verifier)
        XCTAssertNotNil(attempt.state.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
        XCTAssertNotNil(attempt.verifier.range(of: "^[0-9a-f]{64}$", options: .regularExpression))
        let challenge = String(repeating: "a1", count: 32)
        let start = try attempt.loginURL(on: server, challenge: challenge)
        XCTAssertEqual(start.absoluteString, "https://wander.example.org:8443/auth/login/?app_state=\(attempt.state)&app_challenge=\(challenge)")
        XCTAssertFalse(start.absoluteString.contains(attempt.verifier))
        let code = String(repeating: "3b", count: 32)
        let callback = try XCTUnwrap(URL(string: "wandernavi://auth/complete?state=\(attempt.state)&code=\(code)"))
        XCTAssertEqual(try attempt.code(from: callback), code)
        XCTAssertThrowsError(try next.code(from: callback))
        let request = try attempt.exchangeRequest(on: server, code: code, csrf: "test")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://wander.example.org:8443/api/auth/exchange")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), server.origin.absoluteString)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-CSRFToken"), "test")
        let data = try XCTUnwrap(request.httpBody)
        XCTAssertEqual(try JSONDecoder().decode([String:String].self, from: data), ["code": code, "verifier": attempt.verifier])
        XCTAssertThrowsError(try attempt.exchangeRequest(on: server, code: code, csrf: ""))
    }

    func testRejectsUnrelatedAndAmbiguousCallbacks() throws {
        let attempt = AppLoginAttempt()
        let code = String(repeating: "ab", count: 32)
        let query = "state=\(attempt.state)&code=\(code)"
        for prefix in ["https://auth/complete", "wandernavi://auth.other/complete",
                       "wandernavi://auth:443/complete", "wandernavi://user@auth/complete",
                       "wandernavi://auth/complete/", "wandernavi://auth/%63omplete"] {
            let callback = try XCTUnwrap(URL(string: "\(prefix)?\(query)"))
            XCTAssertThrowsError(try attempt.code(from: callback), prefix)
        }
        for input in ["code=\(code)", "state=\(attempt.state)", query + "#fragment",
                      query + "&state=\(attempt.state)", query + "&code=\(code)", query + "&error=failed",
                      query + "&extra=1", query + "a", String(query.dropLast()),
                      "state=\(attempt.state)&code=\(code.uppercased())", "state=\(attempt.state)&error=other"] {
            let callback = try XCTUnwrap(URL(string: "wandernavi://auth/complete?\(input)"))
            XCTAssertThrowsError(try attempt.code(from: callback)) { error in
                XCTAssertEqual(error.localizedDescription, WanderError.invalidCallback.localizedDescription)
            }
        }
    }

    func testAppLoginCapabilityAndCallbackErrors() throws {
        let data = Data(#"{"auth":"oidc","user":null,"csrf":"test","appLogin":true}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(WanderSession.self, from: data).appLogin, true)
        let local = Data(#"{"auth":"local","user":null,"csrf":"test"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(WanderSession.self, from: local).appLogin)
        let attempt = AppLoginAttempt()
        for (error, message) in [("failed", "fehlgeschlagen"), ("unavailable", "nicht erreichbar"), ("denied", "Freigabe")] {
            let callback = try XCTUnwrap(URL(string: "wandernavi://auth/complete?state=\(attempt.state)&error=\(error)"))
            XCTAssertThrowsError(try attempt.code(from: callback)) { failure in
                XCTAssertTrue(failure.localizedDescription.contains(message))
            }
        }
    }

    func testTransferOnlyHostSpecificProtectedDjangoCookie() throws {
        func cookie(_ origin: URL, attributes: String = "Secure; HttpOnly") throws -> HTTPCookie {
            let line = "sessionid=fixture; Path=/; Expires=Wed, 01 Jan 2042 00:00:00 GMT; SameSite=Lax; " + attributes
            return try XCTUnwrap(HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": line], for: origin).first)
        }
        let otherCookies = try [
            cookie(XCTUnwrap(URL(string: "https://id.example.org"))),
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
        let id = UUID()
        let target = try XCTUnwrap(RecordingTour(tour(), scope: config.origin.absoluteString + "#1"))
        func upload(_ visit: Int?) throws -> (String?, String) {
            let assignment = try RecordingUpload(target: target, visitID: visit, day: "2026-03-01")
            let request = try config.upload(gpx: Data("<gpx/>".utf8), recordingID: id, assignment: assignment, csrf: "test")
            let type = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
            XCTAssertTrue(type.hasPrefix("multipart/form-data; boundary="))
            let boundary = try XCTUnwrap(type.split(separator: "=").last)
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(body.contains("name=\"recording_id\"\r\n\r\n\(id.uuidString)\r\n"))
            XCTAssertTrue(body.contains("name=\"revision\"\r\n\r\n11\r\n"))
            XCTAssertTrue(body.contains("name=\"track\"; filename=\"Tour.gpx\""))
            XCTAssertTrue(body.hasSuffix("\r\n\r\n<gpx/>\r\n--\(boundary)--\r\n"))
            return (request.url?.path, body)
        }
        let (newPath, newBody) = try upload(nil)
        XCTAssertEqual(newPath, "/api/tours/5/visits")
        XCTAssertTrue(newBody.contains("name=\"date\"\r\n\r\n2026-03-01\r\n"))
        let (path, body) = try upload(1)
        XCTAssertEqual(path, "/api/visits/1/track")
        XCTAssertTrue(body.contains("name=\"tour_id\"\r\n\r\n5\r\n"))
        XCTAssertFalse(body.contains("name=\"date\""))
        XCTAssertThrowsError(try upload(2))
        XCTAssertThrowsError(try upload(3))
    }
}
