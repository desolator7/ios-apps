import Combine
import CryptoKit
import Foundation
import ImageIO
import MapKit
import UniformTypeIdentifiers

struct ThumbnailRequest: Equatable {
    let scope: String
    let cover: TourCover
    let offline: Bool
}

@MainActor
final class OfflineStore: ObservableObject {
    @Published private(set) var scope: String?
    @Published private(set) var packages: [OfflinePackage] = []
    @Published private(set) var downloadingID: Int?
    @Published var message: String?

    private var disk: OfflineDisk?
    private var thumbnails: TourThumbnailCache?
    private var thumbnailRetries = [Int: Task<Void, Never>]()
    private var job: Task<Void, Never>?
    private var overlays: [Int: MKTileOverlay] = [:]
    private let source = TopoSource()

    func select(scope: String?) async {
        guard scope != self.scope else { return }
        cancel()
        for task in thumbnailRetries.values { task.cancel() }
        thumbnailRetries.removeAll()
        if let previous = thumbnails { Task { await previous.cancel() } }
        thumbnails = nil
        disk = nil
        downloadingID = nil
        packages = []
        overlays.removeAll()
        message = nil
        self.scope = scope
        guard let scope else { return }
        let key = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
        let folder = URL.applicationSupportDirectory.appending(path: "Offline").appending(path: key)
        let disk = OfflineDisk(directory: folder)
        self.disk = disk
        thumbnails = TourThumbnailCache(directory: folder.appending(path: "Thumbnails")) { bytes in
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let type = CGImageSourceGetType(source), type as String == UTType.webP.identifier,
                  CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) == 1,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  properties[kCGImagePropertyPixelWidth] as? Int == 256,
                  properties[kCGImagePropertyPixelHeight] as? Int == 256 else { return false }
            return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
        }
        await reload(disk)
    }

    private func reload(_ disk: OfflineDisk) async {
        do {
            let restored = try await disk.restore()
            let unreadable = await disk.unreadable
            guard self.disk === disk else { return }
            await thumbnails?.pin(restored.map(\.tour))
            guard self.disk === disk else { return }
            packages = restored
            if unreadable { message = OfflineError.unreadable.localizedDescription }
        } catch {
            if self.disk === disk { message = error.localizedDescription }
        }
    }

    private var available: Bool {
        guard downloadingID == nil else {
            message = "Es läuft bereits ein Kartendownload."
            return false
        }
        guard disk != nil else {
            message = "Bitte wähle zuerst einen Server."
            return false
        }
        message = nil
        return true
    }

    func plan(_ tour: Tour) async -> Int? {
        guard available, let disk else { return nil }
        do {
            let package = try await disk.plan(tour)
            guard self.disk === disk else { return nil }
            return package.total - package.count
        } catch {
            if self.disk === disk { message = error.localizedDescription }
            return nil
        }
    }

    func thumbnailRequest(for tour: Tour, server: WanderServer, offlineOnly: Bool) -> ThumbnailRequest? {
        guard let scope, scope == server.scope else { return nil }
        // The list has fresh covers. A saved detail can be older than that list.
        let current = tour.isDetail
            ? server.tours.first { $0.id == tour.id && $0.revision == tour.revision }
            : tour
        guard let cover = TourCover(current ?? tour) else { return nil }
        let canFetch = !offlineOnly && current != nil &&
            server.session?.permitsPhotoRequest(account: server.userID, writing: false) == true
        return ThumbnailRequest(scope: scope, cover: cover, offline: !canFetch)
    }

    func thumbnail(_ request: ThumbnailRequest, server: WanderServer) async throws -> Data? {
        guard let thumbnails, scope == request.scope, server.scope == scope else { return nil }
        if !request.offline, let current = server.tours.first(where: { $0.id == request.cover.id }),
           TourCover(current) != request.cover { return nil }
        let result = try await thumbnails.image(request.cover, offline: request.offline) {
            try await server.thumbnail(request.cover, scope: request.scope)
        }
        guard self.thumbnails === thumbnails, server.scope == request.scope else { return nil }
        return result
    }

    func refreshThumbnail(for tour: Tour, server: WanderServer) async {
        guard let scope, let disk, let thumbnails, tour.isDetail else { return }
        let id = tour.id
        @MainActor func current() -> Bool {
            self.disk === disk && self.thumbnails === thumbnails && server.scope == scope &&
            server.tours.contains { $0.id == id && $0.revision == tour.revision && $0.cover == tour.cover }
        }
        guard current() else { return }
        thumbnailRetries.removeValue(forKey: id)?.cancel()
        await thumbnails.prepareUpdate(tour)
        guard current() else { return }
        do {
            if try await disk.updatePhotos(tour) {
                guard current() else { return }
                if let index = packages.firstIndex(where: { $0.id == id && $0.tour.revision == tour.revision }) {
                    packages[index].tour = tour
                    await thumbnails.pin(packages.map(\.tour))
                } else {
                    await reload(disk)
                }
            }
        } catch {
            if current() { message = "Die Fotodaten der Offline-Tour konnten nicht aktualisiert werden." }
        }
        guard current(), let cover = TourCover(tour) else { return }
        let request = ThumbnailRequest(scope: scope, cover: cover, offline: false)
        do {
            _ = try await thumbnail(request, server: server)
        } catch TourThumbnailCache.Failure.pending {
            // A saved gallery must also finish refreshing after the list row disappears.
            guard current(), packages.contains(where: { TourCover($0.tour) == cover }) else { return }
            thumbnailRetries[id] = Task { [weak self, weak server] in
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self, let server else { return }
                defer { if !Task.isCancelled { self.thumbnailRetries[id] = nil } }
                guard self.disk === disk, self.packages.contains(where: { TourCover($0.tour) == cover }) else { return }
                _ = try? await self.thumbnail(request, server: server)
            }
        } catch { /* The route outline remains available until the next online load. */ }
    }

    private func saveThumbnail(_ tour: Tour, server: WanderServer, disk: OfflineDisk) async {
        guard self.disk === disk, !Task.isCancelled, let scope, server.scope == scope,
              let cover = TourCover(tour) else { return }
        // A newly opened detail can be newer than the list, or the only tour
        // loaded so far. The package should keep the cover of that detail.
        let canFetch = server.session?.permitsPhotoRequest(account: server.userID, writing: false) == true
        let request = ThumbnailRequest(scope: scope, cover: cover, offline: !canFetch)
        await thumbnails?.pin(packages.map(\.tour) + [tour])
        _ = try? await thumbnail(request, server: server)
    }

    func save(_ tour: Tour, server: WanderServer) async {
        guard available, let disk, scope == server.scope else { return }
        downloadingID = tour.id
        overlays[tour.id] = nil
        let job = Task { [source] in
            async let preview: Void = saveThumbnail(tour, server: server, disk: disk)
            do {
                try await disk.download(tour, fetch: { try await source.image($0) }) { package in
                    await self.update(package, disk: disk)
                }
            } catch {
                if self.disk === disk, !Task.isCancelled { message = error.localizedDescription }
            }
            await preview
            // Account for shared tiles, including after interrupted downloads.
            await reload(disk)
            guard self.disk === disk else { return }
            downloadingID = nil
            self.job = nil
        }
        self.job = job
        await job.value
    }

    private func update(_ package: OfflinePackage, disk: OfflineDisk) {
        guard self.disk === disk else { return }
        if let index = packages.firstIndex(where: { $0.id == package.id }) {
            // Later tile callbacks still carry the snapshot from download start.
            // Preserve gallery changes made while these tiles were being fetched.
            if packages[index].tour.revision == package.tour.revision, package.count > packages[index].count {
                packages[index].count = package.count
                packages[index].bytes = package.bytes
            } else {
                packages[index] = package
            }
        } else {
            packages.append(package)
        }
    }

    func cancel() {
        job?.cancel()
    }

    func delete(_ tour: Tour) async {
        guard available, let disk else { return }
        thumbnailRetries.removeValue(forKey: tour.id)?.cancel()
        overlays[tour.id] = nil
        do {
            try await disk.delete(tour)
            if self.disk === disk, let cover = TourCover(tour) {
                await thumbnails?.remove(cover)
            }
        } catch {
            if self.disk === disk { message = error.localizedDescription }
        }
        await reload(disk)
    }

    func overlay(for tour: Tour) -> MKTileOverlay? {
        guard let disk, let package = packages.first(where: { $0.id == tour.id }),
              package.ready, package.tour.revision == tour.revision else { return nil }
        if let cached = overlays[tour.id] { return cached }
        let overlay = TopoOverlay(directory: disk.directory, tiles: package.tiles)
        overlays[tour.id] = overlay
        return overlay
    }
}

private actor TopoSource {
    private let session: URLSession
    private var lastRequest: ContinuousClock.Instant?

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "WanderNavi iOS (https://github.com/desolator7/ios-apps)",
            "Accept": "image/png"
        ]
        session = URLSession(configuration: config)
    }

    func image(_ tile: OfflineTile) async throws -> Data {
        // Keep the PWA's request interval across cancellations and account changes.
        if let lastRequest {
            try await Task.sleep(until: lastRequest.advanced(by: .milliseconds(500)), clock: .continuous)
        }
        try Task.checkCancellation()
        lastRequest = .now
        let (data, response) = try await session.data(from: tile.url)
        guard let http = response as? HTTPURLResponse else { throw OfflineError.missing }
        if http.statusCode == 429 { throw OfflineError.throttled }
        guard http.statusCode == 200, http.mimeType == "image/png",
              let image = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(image) == .statusComplete,
              let png = CGImageSourceCreateImageAtIndex(image, 0, nil),
              png.width == 256, png.height == 256 else { throw OfflineError.missing }
        return data
    }
}

private final class TopoOverlay: MKTileOverlay {
    private let directory: URL
    private let tiles: Set<OfflineTile>

    init(directory: URL, tiles: [OfflineTile]) {
        self.directory = directory
        self.tiles = Set(tiles)
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        minimumZ = 8
        maximumZ = tiles.map(\.z).max() ?? 12
    }

    // Only read the confirmed corridor. Never fetch extra tiles in response to a pan.
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let tile = OfflineTile(z: path.z, x: path.x, y: path.y)
        DispatchQueue.global(qos: .userInitiated).async {
            if tile.z < 12 {
                result(self.overview(tile), nil)
            } else if self.tiles.contains(tile) {
                do {
                    result(try Data(contentsOf: self.directory.appendingPathComponent(tile.fileName)), nil)
                } catch {
                    result(nil, error)
                }
            } else {
                result(nil, nil)
            }
        }
    }

    // Fit long hikes on screen in airplane mode using only the downloaded z12 images.
    private func overview(_ tile: OfflineTile) -> Data? {
        guard (8...11).contains(tile.z) else { return nil }
        let factor = 1 << (12 - tile.z)
        let children = tiles.filter { $0.z == 12 && $0.x / factor == tile.x && $0.y / factor == tile.y }
        guard !children.isEmpty,
              let context = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let side = 256 / factor
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: side]
        for child in children {
            let url = directory.appendingPathComponent(child.fileName)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { continue }
            let x = child.x % factor, y = factor - 1 - child.y % factor
            context.draw(image, in: CGRect(x: x * side, y: y * side, width: side, height: side))
        }
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
