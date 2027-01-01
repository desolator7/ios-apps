import Foundation

struct Location: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
}

struct Lot: Codable, Identifiable, Hashable {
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

enum StockSelection {
    case article(Article)
    case lot(Lot)

    var lots: [Lot] {
        switch self {
        case .article(let article): return article.lots
        case .lot(let lot): return [lot]
        }
    }

    var title: String {
        switch self {
        case .article(let group): return group.lots.count == 1 ? "Artikel löschen?" : "Alle \(group.lots.count) Packungen löschen?"
        case .lot: return "Eintrag löschen?"
        }
    }

    func description(in stock: Stock) -> String {
        switch self {
        case .article(let group):
            return "\(group.first.name) · \(group.quantity)\nNur in „\(stock.place(group.first.location))“."
        case .lot(let lot):
            return "\(lot.name) · \(lot.quantity) · \(ShelfDate.show(lot.expires))\n\(stock.place(lot.location)) · Nr. \(lot.id)"
        }
    }

    // Validate the exact snapshot shown for confirmation, including the location and unit.
    func matches(_ stock: Stock) -> Bool {
        switch self {
        case .article(let article):
            return !article.lots.isEmpty && stock.articles.first { $0.id == article.id }?.lots == article.lots
        case .lot(let lot):
            return stock.entries.contains(lot)
        }
    }
}

struct StockRemoval: Codable {
    let articleID: String
    let name: String
    let total: Int
    // The last command is in flight. Its result releases the next command.
    var pending: [Command]
    var issue: String?
    var completed: Int { total - pending.count }
    var running: Bool { !pending.isEmpty && issue == nil }

    init?(_ selection: StockSelection, in stock: Stock) {
        let rows = selection.lots
        guard let first = rows.first, selection.matches(stock) else { return nil }
        articleID = first.key
        name = first.name + " · " + stock.place(first.location)
        total = rows.count
        pending = rows.reversed().map { row in
            Command(item: UUID(), kind: "manage", location: row.location,
                    entry: row.id, expected: row.expected, action: "set", amount: "0")
        }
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
    var pendingDate: UUID?
    var sent = false
    var cancelling = false
    // A queued clear is an explicit nil, even while the server still reports the old date.
    var expiry: String? { pendingDate != nil ? localDate : job?.expires ?? localDate }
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
    var removal: StockRemoval?

    var stockBusy: Bool {
        if removal?.running == true { return true }
        guard let adjustment else { return false }
        guard let result, result.id == adjustment else { return true }
        return !result.booked && !result.isOpen
    }

    mutating func beginRemoval(_ selection: StockSelection) -> Bool {
        guard !stockBusy, let batch = StockRemoval(selection, in: stock),
              let first = batch.pending.last else { return false }
        adjustment = nil
        result = nil
        removal = batch
        outgoing.append(first)
        return true
    }

    mutating func beginEdit(_ command: Command) -> Bool {
        guard !stockBusy, command.kind == "manage" else { return false }
        removal = nil
        adjustment = command.item
        result = nil
        outgoing.append(command)
        return true
    }

    private mutating func advanceRemoval(_ state: Job) {
        guard removal?.running == true, let command = removal?.pending.last, command.item == state.id else { return }
        if state.status == "booked" && state.booked {
            stock.entries.removeAll { $0.id == command.entry && $0.expected == command.expected }
            removal?.pending.removeLast()
            if let next = removal?.pending.last { outgoing.append(next) }
        } else if state.isOpen || state.status == "cancelled" {
            removal?.issue = state.message?.isEmpty == false ? state.message : "Bestand bitte prüfen."
        }
    }

    mutating func interruptLookups() -> [UUID] {
        var images = [UUID]()
        for i in packs.indices where ["running", "sharing"].contains(packs[i].lookup ?? "") {
            images.append(packs[i].id)
            if let code = packs[i].barcode, packs[i].photoMode == nil {
                suggestions[code] = Suggestion(value: nil, until: Date().addingTimeInterval(86400))
            }
            packs[i].lookup = nil
            packs[i].error = "Auswertung unterbrochen. Bitte Etikett erneut erfassen."
        }
        return images
    }

    mutating func dropUnsent(_ id: UUID) -> Bool {
        guard let pack = packs.first(where: { $0.id == id }), !pack.sent && pack.job == nil else { return false }
        packs.removeAll { $0.id == id }
        outgoing.removeAll { $0.item == id }
        return true
    }

    mutating func trim() {
        let pending = Set(outgoing.map(\.item))
        let recent = Set(packs.prefix(150).map(\.group))
        packs.removeAll { pack in
            guard !pending.contains(pack.id) && !pack.cancelling else { return false }
            return !pack.active || (!recent.contains(pack.group) && pack.job?.status == "booked")
        }
        suggestions = suggestions.filter { $0.value.until > Date() }
    }

    var groups: [[Pack]] {
        let visible = packs.filter(\.active)
        let grouped = Dictionary(grouping: visible, by: \.group)
        var seen = Set<UUID>()
        return visible.compactMap { seen.insert($0.group).inserted ? grouped[$0.group] : nil }
    }

    mutating func append(_ cmd: Command) {
        let last = packs.first(where: \.active)
        let reuse = cmd.barcode != nil && last?.barcode == cmd.barcode && last?.location == cmd.location
            && last?.direction == cmd.direction && last?.group == currentGroup
            && last?.cancelling == false && last?.job?.status != "failed" && last?.job?.status != "uncertain"
        let groupID = (reuse ? last?.group : nil) ?? cmd.item
        currentGroup = groupID
        packs.insert(Pack(id: cmd.item, group: groupID, direction: cmd.direction ?? "add",
                          location: cmd.location ?? selected, barcode: cmd.barcode), at: 0)
        outgoing.append(cmd)
    }

    // Only an explicit + copies the date. Editing history must not change the live scan.
    mutating func duplicate(group: UUID) -> Pack? {
        guard let index = packs.firstIndex(where: { $0.group == group && $0.active }),
              !packs[index].cancelling else { return nil }
        let source = packs[index]
        var copy = Pack(id: UUID(), group: group, direction: source.direction,
                        location: source.location, barcode: source.barcode)
        if source.incoming { copy.localDate = source.expiry }
        if let code = source.barcode {
            outgoing.append(Command(item: copy.id, kind: "scan", location: copy.location,
                                    direction: copy.direction, barcode: code, expires: copy.localDate))
        } else {
            copy.draft = source.draft ?? Details(name: source.job?.name ?? "", brand: source.job?.brand,
                       package_amount: source.job?.package_amount, package_unit: source.job?.package_unit)
        }
        packs.insert(copy, at: index)
        return copy
    }

    mutating func enqueue(_ cmd: Command) {
        if let i = packs.firstIndex(where: { $0.id == cmd.item }) {
            packs[i].error = nil
            if cmd.kind == "confirm" { packs[i].draft = cmd.details }
            if cmd.kind == "date" {
                packs[i].pendingDate = cmd.id
                packs[i].localDate = cmd.expires
            }
        }
        outgoing.append(cmd)
    }

    mutating func reject(_ cmd: Command, reason: String) {
        if let i = packs.firstIndex(where: { $0.id == cmd.item }) {
            packs[i].error = reason
            packs[i].cancelling = false
            if packs[i].pendingDate == cmd.id {
                packs[i].pendingDate = nil
                packs[i].localDate = nil
            }
        }
        if adjustment == cmd.item { adjustment = nil }
        if removal?.running == true, removal?.pending.last?.id == cmd.id { removal?.issue = reason }
        outgoing.removeAll { $0.id == cmd.id }
    }

    mutating func receive(_ state: Job, stream: Bool) {
        if stream { cursor = max(cursor, state.seq) }
        advanceRemoval(state)
        if state.id == adjustment && state.seq > (result?.seq ?? -1) { result = state }
        guard let i = packs.firstIndex(where: { $0.id == state.id }), state.seq > (packs[i].job?.seq ?? -1) else { return }
        if state.status == "failed" || state.status == "uncertain" { packs[i].cancelling = false }
        if let pending = packs[i].pendingDate {
            if state.last == pending || (state.expires == packs[i].localDate &&
                !outgoing.contains(where: { $0.id == pending })) {
                packs[i].pendingDate = nil
                packs[i].localDate = nil
            }
        } else if state.status == "booked" || state.status == "cancelled" {
            packs[i].localDate = nil
        }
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

struct Failure: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum ProductResponse {
    static func parse(_ bytes: Data, code: String?) throws -> Proposal {
        typealias Object = [String:Any]
        let failure = Failure("Kein eindeutiger Treffer. Bitte Bezeichnung ergänzen.")
        guard let result = try JSONSerialization.jsonObject(with: bytes) as? Object else { throw failure }
        let output = result["output"] as? [Object] ?? []
        let parts = output.flatMap { $0["content"] as? [Object] ?? [] }
        let message = (result["choices"] as? [Object])?.first?["message"] as? Object
        guard let text = parts.first(where: { $0["type"] as? String == "output_text" })?["text"] as? String ?? message?["content"] as? String,
              let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = try JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? Object,
              let name = (data["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.count <= 128 else { throw failure }
        var source: String?
        if let code {
            let sources = output.filter { $0["type"] as? String == "web_search_call" }
                .compactMap { $0["action"] as? Object }.flatMap { $0["sources"] as? [Object] ?? [] }
            guard data["barcode"] as? String == code, data["conflict"] as? Bool == false,
                  let link = data["source"] as? String, let url = URL(string: link), url.scheme == "https",
                  url.host != nil, url.user == nil, nil == url.password,
                  sources.contains(where: { $0["url"] as? String == link }) else { throw failure }
            source = link
        }
        var proposal = Details(name: name, brand: data["brand"] as? String)
        if let unit = data["package_unit"] as? String, ["g","kg","ml","l"].contains(unit),
           let raw = data["package_amount"], let size = Decimal.input(String(describing: raw)), size > 0, size <= 1000000 {
            proposal.package_amount = NSDecimalNumber(decimal: size).stringValue
            proposal.package_unit = unit
        }
        return Proposal(details: proposal, url: source)
    }
}
