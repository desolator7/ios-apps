import Foundation

/// One journal per outing. Each fix is persisted before it appears on the map.
/// A directory rename commits the recording and its summary together.
struct RecordingStore {
    private enum Event: Codable {
        case start(UUID, Date)
        case context(String, RecordingTour?)
        case origin(String)
        case route(RecordingGap)
        case pause(Date)
        case resume(Date)
        case point(TrackPoint)
    }

    private let directory: URL
    private let exports: URL
    private let files = FileManager.default
    private var active: URL { directory.appendingPathComponent("active") }
    private func archive(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString) }
    private func journal(_ folder: URL) -> URL { folder.appendingPathComponent("track.jsonl") }
    private func summary(_ folder: URL) -> URL { folder.appendingPathComponent("summary.json") }
    private func exportURL(_ id: UUID) -> URL {
        exports.appendingPathComponent("WanderNavi-\(id.uuidString).gpx")
    }

    init(directory: URL, exports: URL) {
        self.directory = directory
        self.exports = exports
    }

    func prepare() throws {
        var root = directory
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        #endif
        if let urls = try? files.contentsOfDirectory(at: exports, includingPropertiesForKeys: nil) {
            for url in urls where url.pathExtension == "gpx" && url.lastPathComponent.hasPrefix("WanderNavi-") {
                try? files.removeItem(at: url)
            }
        }
    }

    func history() throws -> [Recording] {
        let folders = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return try folders.compactMap { folder -> Recording? in
            guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
            let data = try Data(contentsOf: summary(folder))
            let item = try JSONDecoder().decode(Recording.self, from: data)
            guard item.id == id, item.endedAt != nil else { throw CocoaError(.fileReadCorruptFile) }
            return item
        }.sorted { $0.startedAt > $1.startedAt }
    }

    private func line(_ event: Event) throws -> Data {
        var data = try JSONEncoder().encode(event)
        data.append(10)
        return data
    }

    func start(at date: Date, tour: RecordingTour? = nil, scope: String? = nil) throws -> Recording {
        guard !files.fileExists(atPath: journal(active).path) else { throw CocoaError(.fileWriteFileExists) }
        var item = Recording(startedAt: date)
        let day = RecordingUpload.localDay(date)
        item.startedTour = tour
        item.originScope = scope
        item.startedDay = day
        try files.createDirectory(at: active, withIntermediateDirectories: true)
        var data = try line(.start(item.id, date))
        data.append(try line(.context(day, tour)))
        if let scope { data.append(try line(.origin(scope))) }
        #if os(iOS)
        try data.write(to: journal(active), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: journal(active), options: .atomic)
        #endif
        return item
    }

    private func persist(_ event: Event) throws {
        let file = try FileHandle(forWritingTo: journal(active))
        defer { try? file.close() }
        let offset = try file.seekToEnd()
        do {
            try file.write(contentsOf: line(event))
            try file.synchronize()
        } catch {
            try? file.truncate(atOffset: offset)
            throw error
        }
    }

    func append(_ point: TrackPoint, to item: inout Recording) throws {
        guard item.accepts(point) else { return }
        try persist(.point(point))
        item.append(point)
    }

    func route(_ gap: RecordingGap, in item: inout Recording) throws {
        guard gap.road != nil, item.gaps.contains(where: {
            $0.index == gap.index && $0.start == gap.start && $0.end == gap.end
        }) else { return }
        try persist(.route(gap))
        item.replaceGap(gap)
    }

    func pause(_ item: inout Recording, at date: Date) throws {
        try persist(.pause(date))
        item.pause(at: date)
    }

    func resume(_ item: inout Recording, at date: Date) throws {
        try persist(.resume(date))
        item.resume(at: date)
    }

    func recover() throws -> Recording? {
        guard files.fileExists(atPath: journal(active).path) else { return nil }
        return try readJournal(in: active)
    }

    private func readJournal(in folder: URL) throws -> Recording {
        let url = journal(folder)
        var data = try Data(contentsOf: url)
        // A crash mid-write may leave one uncommitted line. Don't discard earlier fixes.
        if folder == active, data.last != 10, let newline = data.lastIndex(of: 10) {
            data.removeSubrange((newline + 1)...)
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.truncate(atOffset: UInt64(data.count))
        }
        let decoder = JSONDecoder()
        let lines = data.split(separator: UInt8(10))
        guard let first = lines.first,
              case let .start(id, start) = try decoder.decode(Event.self, from: first)
        else { throw CocoaError(.fileReadCorruptFile) }
        var item = Recording(id: id, startedAt: start)
        for line in lines.dropFirst() {
            switch try decoder.decode(Event.self, from: line) {
            case .start: throw CocoaError(.fileReadCorruptFile)
            case let .context(day, tour):
                item.startedDay = day
                item.startedTour = tour
            case let .origin(scope): item.originScope = scope
            case let .route(gap): item.replaceGap(gap)
            case let .pause(date): item.pause(at: date)
            case let .resume(date): item.resume(at: date)
            case let .point(point): item.append(point)
            }
        }
        item.recover()
        return item
    }

    func finish(_ item: Recording, at date: Date) throws -> Recording? {
        guard item.pointCount > 0 else {
            try files.removeItem(at: active)
            return nil
        }
        var completed = item.summary
        completed.finish(at: date)
        try JSONEncoder().encode(completed).write(to: summary(active), options: .atomic)
        try files.moveItem(at: active, to: archive(item.id))
        return completed
    }

    func update(_ item: Recording) throws {
        guard item.endedAt != nil else { throw CocoaError(.fileWriteUnknown) }
        try JSONEncoder().encode(item.summary).write(to: summary(archive(item.id)), options: .atomic)
    }

    func load(_ item: Recording) throws -> Recording {
        guard item.points.count != item.pointCount, item.endedAt != nil else { return item }
        return try item.restoringPoints(from: readJournal(in: archive(item.id)))
    }

    func export(_ item: Recording) throws -> URL {
        let url = exportURL(item.id)
        try files.createDirectory(at: exports, withIntermediateDirectories: true)
        try load(item).gpx().write(to: url, options: .atomic)
        return url
    }

    func delete(_ item: Recording) throws {
        let url = exportURL(item.id)
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        try files.removeItem(at: archive(item.id))
    }
}
