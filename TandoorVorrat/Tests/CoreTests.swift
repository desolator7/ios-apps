#if canImport(CoreGraphics)
import CoreGraphics
#endif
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
        XCTAssertEqual(ShelfDate.reliable(["03.04.27", "03.04.2027"], year: 2027), "2027-04-03")
        XCTAssertEqual(ShelfDate.candidates("27.04.2027 L208261220"), ["2027-04-27"])
        XCTAssertTrue(ShelfDate.candidates("29.02.27 04.27.2027").isEmpty)
        XCTAssertEqual(ShelfDate.candidates("29.02.28"), ["2028-02-29"])
        XCTAssertNil(ShelfDate.reliable(["03.04.27 04.05.27", "03.04.27"], year: 2027))
        XCTAssertNil(ShelfDate.reliable(["Prod. 03.04.27", "03.04.27"], year: 2027))
    }

    func testPrintedBestBeforeDates() {
        let cases = [
            ("PROD: 19/01/2026\nMHD: 19/01/2028\nLOT NO: 2715.312001020", "2028-01-19"),
            ("30.07.2023.", "2023-07-30"),
            ("3O.O7.2O23", "2023-07-30"),
            ("MHD:2I,01,20", "2020-01-21"),
            ("27 04 2027", "2027-04-27"),
            ("Best before\nMindestens haltbar bis\n12/2023\nVN/600/III/003", "2023-12-31"),
            ("1857607 DE\n04/2020\nL454070", "2020-04-30"),
            ("MHD:21.01.20", "2020-01-21"),
            ("02/2028", "2028-02-29"),
            ("MHD 02.2027", "2027-02-28"),
            ("01-09-27", "2027-09-01"),
            ("19 / 01 / 2028", "2028-01-19")
        ]
        for (text, expected) in cases {
            XCTAssertEqual(ShelfDate.reliable([text, text], year: 2027), expected, text)
        }
    }

    func testExpiryLabelsAndManufacturingDates() {
        for label in ["PROD", "MFG", "MFD", "M.F.G.", "Manufactured on", "Production date",
                      "Date of manufacture", "Packed on", "PKD", "PRD", "D.O.P.", "LOT", "Batch", "Hergestellt am"] {
            let text = "\(label): 19/01/2026"
            XCTAssertNil(ShelfDate.reliable([text, text], year: 2027), label)
            XCTAssertNil(ShelfDate.reliable([text, "19/01/2026", "19/01/2026"], year: 2027), label)
        }
        for label in ["Best Before", "Best before end", "BEST BY", "Best-Before", "Best Bef.", "Best if used by", "BB", "BBE",
                      "B.B.E.", "B/B", "BBD", "EXP", "EXPIRY DATE", "Use by", "MHD", "Mind. haltbar bis"] {
            let first = "MFG 19/01/2026 \(label): 19/01/2028"
            let second = "\(label)\n19.01.28\nProduction date: 19.01.26"
            XCTAssertEqual(ShelfDate.reliable([first, second], year: 2027), "2028-01-19", label)
        }
        let fragments: [(text: String, box: CGRect)] = [
            ("19/01/28", CGRect(x: 0.4, y: 0.51, width: 0.35, height: 0.05)),
            ("MFG", CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.05)),
            ("19/01/26", CGRect(x: 0.4, y: 0.6, width: 0.35, height: 0.05)),
            ("BBE", CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.05))
        ]
        let lines = ShelfDate.lines(fragments)
        XCTAssertEqual(lines, "MFG 19/01/26\nBBE 19/01/28")
        XCTAssertEqual(ShelfDate.reliable([lines, "", "19 01 2028"], year: 2027), "2028-01-19")
    }

    func testDoNotGuessInvalidOrConflictingDates() {
        for text in ["31/04/2027", "29 02 2027", "12/27", "13/2027", "LOT 04/2020",
                     "04/27/2027", "123456789", "2715.312001020", "BBE 30.02.2027 01/2027",
                     "EXP 27.01.27 BBE 28.01.27", "PROD / EXP 30.12.2026", "PROD 01.02.26\n03.04.27", "01.02.27 03.04.27"] {
            XCTAssertNil(ShelfDate.reliable([text, text], year: 2027), text)
        }
        XCTAssertNil(ShelfDate.reliable(["", "27 04 2027", ""], year: 2027))
        XCTAssertNil(ShelfDate.reliable(["27.04.27", "28.04.27", "27.04.27"], year: 2027))
        XCTAssertNil(ShelfDate.reliable(["01/01/99", "01/01/99"], year: 2027))
    }

    func testNumericDateField() throws {
        for (input, shown, expected) in [("27042027", "27.04.2027", "2027-04-27"),
                                          ("030427", "03.04.27", "2027-04-03"),
                                          ("210120", "21.01.20", "2020-01-21"),
                                          ("122023", "12.2023", "2023-12-31"),
                                          ("042020", "04.2020", "2020-04-30"),
                                          ("022028", "02.2028", "2028-02-29")] {
            var text = ""
            for digit in input { text = try XCTUnwrap(ShelfDate.formatInput(text + String(digit))) }
            XCTAssertEqual(text, shown)
            XCTAssertEqual(ShelfDate.manual(text), expected)
            while !text.isEmpty {
                let shorter = try XCTUnwrap(ShelfDate.formatInput(String(text.dropLast())))
                XCTAssertLessThan(shorter.count, text.count)
                text = shorter
            }
        }
        XCTAssertEqual(ShelfDate.formatInput("19/01/2028"), "19.01.2028")
        XCTAssertEqual(ShelfDate.formatInput("27 04 2027"), "27.04.2027")
        for text in ["", "1220", "01012", "2704202", "31022027", "290227", "123456789", "X120127"] {
            XCTAssertNil(ShelfDate.manual(text), text)
        }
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

final class StockSwipeTests: XCTestCase {
    private func lot(_ id: Int, place: Int = 1, unit: String = "Stück", code: String = "4006381333931") -> Lot {
        Lot(id: id, food: 10, location: place, name: "Nudeln", amount: "1", expected: "revision-\(id)",
            unit: unit, barcode: code, expires: "2027-04-27")
    }

    private func journal() -> Journal {
        var log = Journal()
        log.stock.locations = [Location(id: 1, name: "Schrank"), Location(id: 2, name: "Keller")]
        log.stock.entries = [lot(1), lot(2), lot(3), lot(4), lot(5, place: 2), lot(6, unit: "Dose"), lot(7, code: "12345670")]
        log.selected = 2
        return log
    }

    func testSwipeArticleUsesExactSearchResultAcrossLocations() throws {
        var log = journal()
        let rows = log.stock.filter(log.stock.articles, location: log.selected, query: "Nudeln")
        let row = try XCTUnwrap(rows.first { $0.id == lot(1).key })
        let target = StockSelection.article(row)
        XCTAssertTrue(target.description(in: log.stock).contains("Schrank"))
        XCTAssertTrue(log.beginRemoval(target))
        XCTAssertFalse(log.beginRemoval(target))
        XCTAssertFalse(log.beginEdit(Command(item: UUID(), kind: "manage")))
        var ids = Set<UUID>()
        for n in 1...4 {
            XCTAssertEqual(log.outgoing.count, 1)
            let cmd = log.outgoing.removeFirst()
            XCTAssertTrue(ids.insert(cmd.item).inserted)
            XCTAssertEqual(cmd.kind, "manage")
            XCTAssertEqual(cmd.location, 1)
            XCTAssertEqual(cmd.entry, n)
            XCTAssertEqual(cmd.expected, "revision-\(n)")
            XCTAssertEqual(cmd.action, "set")
            XCTAssertEqual(cmd.amount, "0")
            log.receive(Job(id: cmd.item, seq: 2*n, status: "queued", booked: false), stream: false)
            XCTAssertTrue(log.outgoing.isEmpty)
            let done = Job(id: cmd.item, seq: 2*n+1, status: "booked", booked: true)
            log.receive(done, stream: true)
            log.receive(done, stream: false)
            XCTAssertEqual(log.removal?.completed, n)
        }
        XCTAssertEqual(log.stock.entries.map(\.id), [5,6,7])
        XCTAssertTrue(log.outgoing.isEmpty)
        XCTAssertFalse(log.stockBusy)
        XCTAssertFalse(log.beginRemoval(target))
    }

    func testSingleSwipeUsesOneEntireEntry() throws {
        var log = journal()
        let target = StockSelection.lot(lot(3))
        XCTAssertTrue(log.beginRemoval(target))
        let cmd = try XCTUnwrap(log.outgoing.first)
        XCTAssertEqual(cmd.entry, 3)
        XCTAssertEqual(log.removal?.total, 1)
        log.receive(Job(id: cmd.item, seq: 1, status: "booked", booked: true), stream: true)
        log.outgoing.removeAll { $0.id == cmd.id }
        XCTAssertEqual(log.stock.entries.map(\.id), [1,2,4,5,6,7])
        XCTAssertEqual(log.removal?.completed, 1)
        XCTAssertFalse(log.stockBusy)
        XCTAssertFalse(log.beginRemoval(target))
    }

    func testChangedSelectionIsNeverExpandedOrRetargeted() throws {
        var log = journal()
        let group = try XCTUnwrap(log.stock.articles.first { $0.id == lot(1).key })
        log.stock.entries.append(lot(8))
        XCTAssertFalse(log.beginRemoval(.article(group)))
        log.stock.entries[0].expires = "2028-04-27"
        XCTAssertFalse(log.beginRemoval(.lot(lot(1))))
        XCTAssertTrue(log.outgoing.isEmpty)
        XCTAssertNil(log.removal)
    }

    func testResumeAfterFirstSendStopsAtUncertainSecondEntry() throws {
        var log = journal()
        let group = try XCTUnwrap(log.stock.articles.first { $0.id == lot(1).key })
        XCTAssertTrue(log.beginRemoval(.article(group)))
        let first = try XCTUnwrap(log.outgoing.first)
        log.outgoing.removeAll()
        log = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(log))
        XCTAssertTrue(log.stockBusy)
        log.receive(Job(id: UUID(), seq: 8, status: "booked", booked: true), stream: true)
        XCTAssertTrue(log.outgoing.isEmpty)
        log.receive(Job(id: first.item, seq: 9, status: "booked", booked: true), stream: true)
        let second = try XCTUnwrap(log.outgoing.first)
        log = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(log.outgoing.first?.id, second.id)
        log.outgoing.removeAll()
        log.receive(Job(id: second.item, seq: 10, status: "uncertain", booked: false, message: "Bitte prüfen"), stream: true)
        XCTAssertEqual(log.removal?.issue, "Bitte prüfen")
        XCTAssertEqual(log.removal?.completed, 1)
        XCTAssertFalse(log.stockBusy)
        XCTAssertTrue(log.outgoing.isEmpty)
        XCTAssertEqual(log.stock.entries.map(\.id), [2,3,4,5,6,7])
    }

    func testRejectedAndFailedRemovalStopRemainingCommands() throws {
        for rejected in [true, false] {
            var log = journal()
            let group = try XCTUnwrap(log.stock.articles.first { $0.id == lot(1).key })
            XCTAssertTrue(log.beginRemoval(.article(group)))
            let cmd = try XCTUnwrap(log.outgoing.first)
            if rejected {
                log.reject(cmd, reason: "Abgelehnt")
            } else {
                log.outgoing.removeAll()
                log.receive(Job(id: cmd.item, seq: 1, status: "failed", booked: false), stream: true)
            }
            XCTAssertFalse(log.stockBusy)
            XCTAssertNotNil(log.removal?.issue)
            XCTAssertEqual(log.removal?.completed, 0)
            XCTAssertTrue(log.outgoing.isEmpty)
            XCTAssertEqual(log.stock.entries.count, 7)
        }
    }

    func testEditingExpiryOrMovingBlocksDeletionUntilResult() {
        for action in ["expires", "move"] {
            var log = journal()
            let command = Command(item: UUID(), kind: "manage", location: 1, entry: 1, expected: lot(1).expected,
                                  action: action, target: action == "move" ? 2 : nil, amount: action == "move" ? "1" : nil)
            XCTAssertTrue(log.beginEdit(command))
            XCTAssertFalse(log.beginRemoval(.lot(lot(1))))
            log.receive(Job(id: command.item, seq: 4, status: "booked", booked: true), stream: true)
            XCTAssertFalse(log.stockBusy)
        }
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
