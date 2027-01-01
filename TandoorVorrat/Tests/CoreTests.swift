import XCTest
@testable import VorratCore

final class CoreTests: XCTestCase {
    let code = "4006381333931"
    func testScanRequiresDeparture() {
        var gate = ScanGate()
        XCTAssertTrue(ScanGate.valid("12345670"))
        XCTAssertFalse(ScanGate.valid("12345671"))
        XCTAssertTrue(ScanGate.valid("0012345678905"))
        gate.frame([55, 10], clear: true, absent: true)
        XCTAssertEqual(gate.observe(code, centered: true, time: 0), .none)
        XCTAssertEqual(gate.observe(code, centered: true, time: 0.1), .accepted(code))
        for _ in 0..<12 { gate.frame([180, 90], clear: false, absent: true) }
        XCTAssertEqual(gate.observe(code, centered: true, time: 8), .held)
        for _ in 0..<4 { gate.frame([180, 90], clear: true, absent: true) }
        XCTAssertEqual(gate.observe(code, centered: true, time: 9), .none)
        XCTAssertEqual(gate.observe(code, centered: true, time: 9.1), .accepted(code))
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
