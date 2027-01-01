import Foundation

struct ScanGate {
    enum Event: Equatable { case accepted(String), held, none }
    private var candidate: String?
    private var previous: String?
    private var lastTime = 0.0
    private var acceptedAt = 0.0
    private var visibleAt = 0.0
    private var baseline = [Int]()
    private var sample = [Int]()
    private var awaySince: Double?
    private var lastClear = 0.0
    private var awayFrames = 0

    var locked: Bool { previous != nil }

    mutating func interrupt() {
        candidate = nil
        awaySince = nil
        awayFrames = 0
    }

    static func valid(_ code: String) -> Bool {
        let bytes = Array(code.utf8)
        guard [8, 13].contains(bytes.count), bytes.allSatisfy({ (48...57).contains($0) }) else { return false }
        let sum = bytes.reversed().enumerated().reduce(0) { total, pair in
            total + Int(pair.element - 48) * (pair.offset.isMultiple(of: 2) ? 1 : 3)
        }
        return sum.isMultiple(of: 10)
    }

    mutating func observe(_ code: String?, centered: Bool, time: Double) -> Event {
        // Seeing any barcode in the preview interrupts evidence of an empty view.
        visibleAt = time
        awaySince = nil
        awayFrames = 0
        guard let code, Self.valid(code), centered else {
            candidate = nil
            return locked ? .held : .none
        }
        guard previous != code else { candidate = nil; return .held }
        let stable = candidate == code && time > lastTime && time - lastTime < 0.45
        candidate = code
        lastTime = time
        guard stable else { return .none }
        previous = code
        acceptedAt = time
        baseline = sample
        candidate = nil
        return .accepted(code)
    }

    mutating func frame(_ pixels: [Int], clear: Bool, time: Double) {
        sample = pixels
        guard locked else { return }
        guard clear, !pixels.isEmpty else { awaySince = nil; awayFrames = 0; return }
        guard baseline.count == pixels.count else { baseline = pixels; return }
        guard time - visibleAt >= 0.35 else { return }

        // Subtract a uniform shift in brightness so auto-exposure cannot unlock a scan.
        let shift = (pixels.reduce(0, +) - baseline.reduce(0, +)) / pixels.count
        let changed = zip(baseline, pixels).reduce(0) { count, pair in
            count + (abs(pair.0 - pair.1 + shift) > 36 ? 1 : 0)
        }
        guard changed * 3 >= pixels.count else {
            awaySince = nil
            awayFrames = 0
            return
        }
        if awaySince == nil || time - lastClear > 0.25 {
            awaySince = time
            awayFrames = 0
        }
        lastClear = time
        awayFrames += 1
        // Neither the clock alone nor a single out-of-frame detection rearms a pack.
        guard time - acceptedAt >= 2, time - visibleAt >= 1.25,
              time - (awaySince ?? time) >= 0.8, awayFrames >= 8 else { return }
        previous = nil
        interrupt()
    }
}

enum ShelfDate {
    static func candidates(_ text: String) -> Set<String> {
        let input = text.replacingOccurrences(of: " .", with: ".").replacingOccurrences(of: ". ", with: ".")
        let regex = try! NSRegularExpression(pattern: #"(?<![0-9])([0-9]{2})\.([0-9]{2})\.([0-9]{4}|[0-9]{2})(?![0-9])"#)
        let calendar = Calendar(identifier: .gregorian)
        return Set(regex.matches(in: input, range: NSRange(input.startIndex..., in: input)).compactMap { match -> String? in
            let values = (1...3).map { (input as NSString).substring(with: match.range(at: $0)) }
            guard let day = Int(values[0]), let month = Int(values[1]), let number = Int(values[2]) else { return nil }
            let year = values[2].count == 2 ? 2000 + number : number
            let parts = DateComponents(year: year, month: month, day: day)
            guard (2000...2099).contains(year), parts.isValidDate(in: calendar) else { return nil }
            return "\(year)-\(values[1])-\(values[0])"
        })
    }

    static func reliable(_ first: String, _ second: String, year: Int) -> String? {
        let dates = candidates(first)
        let text = (first + " " + second).lowercased()
        guard !["produktion", "hergestellt", "abgefüllt", "abfuell", "prod.", "mfg", "verpackt"].contains(where: { text.contains($0) }),
              dates.count == 1, dates == candidates(second), let iso = dates.first,
              let value = Int(iso.prefix(4)), (year-3...year+15).contains(value) else { return nil }
        return iso
    }

    static func show(_ iso: String?) -> String {
        iso?.split(separator: "-").reversed().joined(separator: ".") ?? "Kein MHD"
    }
}

extension Decimal {
    var german: String { NSDecimalNumber(decimal: self).stringValue.replacingOccurrences(of: ".", with: ",") }
    static func input(_ text: String) -> Decimal? {
        guard text.range(of: #"^[0-9]{1,8}([.,][0-9]{1,4})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: text.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }
}
