import XCTest
@testable import VorratCore

final class CoreTests: XCTestCase {
    let code = "4006381333931"
    func testScanRequiresDeparture() {
        var gate = ScanGate()
        XCTAssertTrue(ScanGate.valid("12345670"))
        XCTAssertFalse(ScanGate.valid("12345671"))
        XCTAssertTrue(ScanGate.valid("0012345678905"))
        gate.frame([55, 10], clear: true, time: 0)
        XCTAssertEqual(gate.observe(code, centered: true, time: 0), .none)
        XCTAssertEqual(gate.observe(code, centered: true, time: 0.1), .accepted(code))
        for i in 1...60 {
            gate.frame([10, 200], clear: false, time: 0.1 + Double(i) / 10)
        }
        XCTAssertEqual(gate.observe(code, centered: true, time: 8), .held)
        for i in 1...16 {
            gate.frame([10, 200], clear: true, time: 8 + Double(i) / 10)
        }
        XCTAssertFalse(gate.locked)
        XCTAssertEqual(gate.observe(code, centered: true, time: 10), .none)
        XCTAssertEqual(gate.observe(code, centered: true, time: 10.1), .accepted(code))
    }

    func testJitterAndExposureCannotCountSamePackAgain() {
        var gate = ScanGate()
        gate.frame([20, 130, 70], clear: true, time: 0)
        _ = gate.observe(code, centered: true, time: 0.01)
        XCTAssertEqual(gate.observe(code, centered: true, time: 0.05), .accepted(code))
        for i in 1...40 {
            let time = Double(i) * 0.2
            _ = gate.observe(code, centered: false, time: time)
            XCTAssertEqual(gate.observe(code, centered: true, time: time + 0.05), .held)
            XCTAssertEqual(gate.observe(code, centered: true, time: time + 0.1), .held)
        }
        for i in 1...40 {
            gate.frame([90, 200, 140], clear: true, time: 8.1 + Double(i) / 10)
        }
        XCTAssertEqual(gate.observe(code, centered: true, time: 12.2), .held)
        for i in 1...10 {
            gate.frame([160, 20, 70], clear: true, time: 12.2 + Double(i) / 10)
        }
        XCTAssertEqual(gate.observe(code, centered: true, time: 13.25), .held)
        XCTAssertEqual(gate.observe("12345670", centered: true, time: 13.3), .none)
        XCTAssertEqual(gate.observe("12345670", centered: true, time: 13.35), .accepted("12345670"))
    }

    func testDepartureMustBeContinuousAndHeldForTwoSeconds() {
        var gate = ScanGate()
        gate.frame([10, 210], clear: true, time: 0)
        _ = gate.observe(code, centered: true, time: 0.01)
        _ = gate.observe(code, centered: true, time: 0.05)
        for i in 1...18 { gate.frame([210, 10], clear: true, time: Double(i) / 10) }
        XCTAssertTrue(gate.locked)
        gate.interrupt()
        for i in 1...6 { gate.frame([210, 10], clear: true, time: 5 + Double(i) / 10) }
        XCTAssertEqual(gate.observe(code, centered: true, time: 5.7), .held)
    }

    func testNewScanDoesNotIncreaseFailedRow() {
        var log = Journal()
        let id = UUID()
        log.append(Command(item: id, kind: "scan", location: 1, direction: "add", barcode: code))
        log.receive(Job(id: id, seq: 1, status: "failed", booked: false), stream: true)
        log.append(Command(item: UUID(), kind: "scan", location: 1, direction: "add", barcode: code))
        XCTAssertEqual(log.groups.map(\.count), [1, 1])
    }

    func testPlusCopiesDateIntoEveryScanButCameraKeepsDatesIndependent() throws {
        var log = Journal()
        let id = UUID()
        log.append(Command(item: id, kind: "scan", location: 2, direction: "add", barcode: code))
        log.outgoing.removeAll()
        log.receive(Job(id: id, seq: 1, status: "booked", booked: true, expires: "2027-04-27"), stream: true)
        let second = try XCTUnwrap(log.duplicate(group: id))
        let third = try XCTUnwrap(log.duplicate(group: id))
        XCTAssertEqual(log.outgoing.map(\.item), [second.id, third.id])
        XCTAssertEqual(log.outgoing.map(\.kind), ["scan", "scan"])
        XCTAssertEqual(log.outgoing.map(\.expires), ["2027-04-27", "2027-04-27"])
        XCTAssertTrue(log.outgoing.allSatisfy { $0.barcode == code && $0.location == 2 && $0.direction == "add" })
        XCTAssertEqual(Set(log.packs.map(\.id)).count, 3)
        log.append(Command(item: UUID(), kind: "scan", location: 2, direction: "add", barcode: code))
        XCTAssertNil(log.packs[0].expiry)
        XCTAssertNil(log.duplicate(group: id)?.expiry)
        XCTAssertNil(log.outgoing.last?.expires)
        XCTAssertEqual(log.groups.map(\.count), [5])
        XCTAssertEqual(log.packs.last?.expiry, "2027-04-27")
    }

    func testPendingDateSurvivesEarlierBookingAndRestart() throws {
        var log = Journal()
        let id = UUID()
        log.append(Command(item: id, kind: "scan", location: 2, direction: "add", barcode: code))
        let edit = Command(item: id, kind: "date", expires: "2027-06-30")
        log.enqueue(edit)
        log.receive(Job(id: id, seq: 1, status: "booked", booked: true, last: log.outgoing.first?.id), stream: true)
        log.outgoing.removeAll()
        log = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(log.packs[0].expiry, edit.expires)
        XCTAssertEqual(log.duplicate(group: id)?.expiry, edit.expires)
        XCTAssertEqual(log.outgoing.last?.expires, edit.expires)
        log.receive(Job(id: id, seq: 2, status: "booked", booked: true, expires: edit.expires, last: edit.id), stream: true)
        XCTAssertNil(log.packs.last?.pendingDate)
        XCTAssertEqual(log.packs.last?.expiry, edit.expires)
    }

    func testClearedDateOverridesOlderUpdatesAndRejectedChangeRollsBack() throws {
        var log = Journal()
        let id = UUID()
        log.append(Command(item: id, kind: "scan", location: 1, direction: "add", barcode: code))
        let edit = Command(item: id, kind: "date", expires: "2027-04-12")
        let clear = Command(item: id, kind: "date")
        log.enqueue(edit)
        log.enqueue(clear)
        log.receive(Job(id: id, seq: 2, status: "booked", booked: true, expires: edit.expires, last: edit.id), stream: true)
        XCTAssertNil(log.packs[0].expiry)
        let copy = try XCTUnwrap(log.duplicate(group: id))
        XCTAssertNil(copy.expiry)
        XCTAssertNil(log.outgoing.last?.expires)
        XCTAssertTrue(log.dropUnsent(copy.id))
        log.reject(clear, reason: "Test")
        XCTAssertEqual(log.packs[0].expiry, edit.expires)
        XCTAssertNil(log.packs[0].pendingDate)
    }

    func testHistoryPlusDoesNotReplaceCurrentScanOrCopyDateToWithdrawal() throws {
        var log = Journal()
        let previous = UUID(), current = UUID()
        log.append(Command(item: previous, kind: "scan", location: 1, direction: "add", barcode: code))
        log.enqueue(Command(item: previous, kind: "date", expires: "2027-04-27"))
        log.append(Command(item: current, kind: "scan", location: 3, direction: "remove", barcode: code))
        log.receive(Job(id: current, seq: 2, status: "booked", booked: true, expires: "2027-08-22"), stream: true)
        let history = try XCTUnwrap(log.duplicate(group: previous))
        XCTAssertEqual(history.expiry, "2027-04-27")
        XCTAssertEqual(history.location, 1)
        XCTAssertEqual(log.currentGroup, current)
        XCTAssertEqual(log.packs.first?.id, current)
        XCTAssertEqual(log.groups.map(\.count), [1, 2])
        let withdrawal = try XCTUnwrap(log.duplicate(group: current))
        XCTAssertNil(withdrawal.expiry)
        XCTAssertNil(log.outgoing.last?.expires)
        XCTAssertEqual(log.outgoing.last?.direction, "remove")
        log.packs[0].cancelling = true
        XCTAssertNil(log.duplicate(group: current))
    }

    func testManualPlusKeepsDateAndRequiresSeparateConfirmation() throws {
        var log = Journal()
        let id = UUID()
        log.packs = [Pack(id: id, group: id, direction: "add", location: 1, barcode: nil,
                          draft: Details(name: "Senf"), localDate: "2027-04-27")]
        let copy = try XCTUnwrap(log.duplicate(group: id))
        XCTAssertTrue(copy.reviewing)
        XCTAssertEqual(copy.expiry, "2027-04-27")
        XCTAssertEqual(copy.title, "Senf")
        XCTAssertTrue(log.outgoing.isEmpty)
    }

    func testDate() {
        XCTAssertEqual(ShelfDate.reliable("03.04.27", "03.04.2027", year: 2027), "2027-04-03")
        XCTAssertEqual(ShelfDate.candidates("27.04.2027 L208261220"), ["2027-04-27"])
        XCTAssertTrue(ShelfDate.candidates("29.02.27 04.27.2027").isEmpty)
        XCTAssertEqual(ShelfDate.candidates("29.02.28"), ["2028-02-29"])
        XCTAssertNil(ShelfDate.reliable("03.04.27 04.05.27", "03.04.27", year: 2027))
        XCTAssertNil(ShelfDate.reliable("Prod. 03.04.27", "03.04.27", year: 2027))
    }
    func testOrderAndStaleResults() throws {
        var log = Journal()
        for direction in ["add","add","remove"] {
            log.append(Command(item: UUID(), kind: "scan", location: 1, direction: direction, barcode: code))
        }
        XCTAssertEqual(log.groups.map(\.count), [1,2])
        let first = log.packs[2].id
        log.receive(Job(id: first, seq: 4, status: "booked", booked: true), stream: false)
        log.receive(Job(id: first, seq: 2, status: "queued", booked: false), stream: true)
        XCTAssertTrue(log.packs[2].job!.booked)
        XCTAssertEqual(log.cursor, 2)
        XCTAssertEqual(try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(log)).outgoing.count, 3)
    }
    func testStock() {
        let a = Lot(id: 1, food: 1, location: 1, name: "Mehl", amount: "500", expected: "", unit: "g", barcode: code)
        let b = Lot(id: 2, food: 1, location: 1, name: "Mehl", amount: "1", expected: "", unit: "kg", barcode: code, expires: "2027-04-12")
        let stock = Stock(entries: [a,b])
        XCTAssertEqual(stock.articles.first?.quantity, "1,5 kg")
        XCTAssertEqual(stock.filter(stock.articles, location: 2, query: code).first?.first.id, 2)
        XCTAssertTrue(stock.filter(stock.articles, location: 2, query: "").isEmpty)
    }
}

extension CoreTests {
    func testInterruptedRequestNeverBecomesANewScan() {
        var log = Journal()
        let id = UUID()
        log.append(Command(item: id, kind: "scan", location: 1, direction: "add", barcode: code))
        XCTAssertTrue(log.dropUnsent(id))
        XCTAssertTrue(log.outgoing.isEmpty)
        log.append(Command(item: id, kind: "scan", location: 1, direction: "add", barcode: code))
        log.packs[0].sent = true
        XCTAssertFalse(log.dropUnsent(id))
        XCTAssertEqual(log.outgoing[0].item, id)
        log.packs[0].lookup = "running"
        XCTAssertEqual(log.interruptLookups(), [id])
        XCTAssertNil(log.packs[0].lookup)
        XCTAssertNotNil(log.suggestions[code])
    }

    func testWebEvidenceAndTextOnlyOutput() throws {
        let link = "https://food.example.org/products/" + code
        func mock(_ source: String, _ conflict: Bool) throws -> Data {
            let item: [String:Any] = ["name":"Mehl", "barcode":code, "source":source, "conflict":conflict]
            let text = String(decoding: try JSONSerialization.data(withJSONObject: item), as: UTF8.self)
            let lookup: [String:Any] = ["type":"web_search_call", "action":["sources":[["url":link]]]]
            let result: [String:Any] = ["type":"message", "content":[["type":"output_text","text":text]]]
            return try JSONSerialization.data(withJSONObject: ["output":[lookup,result]])
        }
        XCTAssertEqual(try ProductResponse.parse(mock(link, false), code: code).url, link)
        XCTAssertThrowsError(try ProductResponse.parse(mock(link, false), code: "12345670"))
        XCTAssertThrowsError(try ProductResponse.parse(mock(link, true), code: code))
        XCTAssertThrowsError(try ProductResponse.parse(mock("https://fake.example.org", false), code: code))
        let completion = ["choices":[["message":["content":#"{"name":"Reis","package_amount":500,"package_unit":"g"}"#]]]]
        let answer = try ProductResponse.parse(JSONSerialization.data(withJSONObject: completion), code: nil)
        XCTAssertEqual(answer.details.package_amount, "500")
        XCTAssertNil(answer.url)
    }
}
