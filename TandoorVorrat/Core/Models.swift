import Foundation

struct Location: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
}

struct Lot: Codable, Identifiable {
    let id, food, location: Int
    let name, amount, expected: String
    var unit, brand, barcode, expires, shelf: String?
    var value: Decimal { Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) ?? 0 }
    var normalized: (Decimal, String) {
        switch unit {
        case "g": return (value / 1000, "kg")
        case "ml": return (value / 1000, "l")
        default: return (value, unit ?? "Stück")
        }
    }
    var key: String { "\(location):\(food):\(barcode ?? ""):\(normalized.1)" }
    var quantity: String { "\(value.german) \(unit ?? "Stück")" }
}

struct Article: Identifiable {
    let id: String
    let lots: [Lot]
    var first: Lot { lots[0] }
    var quantity: String {
        let sum = lots.reduce(Decimal.zero) { $0 + $1.normalized.0 }
        return "\(sum.german) \(first.normalized.1)"
    }
}

struct Stock: Codable {
    var locations: [Location] = []
    var entries: [Lot] = []
    var preferred = 1
    func place(_ id: Int) -> String { locations.first { $0.id == id }?.name ?? "Ort \(id)" }
    var articles: [Article] {
        Dictionary(grouping: entries, by: \.key).map { key, lots in
            Article(id: key, lots: lots.sorted { ($0.expires ?? "~", $0.id) < ($1.expires ?? "~", $1.id) })
        }.sorted { ($0.first.expires ?? "~", $0.first.name, $0.id) < ($1.first.expires ?? "~", $1.first.name, $1.id) }
    }
    func filter(_ articles: [Article], location: Int, query: String) -> [Article] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return articles.filter { group in
            let row = group.first
            if term.isEmpty { return row.location == location }
            return [row.name, row.brand, row.barcode].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(term)
        }
    }
}

struct Details: Codable {
    var name: String
    var brand: String?
    var package_amount: String?
    var package_unit: String?
}

struct Job: Codable, Identifiable {
    let id: UUID
    let seq: Int
    let status: String
    let booked: Bool
    var message, name, brand, package_amount, package_unit, expires, source, source_url: String?
    var last: UUID?
    var kind: String?
    var searchable: Bool?
    var isOpen: Bool { ["review", "failed", "uncertain"].contains(status) }
    var provider: String {
        switch source {
        case "local": return "Lokal"
        case "off": return "Open Food Facts"
        case "photo": return "Foto"
        case "text": return "Etikett"
        case "web": return "KI-Websuche"
        case "manual": return "Bestätigt"
        default: return "Queue"
        }
    }
}

struct Command: Codable, Identifiable {
    var id = UUID()
    let item: UUID
    let kind: String
    var location: Int?
    var direction, barcode: String?
    var details: Details?
    var expires: String?
    var entry: Int?
    var expected, action: String?
    var target: Int?
    var amount: String?
}

struct Pack: Codable, Identifiable {
    let id, group: UUID
    let direction: String
    let location: Int
    let barcode: String?
    var job: Job?
    var error: String?
    var draft: Details?
    var sourceURL: String?
    var lookup: String?
    var photoMode: String?
    var localDate: String?
    var title: String { draft?.name ?? job?.name ?? barcode ?? "Foto" }
    var active: Bool { job?.status != "cancelled" }
    var incoming: Bool { direction == "add" }
    var reviewing: Bool { (lookup == nil && (draft != nil || job?.isOpen == true)) || error != nil }
}

struct Journal: Codable {
    var packs: [Pack] = []
    var outgoing: [Command] = []
    var suggestions: [String: Suggestion] = [:]
    var cursor = 0
    var stock = Stock()
    var refreshed: Date?
    var selected = 0
    var currentGroup: UUID?
    var adjustment: UUID?
    var result: Job?
    var groups: [[Pack]] {
        let visible = packs.filter(\.active)
        let grouped = Dictionary(grouping: visible, by: \.group)
        var seen = Set<UUID>()
        return visible.compactMap { seen.insert($0.group).inserted ? grouped[$0.group] : nil }
    }

    mutating func append(_ cmd: Command, to group: UUID? = nil) {
        let last = packs.first(where: \.active)
        let reuse = cmd.barcode != nil && last?.barcode == cmd.barcode && last?.location == cmd.location
            && last?.direction == cmd.direction && last?.group == currentGroup
        let groupID = group ?? (reuse ? last?.group : nil) ?? cmd.item
        currentGroup = groupID
        packs.insert(Pack(id: cmd.item, group: groupID, direction: cmd.direction ?? "add",
                          location: cmd.location ?? selected, barcode: cmd.barcode), at: 0)
        outgoing.append(cmd)
    }

    mutating func receive(_ state: Job, stream: Bool) {
        if stream { cursor = max(cursor, state.seq) }
        if state.id == adjustment && state.seq > (result?.seq ?? -1) { result = state }
        guard let i = packs.firstIndex(where: { $0.id == state.id }), state.seq > (packs[i].job?.seq ?? -1) else { return }
        packs[i].job = state
        packs[i].error = nil
    }
}

struct Proposal: Codable {
    var details: Details
    var url: String?
}

struct Suggestion: Codable {
    var value: Proposal?
    var until: Date
}
