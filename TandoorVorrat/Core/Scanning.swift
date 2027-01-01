import Foundation

struct ScanGate {
    enum Event: Equatable { case accepted(String), held, none }
    private var candidate: String?
    private var previous: String?
    private var seen = 0
    private var away = 0
    private var lastTime: Double = 0
    private var baseline = [Int]()
    private var sample = [Int]()

    static func valid(_ code: String) -> Bool {
        let bytes = Array(code.utf8)
        guard [8, 13].contains(bytes.count), bytes.allSatisfy({ (48...57).contains($0) }) else { return false }
        let sum = bytes.reversed().enumerated().reduce(0) { total, pair in
            total + Int(pair.element - 48) * (pair.offset.isMultiple(of: 2) ? 1 : 3)
        }
        return sum.isMultiple(of: 10)
    }

    mutating func observe(_ code: String?, centered: Bool, time: Double) -> Event {
        guard let code, Self.valid(code) else { candidate = nil; return .none }
        if previous == code {
            away = 0
            candidate = nil
            if !centered { previous = nil; return .none }
            return .held
        }
        guard centered else { candidate = nil; return .none }
        seen = candidate == code && time - lastTime < 0.45 ? seen + 1 : 1
        candidate = code
        lastTime = time
        guard seen >= 2 else { return .none }
        previous = code
        baseline = sample
        candidate = nil
        away = 0
        return .accepted(code)
    }

    mutating func frame(_ pixels: [Int], clear: Bool, absent: Bool) {
        sample = pixels
        guard previous != nil, clear, absent, !pixels.isEmpty else { away = 0; return }
        guard baseline.count == pixels.count else { baseline = pixels; return }
        let change = zip(baseline, pixels).reduce(0) { $0 + abs($1.0 - $1.1) }
        away = change > 38 * pixels.count ? away + 1 : 0
        if away >= 4 { previous = nil; candidate = nil; away = 0 }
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
