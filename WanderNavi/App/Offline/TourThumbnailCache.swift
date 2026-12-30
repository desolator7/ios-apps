import Foundation

/// Only accept the backend's versioned path for this tour and revision.
struct TourCover: Hashable {
    let id: Int
    let revision: Int
    let photo: Int

    var path: String { "/api/tours/\(id)/thumbnail?v=\(revision)-\(photo)" }
    fileprivate var fileName: String { "\(id)-\(revision).thumb" }

    init?(_ tour: Tour) {
        guard tour.id > 0, tour.revision > 0, let value = tour.cover,
              let suffix = value.split(separator: "-").last,
              let photo = Int(suffix), photo >= 0 else { return nil }
        id = tour.id
        revision = tour.revision
        self.photo = photo
        guard path == value else { return nil }
    }
}

/// One cache per server and account. A saved route keeps its own revision even
/// when the online list moves on to a newer one. A new photo replaces the old one.
actor TourThumbnailCache {
    enum Failure: Error { case pending }
    static let maximumImageBytes = 256 * 1024

    private struct Record: Codable {
        let path: String
        let bytes: Data
    }

    private struct Download {
        let cover: TourCover
        let task: Task<Data, Error>
    }

    private let directory: URL
    private let budget: Int
    private let validate: @Sendable (Data) -> Bool
    private var pinned = [String: TourCover]()
    private var sizes = [String: Int]()
    private var order = [String]()
    private var active = [String: Download]()
    private var retry = [TourCover: ContinuousClock.Instant]()
    private var loaded = false

    init(directory: URL, budget: Int = 8 * 1024 * 1024, validate: @escaping @Sendable (Data) -> Bool) {
        self.directory = directory
        self.budget = budget
        self.validate = validate
    }

    func pin(_ tours: [Tour]) {
        pinned.removeAll(keepingCapacity: true)
        for tour in tours {
            if let cover = TourCover(tour) { pinned[cover.fileName] = cover }
        }
        loadIndex()
        trim()
    }

    private func loadIndex() {
        guard !loaded else { return }
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
            for file in files where file.pathExtension == "thumb" {
                guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size > 0, size < Self.maximumImageBytes + 1024 else {
                    try? manager.removeItem(at: file)
                    continue
                }
                sizes[file.lastPathComponent] = size
                order.append(file.lastPathComponent)
            }
            loaded = true
        } catch { /* A missing cache must not prevent online previews. */ }
    }

    private func touch(_ name: String) {
        order.removeAll { $0 == name }
        order.append(name)
    }

    private func discard(_ name: String) {
        sizes[name] = nil
        order.removeAll { $0 == name }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    private func trim() {
        var excess = sizes.reduce(-budget) { $0 + (pinned[$1.key] == nil ? $1.value : 0) }
        for name in order where excess > 0 && pinned[name] == nil {
            excess -= sizes[name] ?? 0
            discard(name)
        }
    }

    func remove(_ cover: TourCover) {
        let name = cover.fileName
        active.removeValue(forKey: name)?.task.cancel()
        pinned[name] = nil
        discard(name)
    }

    func cancel() {
        for download in active.values { download.task.cancel() }
        active.removeAll()
    }

    private func cached(_ cover: TourCover, offline: Bool) -> Data? {
        let name = cover.fileName
        guard sizes[name] != nil else { return nil }
        // A saved manifest can predate a photo change. Without the live summary
        // use the most recent image fetched for that exact saved route revision.
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
              let record = try? PropertyListDecoder().decode(Record.self, from: data),
              record.path == cover.path || (offline && pinned[name] == cover),
              valid(record.bytes) else {
            discard(name)
            return nil
        }
        touch(name)
        return record.bytes
    }

    private func valid(_ bytes: Data) -> Bool {
        !bytes.isEmpty && bytes.count <= Self.maximumImageBytes && validate(bytes)
    }

    private func store(_ bytes: Data, for cover: TourCover) {
        let name = cover.fileName
        let record = Record(path: cover.path, bytes: bytes)
        do {
            let encoded = try PropertyListEncoder().encode(record)
            try encoded.write(to: directory.appendingPathComponent(name), options: .atomic)
            sizes[name] = encoded.count
            touch(name)
            trim()
        } catch { /* The list can still display the downloaded image. */ }
    }

    func image(_ cover: TourCover, offline: Bool,
               fetch: @escaping @Sendable () async throws -> Data) async throws -> Data? {
        try Task.checkCancellation()
        loadIndex()
        if let bytes = cached(cover, offline: offline) { return bytes }
        guard !offline else { return nil }
        let name = cover.fileName
        if let current = active[name] {
            if current.cover == cover { return try await current.task.value }
            current.task.cancel()
            active[name] = nil
        }
        retry = retry.filter { $0.value > .now }
        if retry[cover] != nil { throw Failure.pending }
        let task = Task {
            defer { if !Task.isCancelled { active[name] = nil } }
            do {
                try Task.checkCancellation()
                let bytes = try await fetch()
                try Task.checkCancellation()
                guard valid(bytes) else { throw WanderError.invalidResponse }
                store(bytes, for: cover)
                return bytes
            } catch Failure.pending {
                if !Task.isCancelled { retry[cover] = ContinuousClock.Instant.now.advanced(by: .seconds(60)) }
                throw Failure.pending
            }
        }
        active[name] = Download(cover: cover, task: task)
        return try await task.value
    }
}
