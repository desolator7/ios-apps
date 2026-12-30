import Foundation

struct TrackPoint: Hashable, Codable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    let time: Date

    func distance(to other: TrackPoint) -> Double {
        let radians = Double.pi / 180
        let lat = sin((latitude - other.latitude) * radians / 2)
        let lon = sin((longitude - other.longitude) * radians / 2)
        let a = lat * lat + cos(latitude * radians) * cos(other.latitude * radians) * lon * lon
        return 12_742_000 * asin(sqrt(min(1, a)))
    }
}

struct Recording: Identifiable, Hashable, Codable {
    let id: UUID
    let startedAt: Date
    private(set) var endedAt: Date?
    private(set) var points: [TrackPoint] = []
    private(set) var pointCount = 0
    private(set) var distance = 0.0
    private(set) var ascent = 0.0
    private var segmentStarts: [Int] = []
    private var needsSegment = true
    private var runningSince: Date?
    private var elapsed: TimeInterval = 0
    private var elevationAnchor: Double?

    init(id: UUID = UUID(), startedAt: Date) {
        self.id = id
        self.startedAt = startedAt
        runningSince = startedAt
    }

    var segments: [[TrackPoint]] {
        guard !points.isEmpty else { return [] }
        return zip(segmentStarts, segmentStarts.dropFirst() + [points.count]).map {
            Array(points[$0..<$1])
        }
    }

    func duration(at date: Date) -> TimeInterval {
        elapsed + (runningSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    func accepts(_ point: TrackPoint) -> Bool {
        guard let runningSince, point.time >= runningSince,
              (-90...90).contains(point.latitude), (-180...180).contains(point.longitude),
              point.altitude?.isFinite != false else { return false }
        return points.last.map { point.time > $0.time } ?? true
    }

    func isFresh(_ point: TrackPoint, at now: Date, after lastFix: Date?) -> Bool {
        accepts(point) && (-2...30).contains(now.timeIntervalSince(point.time)) &&
            (lastFix.map { point.time > $0 } ?? true)
    }

    // Sharing also needs stationary fixes. Keep the GPX sampling distance unchanged.
    func shouldSample(_ point: TrackPoint) -> Bool {
        needsSegment || (points.last.map { $0.distance(to: point) >= 5 } ?? true)
    }

    mutating func append(_ point: TrackPoint) {
        guard accepts(point) else { return }
        // Keep GPX segments and distance independent across pauses and GPS outages.
        if let last = points.last, !needsSegment,
           point.time.timeIntervalSince(last.time) <= 120 {
            distance += last.distance(to: point)
        } else {
            segmentStarts.append(pointCount)
            needsSegment = false
            elevationAnchor = nil
        }
        // Ignore small vertical oscillations without losing a gradual climb.
        if let previous = elevationAnchor, let altitude = point.altitude {
            if abs(altitude - previous) >= 5 {
                ascent += max(0, altitude - previous)
                elevationAnchor = altitude
            }
        } else {
            elevationAnchor = point.altitude
        }
        points.append(point)
        pointCount += 1
    }

    mutating func pause(at date: Date) {
        elapsed = duration(at: date)
        runningSince = nil
    }

    mutating func recover() {
        // After a crash we only know that recording ran until the last durable fix.
        pause(at: points.last?.time ?? startedAt)
    }

    mutating func resume(at date: Date) {
        guard endedAt == nil else { return }
        recover()
        runningSince = date
        needsSegment = true
    }

    mutating func finish(at date: Date) {
        pause(at: date)
        endedAt = date
    }

    // Keep only small summaries in the library; load old point data on demand.
    var summary: Recording {
        var copy = self
        copy.points = []
        return copy
    }

    func gpx() -> Data {
        let timestamp = ISO8601DateFormatter()
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let locale = Locale(identifier: "en_US_POSIX")
        func decimal(_ value: Double) -> String {
            String(format: "%.7f", locale: locale, value)
        }
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx xmlns="http://www.topografix.com/GPX/1/1" version="1.1" creator="WanderNavi iOS">
        <trk><name>WanderNavi \(timestamp.string(from: startedAt))</name>

        """
        for segment in segments where !segment.isEmpty {
            xml += "<trkseg>\n"
            for point in segment {
                xml += "<trkpt lat=\"\(decimal(point.latitude))\" lon=\"\(decimal(point.longitude))\">"
                if let altitude = point.altitude { xml += "<ele>\(decimal(altitude))</ele>" }
                xml += "<time>\(timestamp.string(from: point.time))</time></trkpt>\n"
            }
            xml += "</trkseg>\n"
        }
        return Data((xml + "</trk>\n</gpx>\n").utf8)
    }
}
