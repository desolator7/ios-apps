import SwiftUI
import UIKit
import CoreLocation
import Photos
import ImageIO
import UniformTypeIdentifiers

struct DeviceThumbnail: View {
    let id: String
    @State private var image: UIImage?
    @State private var finished = false

    var body: some View {
        WanderTheme.control.overlay {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if finished {
                Image(systemName: "icloud").accessibilityLabel("Keine lokale Vorschau")
            } else {
                ProgressView()
            }
        }
        .clipped()
        .task(id: id) {
            finished = false
            image = nil
            let result = await DevicePhoto.thumbnail(id: id)
            if !Task.isCancelled {
                image = result
                finished = true
            }
        }
    }
}

// Keep identifiers and distances in memory only. PhotoKit supplies the currently
// authorized assets on each lookup, including after a change to limited access.
struct DevicePhoto {
    let id: String
    let date: Date?
    let distance: Int?

    static func find(lines: [[RoutePoint]], radius: Int, offset: Int) async throws
        -> (photos: [DevicePhoto], next: Int?) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        let area = lines.isEmpty ? nil : PhotoSearchArea(lines: lines, radius: radius)
        let end = area == nil ? min(assets.count, offset + 48) : assets.count
        var matches = [DevicePhoto]()
        for i in min(offset, end)..<end {
            try Task.checkCancellation()
            autoreleasepool {
                let asset = assets.object(at: i)
                var distance: Int?
                if let area {
                    guard let point = asset.location?.coordinate,
                          let meters = area.distance(lat: point.latitude, lon: point.longitude) else { return }
                    distance = meters
                }
                matches.append(DevicePhoto(id: asset.localIdentifier, date: asset.creationDate, distance: distance))
            }
        }
        if area != nil { matches.sort { ($0.distance ?? .max) < ($1.distance ?? .max) } }
        return (matches, end < assets.count ? end : nil)
    }

    private static func asset(_ id: String) -> PHAsset? {
        let permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard permission == .authorized || permission == .limited else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    static func thumbnail(id: String) async -> UIImage? {
        guard let asset = asset(id), !Task.isCancelled else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 300, height: 300),
                                                   contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    func jpeg(includeLocation: Bool) async throws -> Data {
        guard let asset = Self.asset(id) else {
            throw WanderError.message("Das Foto ist nicht mehr verfügbar. Prüfe die Freigabe auf deinem iPhone.")
        }
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let bytes: Data? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
        try Task.checkCancellation()
        guard let bytes, Self.asset(id) != nil else {
            throw WanderError.message("Das Foto konnte nicht geladen werden. Prüfe die Freigabe und die Verbindung zu iCloud.")
        }
        return try Self.encode(bytes, date: asset.creationDate,
                               coordinate: includeLocation ? asset.location?.coordinate : nil)
    }

    // Decode the displayed version (including HEIC edits) and apply orientation.
    // Do not copy the original metadata dictionary, camera identifiers or filename.
    private static func encode(_ data: Data, date: Date?, coordinate: CLLocationCoordinate2D?) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000
        ]
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output as CFMutableData,
                                                                UTType.jpeg.identifier as CFString, 1, nil) else {
            throw WanderError.message("Das Foto lässt sich nicht in JPEG umwandeln.")
        }
        var metadata: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        if let date {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            metadata[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifDateTimeOriginal: formatter.string(from: date),
                kCGImagePropertyExifOffsetTimeOriginal: "+00:00"
            ]
        }
        if let coordinate, CLLocationCoordinate2DIsValid(coordinate) {
            let gps: [CFString: Any] = [
                kCGImagePropertyGPSLatitude: abs(coordinate.latitude),
                kCGImagePropertyGPSLatitudeRef: coordinate.latitude < 0 ? "S" : "N",
                kCGImagePropertyGPSLongitude: abs(coordinate.longitude),
                kCGImagePropertyGPSLongitudeRef: coordinate.longitude < 0 ? "W" : "E"
            ]
            metadata[kCGImagePropertyGPSDictionary] = gps
        }
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw WanderError.message("Die JPEG-Kopie konnte nicht erstellt werden.")
        }
        return output as Data
    }
}
