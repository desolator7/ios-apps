import Foundation

/// A small snapshot, independent of the tour currently open on the map.
struct RecordingTour: Codable, Hashable {
    struct Visit: Identifiable, Codable, Hashable {
        let id: Int
        let date: String?
    }

    let scope: String
    let id: Int
    let revision: Int
    let name: String
    let visits: [Visit]
    let activity: String?

    init?(_ tour: Tour, scope: String?) {
        guard let scope, !scope.hasSuffix("#guest"), tour.id > 0, tour.revision > 0 else { return nil }
        self.scope = scope
        id = tour.id
        revision = tour.revision
        name = tour.name
        activity = tour.activity
        visits = tour.visits.filter { $0.track == nil }.map { Visit(id: $0.id, date: $0.date) }
    }
}

/// Created only after explicit confirmation. Retries reuse this exact destination.
struct RecordingUpload: Codable, Hashable {
    enum Status: Codable, Hashable {
        case pending, uploaded, review(String)
    }

    let target: RecordingTour
    let visitID: Int?
    let day: String
    var status: Status = .pending

    init(target: RecordingTour, visitID: Int?, day: String) throws {
        if let visitID, !target.visits.contains(where: { $0.id == visitID }) {
            throw WanderError.message("Diese Begehung ist nicht verfügbar oder hat bereits eine Aufzeichnung.")
        }
        self.target = target
        self.visitID = visitID
        self.day = day
    }

    static func localDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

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

/// Estimated geometry is never mixed with measured fixes or their timestamps.
struct RecordingGap: Codable, Hashable {
    struct Response: Decodable {
        struct Segment: Decodable {
            let mode: String
            let points: [RoutePoint]
        }
        let segments: [Segment]
    }

    let index: Int
    let start: TrackPoint
    let end: TrackPoint
    private(set) var road: [RoutePoint]?
    private(set) var metres: Double

    init(index: Int, start: TrackPoint, end: TrackPoint) {
        self.index = index
        self.start = start
        self.end = end
        metres = start.distance(to: end)
    }

    var source: String { road == nil ? "Luftlinie" : "Valhalla" }
    var line: [RoutePoint] {
        [RoutePoint(latitude: start.latitude, longitude: start.longitude)] + (road ?? []) +
        [RoutePoint(latitude: end.latitude, longitude: end.longitude)]
    }

    func request(activity: String?) -> [String: Any] {
        let stops: [[String: Any]] = [start, end].map {
            ["lat": $0.latitude, "lon": $0.longitude, "mode": "snap", "role": "via"]
        }
        return ["waypoints": stops, "activity": activity ?? "hike"]
    }

    func routed(_ result: Response) -> Self? {
        guard result.segments.count == 1, let route = result.segments.first,
              route.mode == "snap", route.points.count >= 2 else { return nil }
        let path = route.points.map {
            TrackPoint(latitude: $0.latitude, longitude: $0.longitude, altitude: nil, time: start.time)
        }
        guard path[0].distance(to: start) < 2, path[path.count - 1].distance(to: end) < 2 else { return nil }
        var copy = self
        copy.road = Array(route.points.dropFirst().dropLast())
        let chain = [start] + Array(path.dropFirst().dropLast()) + [end]
        copy.metres = zip(chain, chain.dropFirst()).reduce(0.0) { $0 + $1.0.distance(to: $1.1) }
        return copy
    }

    var summary: Self {
        var copy = self
        if road != nil { copy.road = [] }
        return copy
    }
}

struct Recording: Identifiable, Hashable, Codable {
    let id: UUID
    let startedAt: Date
    var startedTour: RecordingTour?
    var startedDay: String?
    var originScope: String?
    private(set) var interrupted: Bool?
    private var estimates: [RecordingGap]?
    var gaps: [RecordingGap] { estimates ?? [] }
    var totalDistance: Double { distance + gaps.reduce(0) { $0 + $1.metres } }
    var gapDescription: String? {
        guard !gaps.isEmpty else { return nil }
        let sources = Set(gaps.map(\.source)).sorted().joined(separator: " und ")
        return "Geschätzte Strecke mit " + sources
    }
    mutating func replaceGap(_ gap: RecordingGap) {
        guard let i = gaps.firstIndex(where: { $0.index == gap.index && $0.start == gap.start && $0.end == gap.end }) else { return }
        estimates?[i] = gap
    }
    var upload: RecordingUpload?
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

    var canUpload: Bool {
        !gaps.isEmpty || zip(segmentStarts, segmentStarts.dropFirst() + [pointCount]).contains { pair in pair.1 - pair.0 >= 2 }
    }

    var day: String { startedDay ?? RecordingUpload.localDay(startedAt) }

    func pendingUpload(for scope: String?) -> RecordingUpload? {
        guard endedAt != nil, let upload, upload.status == .pending,
              upload.target.scope == scope else { return nil }
        return upload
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
        if interrupted == true, let previous = points.last, previous.distance(to: point) > 0 {
            estimates = gaps + [RecordingGap(index: pointCount, start: previous, end: point)]
        }
        interrupted = nil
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
        interrupted = nil
        elapsed = duration(at: date)
        runningSince = nil
    }

    mutating func recover() {
        // After a crash we only know that recording ran until the last durable fix.
        guard runningSince != nil else { return }
        let bridge = interrupted == true || (!needsSegment && !points.isEmpty)
        pause(at: points.last?.time ?? startedAt)
        if bridge { interrupted = true }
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
        copy.estimates = estimates?.map(\.summary)
        return copy
    }

    // The summary records the actual pause time even if a crash or write failure
    // left no pause event in the journal. Only rehydrate the missing point data.
    func restoringPoints(from journal: Recording) throws -> Recording {
        guard id == journal.id, startedAt == journal.startedAt, pointCount == journal.points.count,
              segmentStarts == journal.segmentStarts else { throw CocoaError(.fileReadCorruptFile) }
        var copy = self
        copy.points = journal.points
        if estimates != nil {
            guard estimates == journal.estimates?.map(\.summary) else { throw CocoaError(.fileReadCorruptFile) }
            copy.estimates = journal.estimates
        }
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
        let bridges = Dictionary(uniqueKeysWithValues: gaps.map { ($0.index, $0) })
        for (index, segment) in zip(segmentStarts, segments) where !segment.isEmpty {
            if let gap = bridges[index] {
                xml += "<trkseg>\n"
                for point in gap.line {
                    xml += "<trkpt lat=\"\(decimal(point.latitude))\" lon=\"\(decimal(point.longitude))\">"
                    xml += "<src>WanderNavi · geschätzt · \(gap.source)</src></trkpt>\n"
                }
                xml += "</trkseg>\n"
            }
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
