#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum ShelfDate {
    private static let calendar = Calendar(identifier: .gregorian)
    private static let separator = #"(?:\h*[./,\-·]\h*|\h+)"#
    // Consume a whole date before validating it. An invalid day must never leave
    // a valid month/year suffix that would silently turn into the month's end.
    private static let datePattern = try! NSRegularExpression(pattern:
        #"(?<![0-9])(?:([0-9]{1,2})"# + separator + #")?([0-9]{1,2})"# +
        separator + #"([0-9]{4}|[0-9]{2})(?![0-9])"#)
    private static let digitConfusion = try! NSRegularExpression(
        pattern: #"(?<=[0-9])[OoIl|]|[OoIl|](?=[0-9])"#)
    private static let expiry = #"m[. ]?h[. ]?d|zu\h*verbrauchen|mind(?:estens|\.)?\h*haltbar|best[\h-]*(?:bef(?:ore)?|by|if\h*used\h*by)|use\h*by|b[./ ]?b(?:[. ]?[efd])?|b/f|exp(?:iry|iration)?"#
    private static let other = #"prod(?:uction|uced)?|p[. ]?r?[. ]?d|d[. ]?o[. ]?p|m[. ]?f[. ]?[gdr]|d[. ]?o[. ]?m|manuf(?:actur(?:e|ed|ing))?|pack(?:aged|ed|ing)?|pk[gd]|hergestellt|herstellungsdatum|produktion|abgefüllt|verpackt|lot|batch|charge"#
    private static let labels = try! NSRegularExpression(
        pattern: #"(?<!\p{L})(?:("# + expiry + #")|(?:"# + other + #"))(?!\p{L})"#,
        options: .caseInsensitive)

    private static func iso(day: Int?, month: Int, year: Int) -> String? {
        guard (2000...2099).contains(year), (1...12).contains(month),
              let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first),
              let value = day ?? days.last, days.contains(value) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, value)
    }

    private static func date(_ match: NSTextCheckingResult, in text: NSString) -> String? {
        let year = text.substring(with: match.range(at: 3))
        guard let number = Int(year), let month = Int(text.substring(with: match.range(at: 2))) else { return nil }
        let day = match.range(at: 1)
        if day.location == NSNotFound {
            guard year.count == 4 else { return nil }
            return iso(day: nil, month: month, year: number)
        }
        guard let value = Int(text.substring(with: day)) else { return nil }
        return iso(day: value, month: month, year: year.count == 2 ? 2000 + number : number)
    }

    // Only the manual field accepts unseparated digits. In camera text these
    // could be part of a lot number or a barcode.
    static func formatInput(_ raw: String) -> String? {
        guard raw.allSatisfy({ "0123456789./- ".contains($0) || $0.isWhitespace }) else { return nil }
        let digits = raw.filter(\.isNumber)
        guard digits.count <= 8 else { return nil }
        var result = String(digits.prefix(2))
        guard digits.count > 2 else { return result }
        result += "."
        let rest = digits.dropFirst(2)
        // 20 is never a month in DDMMYY. MM20YY is unambiguous.
        if rest.hasPrefix("20"), (1...12).contains(Int(result.prefix(2)) ?? 0), digits.count <= 6 {
            return result + String(rest)
        }
        result += String(rest.prefix(2))
        if digits.count > 4 { result += "." + String(rest.dropFirst(2)) }
        return result
    }

    static func manual(_ text: String) -> String? {
        guard let formatted = formatInput(text), [6, 8].contains(formatted.filter(\.isNumber).count),
              let match = datePattern.firstMatch(in: formatted, range: NSRange(formatted.startIndex..., in: formatted)),
              match.range.length == formatted.utf16.count else { return nil }
        return date(match, in: formatted as NSString)
    }

    // Keep headings next to their dates even when Vision reports each word
    // separately or returns columns in a different order.
    static func lines(_ fragments: [(text: String, box: CGRect)]) -> String {
        var lines = [[(text: String, box: CGRect)]]()
        for fragment in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let anchor = lines.last?.first?.box,
               abs(fragment.box.midY - anchor.midY) < 0.55 * max(fragment.box.height, anchor.height) {
                lines[lines.count - 1].append(fragment)
            } else {
                lines.append([fragment])
            }
        }
        return lines.map { row in
            row.sorted { $0.box.minX < $1.box.minX }.map { $0.text }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    private struct Reading {
        var expiry = Set<String>()
        var plain = Set<String>()
        var excluded = Set<String>()
        var ambiguous = false
        var candidates: Set<String> {
            if ambiguous { return [] }
            if !expiry.isEmpty { return expiry }
            return excluded.isEmpty ? plain : []
        }
    }

    private static func normalize(_ line: String) -> String {
        // Only repair an OCR lookalike directly beside a digit, never words or standalone marks.
        let fixed = NSMutableString(string: line)
        let range = NSRange(location: 0, length: fixed.length)
        for match in digitConfusion.matches(in: line, range: range).reversed() {
            let letter = fixed.substring(with: match.range)
            fixed.replaceCharacters(in: match.range, with: letter.lowercased() == "o" ? "0" : "1")
        }
        return fixed as String
    }

    private static func read(_ text: String) -> Reading {
        var result = Reading()
        var heading: Bool?
        for raw in text.components(separatedBy: .newlines) where !raw.isEmpty {
            let line = normalize(raw)
            let input = line as NSString
            let range = NSRange(location: 0, length: input.length)
            let matches = datePattern.matches(in: line, range: range)
            var cursor = 0
            for match in matches {
                let prefix = NSRange(location: cursor, length: match.range.location - cursor)
                let tags = labels.matches(in: line, range: prefix)
                let marked = tags.last.map { $0.range(at: 1).location != NSNotFound } ?? heading
                if Set(tags.map { $0.range(at: 1).location != NSNotFound }).count > 1 { result.ambiguous = true }
                cursor = NSMaxRange(match.range)
                heading = nil
                guard let value = date(match, in: input) else {
                    if marked == true { result.ambiguous = true }
                    continue
                }
                switch marked {
                case .some(true): result.expiry.insert(value)
                case .some(false): result.excluded.insert(value)
                case nil: result.plain.insert(value)
                }
            }
            if matches.isEmpty {
                let tags = labels.matches(in: line, range: range)
                heading = tags.last.map { $0.range(at: 1).location != NSNotFound }
                if Set(tags.map { $0.range(at: 1).location != NSNotFound }).count > 1 { result.ambiguous = true }
            }
        }
        return result
    }

    static func candidates(_ text: String) -> Set<String> { read(text).candidates }

    static func reliable(_ frames: [String], year: Int) -> String? {
        let readings = frames.map(read)
        let votes = readings.compactMap { $0.candidates.first }
        guard votes.count >= 2, let value = votes.first, votes.allSatisfy({ $0 == value }),
              !readings.contains(where: { $0.ambiguous || $0.candidates.count > 1 || $0.excluded.contains(value) }),
              let expiryYear = Int(value.prefix(4)), expiryYear <= year + 15 else { return nil }
        return value
    }

    static func show(_ iso: String?) -> String {
        iso?.split(separator: "-").reversed().joined(separator: ".") ?? "Kein MHD"
    }
}
