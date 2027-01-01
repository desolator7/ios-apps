import SwiftUI
import Network

@MainActor final class Store: ObservableObject {
    @Published var journal = Journal()
    @Published var user: Access?
    @Published var config = Preferences()
    @Published var banner = ""
    @Published var online = false
    @Published var direction = "add" { didSet { journal.currentGroup = nil; target = nil } }
    @Published var target: UUID?
    @Published var flash = ""
    @Published var pendingPhoto: UUID?
    @Published var dateHint: UUID?
    @Published var signingIn = false
    @Published var tab = 0

    private var api: API?
    private var folder: URL?
    private var stream, sender, refreshTask, toast: Task<Void, Never>?
    private var workers = [UUID: Task<Void, Never>]()
    private var epoch = UUID()
    private var monitoring = false
    private var reachable = true
    private let network = NWPathMonitor()
    private let login = Login()
    private var dirty = false
    private var localID: String { "ai-" + (folder?.lastPathComponent ?? "") }
    var location: Int {
        get { journal.selected }
        set {
            journal.selected = newValue
            journal.currentGroup = nil
            target = nil
            persist()
        }
    }

    init() {
        if let text = UserDefaults.standard.string(forKey: "origin"), let origin = try? API.address(text),
           let access = Secure.load(Access.self, "login-" + text) {
            do { try activate(origin, access) } catch { banner = "Lokale Queue konnte nicht geladen werden." }
        }
        network.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                self.reachable = path.status == .satisfied
                if self.reachable { self.resume() } else { self.online = false }
            }
        }
        network.start(queue: DispatchQueue(label: "Vorrat.Network"))
    }

    func signIn(_ input: String) async {
        signingIn = true
        defer { signingIn = false }
        do {
            let origin = try API.address(input)
            let access = try await login.start(origin)
            try Secure.save(access, "login-" + origin.absoluteString)
            UserDefaults.standard.set(origin.absoluteString, forKey: "origin")
            try activate(origin, access)
            resume()
        } catch { banner = (error as? Failure)?.errorDescription ?? "Anmeldung fehlgeschlagen. Serveradresse prüfen." }
    }

    private func activate(_ origin: URL, _ access: Access) throws {
        let path = URL.applicationSupportDirectory.appending(path: Secure.digest(origin.absoluteString + "|" + access.subject))
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var directory = path
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        let file = path.appending(path: "queue.json")
        let log = FileManager.default.fileExists(atPath: file.path) ? try JSONDecoder().decode(Journal.self, from: Data(contentsOf: file)) : Journal()
        folder = path
        config = Secure.load(Preferences.self, localID) ?? Preferences()
        journal = log
        let interrupted = journal.interruptLookups()
        for id in interrupted { discardImage(id) }
        journal.trim()
        persist()
        api = API(origin: origin, access: access)
        user = access
        banner = ""
    }

    func save(_ preferences: Preferences) throws {
        if preferences.web { _ = try preferences.target(search: true) }
        if preferences.mode != "off" { _ = try preferences.target(search: false) }
        try Secure.save(preferences, localID)
        if config.searchEndpoint != preferences.searchEndpoint || config.searchModel != preferences.searchModel ||
            config.web != preferences.web || config.searchKey != preferences.searchKey {
            journal.suggestions = [:]
            persist()
        }
        config = preferences
    }

    func logout(expired: Bool = false) {
        guard let api else { return }
        pause()
        if !expired { Task { let _: [String:Bool]? = try? await api.call("logout", body: Data("{}".utf8)) } }
        Secure.delete("login-" + api.origin.absoluteString)
        self.api = nil
        folder = nil
        user = nil
        config = Preferences()
        journal = Journal()
        tab = 0
        target = nil
        pendingPhoto = nil
        dateHint = nil
        direction = "add"
        flash = ""
        monitoring = true
        banner = expired ? "Bitte erneut anmelden. Die Queue bleibt gespeichert." : ""
    }

    func pause() {
        monitoring = false
        epoch = UUID()
        stream?.cancel()
        sender?.cancel()
        refreshTask?.cancel()
        stream = nil
        sender = nil
        refreshTask = nil
        let interrupted = journal.interruptLookups()
        for id in interrupted { discardImage(id) }
        persist()
        workers.values.forEach { $0.cancel() }
        workers.removeAll()
        online = false
    }

    func foreground() { monitoring = true; resume() }

    func resume() {
        guard monitoring, reachable, let api else { return }
        send()
        refresh()
        recognize()
        guard stream == nil else { return }
        let generation = epoch
        stream = Task {
            var delay = 1
            while epoch == generation && !Task.isCancelled {
                do {
                    let bytes = try await api.events(after: journal.cursor)
                    guard epoch == generation else { return }
                    online = true
                    delay = 1
                    for try await line in bytes.lines {
                        guard epoch == generation else { return }
                        guard line.hasPrefix("data: ") else { continue }
                        let job = try JSONDecoder().decode(Job.self, from: Data(line.dropFirst(6).utf8))
                        receive(job, stream: true)
                    }
                } catch API.Problem.expired {
                    if epoch == generation { logout(expired: true) }
                    return
                } catch {}
                guard epoch == generation else { return }
                online = false
                try? await Task.sleep(for: .seconds(delay))
                delay = min(45, delay * 2)
            }
        }
    }

    @discardableResult private func persist() -> Bool {
        guard let folder else { return false }
        do {
            try JSONEncoder().encode(journal).write(to: folder.appending(path: "queue.json"), options: [.atomic, .completeFileProtection])
            return true
        } catch {
            banner = "Queue nicht gespeichert. Bitte Gerätespeicher prüfen."
            return false
        }
    }

    func refresh() {
        guard let api, monitoring, reachable else { return }
        if refreshTask != nil { dirty = true; return }
        let generation = epoch
        refreshTask = Task {
            defer {
                if generation == epoch {
                    refreshTask = nil
                    if dirty { dirty = false; refresh() }
                }
            }
            do {
                let stock: Stock = try await api.call("stock")
                guard generation == epoch else { return }
                journal.stock = stock
                journal.refreshed = Date()
                if !stock.locations.contains(where: { $0.id == location }) {
                    journal.selected = stock.locations.first(where: { $0.id == stock.preferred })?.id ?? stock.locations.first?.id ?? 0
                }
                online = true
                persist()
            } catch API.Problem.expired {
                if generation == epoch { logout(expired: true) }
            } catch { if generation == epoch { online = false } }
        }
    }

    private func receive(_ state: Job, stream: Bool) {
        let previous = pack(state.id)?.job?.seq ?? -1
        let wasRemoving = journal.removal?.running == true
        journal.receive(state, stream: stream)
        if state.seq > previous, let i = index(state.id) {
            if state.status == "booked" || state.status == "cancelled" {
                journal.packs[i].draft = nil
                journal.packs[i].lookup = nil
                refresh()
            } else if state.status == "review", state.searchable == true, !journal.packs[i].cancelling, config.web, journal.packs[i].lookup == nil,
                      journal.packs[i].draft == nil, journal.packs[i].error == nil {
                journal.packs[i].lookup = "web"
            }
        }
        if state.status == "booked" || state.status == "cancelled" { journal.trim() }
        if state.id == journal.adjustment && ["booked", "failed", "uncertain"].contains(state.status) { refresh() }
        if wasRemoving && journal.removal?.running != true { refresh() }
        let saved = persist()
        if saved && wasRemoving && journal.removal?.running == true { send() }
        recognize()
    }

    private func send() {
        guard sender == nil, let api, monitoring, reachable, !journal.outgoing.isEmpty else { return }
        let generation = epoch
        sender = Task {
            defer { if generation == epoch { sender = nil } }
            var delay = 1
            while let next = journal.outgoing.first, generation == epoch && !Task.isCancelled {
                do {
                    if let i = index(next.item), !journal.packs[i].sent {
                        journal.packs[i].sent = true
                        guard persist() else { return }
                    }
                    let job = try await api.send(next)
                    guard generation == epoch else { return }
                    journal.outgoing.removeAll { $0.id == next.id }
                    receive(job, stream: false)
                    online = true
                    delay = 1
                } catch API.Problem.expired {
                    if generation == epoch { logout(expired: true) }
                    return
                } catch API.Problem.invalid(let reason) {
                    guard generation == epoch else { return }
                    journal.reject(next, reason: reason)
                    banner = reason
                    persist()
                    if next.kind == "manage" { refresh() }
                } catch {
                    guard generation == epoch else { return }
                    online = false
                    try? await Task.sleep(for: .seconds(delay))
                    delay = min(45, delay * 2)
                }
            }
        }
    }

    func pack(_ id: UUID) -> Pack? { journal.packs.first { $0.id == id } }
    private func index(_ id: UUID) -> Int? { journal.packs.firstIndex { $0.id == id } }
    func queued(_ id: UUID) -> Bool { journal.outgoing.contains { $0.item == id } }

    func notice(_ text: String) {
        flash = text
        toast?.cancel()
        toast = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { flash = "" }
        }
    }

    func scan(_ code: String) {
        guard location > 0 else { banner = "Zuerst einen Vorratsort wählen."; return }
        guard pendingPhoto == nil else { return }
        let old = journal
        let cmd = Command(item: UUID(), kind: "scan", location: location, direction: direction, barcode: code)
        journal.append(cmd)
        guard persist() else { journal = old; return }
        target = cmd.direction == "add" ? cmd.item : nil
        let count = journal.groups.first?.count ?? 1
        notice("+1 erfasst · jetzt \(count)×")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        send()
    }

    func plus(_ pack: Pack) {
        let old = journal
        guard let copy = journal.duplicate(group: pack.group) else { return }
        guard persist() else { journal = old; return }
        if copy.group == journal.currentGroup { target = copy.incoming ? copy.id : nil }
        let count = journal.packs.filter { $0.group == copy.group && $0.active }.count
        let detail = copy.expiry.map { "MHD " + ShelfDate.show($0) + " übernommen" }
        notice("\(count)× · " + (detail ?? (copy.barcode == nil ? "Bitte bestätigen" : "Packung ergänzt")))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        send()
    }

    func removeStock(_ selection: StockSelection) {
        guard online, !journal.stockBusy else { return }
        let old = journal
        guard journal.beginRemoval(selection) else {
            banner = "Bestand inzwischen geändert. Bitte neu auswählen."
            refresh()
            return
        }
        guard persist() else { journal = old; return }
        send()
    }

    func editStock(_ cmd: Command) -> Bool {
        guard online else { return false }
        let old = journal
        guard journal.beginEdit(cmd) else { return false }
        guard persist() else { journal = old; return false }
        send()
        return true
    }

    func clearRemoval() {
        guard journal.removal?.running == false else { return }
        journal.removal = nil
        persist()
    }

    func command(_ cmd: Command) {
        let old = journal
        journal.enqueue(cmd)
        guard persist() else { journal = old; return }
        send()
    }

    func cancel(_ pack: Pack) {
        let id = pack.id
        guard let i = index(id), !journal.packs[i].cancelling else { return }
        if target == id {
            target = journal.packs.first { $0.id != id && $0.group == pack.group && $0.active && !$0.cancelling }?.id
        }
        if journal.packs[i].lookup != "running" { workers[id]?.cancel() }
        journal.packs[i].lookup = nil
        discardImage(id)
        if journal.dropUnsent(id) {
            persist()
        } else if !journal.outgoing.contains(where: { $0.item == id && $0.kind == "cancel" }) {
            journal.packs[i].cancelling = true
            command(Command(item: id, kind: "cancel"))
        }
    }

    func date(_ id: UUID, _ iso: String?) {
        guard let i = index(id), journal.packs[i].active, journal.packs[i].incoming, !journal.packs[i].cancelling,
              !journal.outgoing.contains(where: { $0.item == id && $0.kind == "cancel" }) else { return }
        if journal.packs[i].barcode == nil && journal.packs[i].job == nil && !queued(id) {
            journal.packs[i].localDate = iso
            persist()
        } else { command(Command(item: id, kind: "date", expires: iso)) }
        dateHint = nil
        notice(iso.map { "MHD " + ShelfDate.show($0) } ?? "MHD entfernt")
    }

    func photo(_ data: Data, item: UUID?, place: Int, action: String) {
        guard let folder, place > 0 else { return }
        let id = item ?? UUID()
        let old = journal
        if item == nil {
            journal.packs.insert(Pack(id: id, group: id, direction: action, location: place, barcode: nil), at: 0)
            journal.currentGroup = id
        }
        guard let i = index(id), journal.packs[i].active, journal.packs[i].job?.booked != true else { return }
        if config.mode != "off" {
            do { try data.write(to: folder.appending(path: id.uuidString), options: [.atomic, .completeFileProtection]) }
            catch { journal = old; banner = "Foto konnte nicht gespeichert werden."; return }
            journal.packs[i].lookup = config.mode
        } else { journal.packs[i].draft = Details(name: "") }
        journal.packs[i].error = nil
        journal.packs[i].photoMode = config.mode
        if !persist() { journal = old; discardImage(id); return }
        if item == nil { target = action == "add" ? id : nil }
        pendingPhoto = nil
        notice("Foto erfasst · bitte bestätigen")
        recognize()
    }

    private func discardImage(_ id: UUID) {
        if let folder { try? FileManager.default.removeItem(at: folder.appending(path: id.uuidString)) }
    }

    private func recognize() {
        guard monitoring, reachable, let folder else { return }
        for item in journal.packs.reversed() where item.active && item.lookup != nil && item.lookup != "sharing" && workers[item.id] == nil {
            if workers.count >= 3 { break }
            let id = item.id
            let generation = epoch
            let mode = item.lookup
            let settings = config
            workers[id] = Task {
                defer {
                    if epoch == generation {
                        workers[id] = nil
                        recognize()
                    }
                }
                guard let i = index(id), !Task.isCancelled, journal.packs[i].lookup == mode else { return }
                if mode == "web", let code = item.barcode {
                    if let cached = journal.suggestions[code], cached.until > Date() {
                        journal.packs[i].lookup = nil
                        journal.packs[i].draft = cached.value?.details
                        journal.packs[i].sourceURL = cached.value?.url
                        if cached.value == nil { journal.packs[i].error = "Kein sicherer Webtreffer." }
                        persist()
                        return
                    }
                    if journal.packs.contains(where: { $0.id != id && $0.barcode == code && $0.lookup == "running" && $0.photoMode == nil }) {
                        journal.packs[i].lookup = "sharing"
                        return
                    }
                }
                guard (mode == "web" && settings.web) || mode == settings.mode else {
                    journal.packs[i].lookup = nil
                    journal.packs[i].error = "KI-Modus geändert. Bitte erneut fotografieren."
                    discardImage(id)
                    persist()
                    return
                }
                journal.packs[i].lookup = "running"
                guard persist() else { journal.packs[i].lookup = nil; return }
                var answer: Proposal?
                var message: String?
                do {
                    let data = mode == "web" ? nil : try Data(contentsOf: folder.appending(path: id.uuidString))
                    answer = try await Recognition.analyze(settings, code: item.barcode, photo: data, mode: mode)
                } catch { message = (error as? Failure)?.errorDescription ?? "KI-Auswertung nicht verfügbar." }
                guard epoch == generation, !Task.isCancelled else { return }
                if mode == "web", let code = item.barcode {
                    journal.suggestions[code] = Suggestion(value: answer, until: Date().addingTimeInterval(86400))
                }
                for n in journal.packs.indices {
                    let row = journal.packs[n]
                    let shared = mode == "web" && row.barcode == item.barcode && row.lookup == "sharing"
                    if (row.id == id || shared) && row.active && !row.cancelling && row.job?.booked != true {
                        journal.packs[n].draft = answer?.details
                        journal.packs[n].sourceURL = answer?.url
                        journal.packs[n].lookup = nil
                        journal.packs[n].error = message
                    }
                }
                discardImage(id)
                persist()
            }
        }
    }
}
