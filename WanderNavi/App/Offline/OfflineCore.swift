import Foundation

enum OfflineError: LocalizedError {
    case route, tooLarge, full, throttled, missing, unreadable

    var errorDescription: String? {
        switch self {
        case .route: return "Bitte öffne zuerst eine Tour mit einer vollständigen Strecke."
        case .tooLarge: return "Die Karte überschreitet das Limit von 1.200 Kacheln oder 60 MiB."
        case .full: return "Zu wenig freier Speicher. Entferne ältere Karten und setze den Download fort."
        case .throttled: return "OpenTopoMap begrenzt den Download. Bitte später fortsetzen."
        case .missing: return "Kartenkachel nicht verfügbar. Bitte später fortsetzen."
        case .unreadable: return "Ein Offline-Paket konnte nicht gelesen werden."
        }
    }
}

struct OfflineTile: Hashable, Codable {
    let z, x, y: Int

    var fileName: String { "\(z)-\(x)-\(y).png" }
    var url: URL { URL(string: "https://a.tile.opentopomap.org/\(z)/\(x)/\(y).png")! }

    // Same 500 m corridor as the PWA. Never leave a zoom level half-covered.
    static func corridor(_ tour: Tour, limit: Int = 1200) throws -> [OfflineTile] {
        let lines = tour.lines.filter { $0.count > 1 }
        guard tour.isDetail, !lines.isEmpty else { throw OfflineError.route }
        var result: [OfflineTile] = []
        for z in 12...15 {
            let world = 1 << z
            let scale = Double(world)
            var found = Set<OfflineTile>()
            let start = result.count
            for line in lines {
                var previous: (x: Double, y: Double)?
                for point in line {
                    guard (-180...180).contains(point.longitude),
                          (-85.051129...85.051129).contains(point.latitude)
                    else { throw OfflineError.route }
                    let phi = point.latitude * .pi / 180
                    let x = (point.longitude + 180) * scale / 360
                    let y = (1 - asinh(tan(phi)) / .pi) * scale / 2
                    // Cross the date line on the short side of the world.
                    var dx = (previous?.x ?? x) - x
                    if abs(dx) > scale / 2 { dx += dx > 0 ? -scale : scale }
                    let dy = (previous?.y ?? y) - y
                    let steps = max(1, Int(ceil(hypot(dx, dy) * 4)))
                    let radius = 500 * scale / (40_075_016.69 * cos(phi)) + 0.125
                    for step in 0..<steps {
                        let ratio = Double(step) / Double(steps)
                        let cx = x + dx * ratio, cy = y + dy * ratio
                        let top = max(0, Int(floor(cy - radius)))
                        let bottom = min(world - 1, Int(floor(cy + radius)))
                        for tx in Int(floor(cx - radius))...Int(floor(cx + radius)) {
                            for ty in top...bottom {
                                let tile = OfflineTile(z: z, x: (tx + world) % world, y: ty)
                                guard found.insert(tile).inserted else { continue }
                                guard result.count < limit else {
                                    guard start > 0 else { throw OfflineError.tooLarge }
                                    return Array(result.prefix(start))
                                }
                                result.append(tile)
                            }
                        }
                    }
                    previous = (x, y)
                }
            }
        }
        return result
    }
}

struct OfflinePackage: Identifiable, Codable {
    static let maxBytes = 60 * 1024 * 1024
    var tour: Tour
    let tiles: [OfflineTile]
    var id: Int { tour.id }
    var count = 0
    var bytes = 0
    var total: Int { tiles.count }
    var ready: Bool { total > 0 && count == total && bytes <= Self.maxBytes }

    // Always reconstruct progress from actual files, even after force quit.
    private enum CodingKeys: CodingKey { case tour, tiles }
}

/// One directory per server/account pair. All filesystem work runs off the main actor.
actor OfflineDisk {
    nonisolated let directory: URL
    private(set) var unreadable = false

    init(directory: URL) {
        self.directory = directory
    }

    private func manifest(_ id: Int) -> URL {
        directory.appendingPathComponent("\(id).json")
    }

    private func manifests() throws -> [OfflinePackage] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        unreadable = false
        return files.filter { $0.pathExtension == "json" }.compactMap {
            guard let data = try? Data(contentsOf: $0),
                  let package = try? JSONDecoder().decode(OfflinePackage.self, from: data),
                  manifest(package.id).lastPathComponent == $0.lastPathComponent else {
                unreadable = true
                return nil
            }
            return package
        }
    }

    private func inventory(_ source: OfflinePackage) -> OfflinePackage {
        var package = source
        for tile in source.tiles {
            let file = directory.appendingPathComponent(tile.fileName)
            if let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 {
                package.bytes += bytes
                package.count += 1
            }
        }
        return package
    }

    func restore() throws -> [OfflinePackage] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        var folder = directory
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try folder.setResourceValues(policy)
        #endif
        return try manifests().map(inventory).sorted {
            $0.tour.name.localizedStandardCompare($1.tour.name) == .orderedAscending
        }
    }

    func plan(_ tour: Tour) throws -> OfflinePackage {
        inventory(OfflinePackage(tour: tour, tiles: try OfflineTile.corridor(tour)))
    }

    /// Refresh the saved gallery without creating a package or changing its map corridor.
    func updatePhotos(_ tour: Tour) throws -> Bool {
        let file = manifest(tour.id)
        guard tour.isDetail, FileManager.default.fileExists(atPath: file.path) else { return false }
        var saved = try JSONDecoder().decode(OfflinePackage.self, from: Data(contentsOf: file))
        guard saved.id == tour.id, saved.tour.revision == tour.revision else { return false }
        if saved.tour != tour {
            saved.tour = tour
            try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        }
        return true
    }

    private func cleanUnusedTiles() throws {
        let keep = Set(try manifests().flatMap(\.tiles).map(\.fileName))
        // A damaged manifest must not prevent access to other routes or cause
        // their shared images to be deleted before the manifest is replaced.
        guard !unreadable else { return }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "png" && !keep.contains(file.lastPathComponent) {
            try FileManager.default.removeItem(at: file)
        }
    }

    func delete(_ tour: Tour) throws {
        try FileManager.default.removeItem(at: manifest(tour.id))
        try cleanUnusedTiles()
    }

    func download(
        _ tour: Tour,
        fetch: @Sendable (OfflineTile) async throws -> Data,
        progress: @Sendable (OfflinePackage) async -> Void
    ) async throws {
        var package = try plan(tour)
        try Task.checkCancellation()
        // Persist every reference before writing the first image, so interrupted
        // downloads remain usable and other tours can't remove their tiles.
        let file = manifest(tour.id)
        let replacing = FileManager.default.fileExists(atPath: file.path)
        try JSONEncoder().encode(package).write(to: file, options: .atomic)
        if replacing { try cleanUnusedTiles() }
        await progress(package)
        guard package.bytes <= OfflinePackage.maxBytes else { throw OfflineError.tooLarge }
        #if os(iOS)
        let values = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        var free = (values.volumeAvailableCapacityForImportantUsage ?? Int64.max) - 10 * 1024 * 1024
        #endif
        for tile in package.tiles {
            try Task.checkCancellation()
            let destination = directory.appendingPathComponent(tile.fileName)
            if let size = try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 { continue }
            let image = try await fetch(tile)
            try Task.checkCancellation()
            guard !image.isEmpty else { throw OfflineError.missing }
            guard package.bytes + image.count <= OfflinePackage.maxBytes else { throw OfflineError.tooLarge }
            #if os(iOS)
            free -= Int64(image.count)
            guard free >= 0 else { throw OfflineError.full }
            #endif
            try image.write(to: destination, options: .atomic)
            package.count += 1
            package.bytes += image.count
            await progress(package)
        }
    }
}
