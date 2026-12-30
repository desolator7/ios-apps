import Foundation

struct GroupPosition: Decodable, Identifiable {
    let id: Int
    let name: String
    let group: String
    let lat: Double
    let lon: Double
    let accuracy: Double
    let remaining: TimeInterval
}

struct LiveHandle: Decodable { let handle: UUID }
struct LiveReply: Decodable { let ok: Bool }

enum Compass {
    /// Clockwise degrees from north. Keep the result unwrapped so a pointer can cross north smoothly.
    static func direction(previous: Double?, trueHeading: Double? = nil, magneticHeading: Double? = nil,
                          headingAccuracy: Double? = nil, course: Double? = nil, speed: Double? = nil) -> Double? {
        func valid(_ value: Double?) -> Double? {
            guard let value, (0...360).contains(value) else { return nil }
            return value
        }
        let heading: Double?
        if let headingAccuracy, headingAccuracy.isFinite, headingAccuracy >= 0 {
            heading = valid(trueHeading) ?? valid(magneticHeading)
        } else {
            heading = nil
        }
        let raw: Double
        if let heading {
            raw = heading
        } else if let speed, speed.isFinite, speed >= 1, let course = valid(course) {
            raw = course
        } else {
            return nil
        }
        guard let previous, previous.isFinite else { return raw }
        // Match the PWA's smoothing factor and shortest arc, including 359° ↔ 0°.
        let delta = (raw - previous.truncatingRemainder(dividingBy: 360) + 540)
            .truncatingRemainder(dividingBy: 360) - 180
        return previous + delta * 0.32
    }
}

/// Position on a polyline. A gap between segments is never a walkable edge.
struct Course {
    private struct Edge {
        let start: RoutePoint
        let scale, dx, dy, length, at: Double
        var elapsed: Double = 0
        var seconds: Double?
    }
    private var edges = [Edge]()
    private(set) var length = 0.0
    private(set) var duration = 0.0
    private var destinations: [(Double, String)] = []
    private static let meters = 111_195.08
    private static let validAccuracy = 0.0...100.0

    struct Match {
        /// Progress can prefer a recently followed leg at a crossing.
        let distance: Double
        /// The connector always uses the closest point, regardless of the progress leg.
        let offset: Double
        let nearest: RoutePoint

        /// A visual hint may appear before the PWA's off-course limit freezes progress.
        func showsDeviation(accuracy: Double) -> Bool {
            isOffCourse(accuracy: accuracy) || (Course.validAccuracy.contains(accuracy) && offset >= max(15, 2 * accuracy))
        }

        func isOffCourse(accuracy: Double) -> Bool {
            Course.validAccuracy.contains(accuracy) && offset > max(50, accuracy)
        }
    }

    static func acceptsFix(accuracy: Double, age: TimeInterval) -> Bool {
        validAccuracy.contains(accuracy) && abs(age) <= 30
    }

    init(_ lines: [[RoutePoint]], durations: [Double?] = [], total: Double = 0, stops: [TourWaypoint] = []) {
        var timedDistance = 0.0, timedSeconds = 0.0
        for (index, line) in lines.enumerated() {
            let from = edges.count, start = length
            let times = line.compactMap(\.elapsed)
            let valid = times.count == line.count && (times.last ?? 0) > (times.first ?? 0)
                && zip(times, times.dropFirst()).allSatisfy { $0.0 <= $0.1 }
            for (a, b) in zip(line, line.dropFirst()) {
                let scale = Self.meters * cos((a.latitude + b.latitude) * .pi / 360)
                let dx = (b.longitude - a.longitude).remainder(dividingBy: 360) * scale
                let dy = (b.latitude - a.latitude) * Self.meters
                let meters = hypot(dx, dy)
                guard meters > 0 else { continue }
                edges.append(Edge(start: a, scale: scale, dx: dx, dy: dy, length: meters, at: length,
                                  seconds: valid ? (b.elapsed ?? 0) - (a.elapsed ?? 0) : nil))
                length += meters
            }
            for i in from..<edges.count {
                if !valid, index < durations.count, let seconds = durations[index], seconds > 0 {
                    edges[i].seconds = seconds * edges[i].length / (length - start)
                }
                if let seconds = edges[i].seconds {
                    timedSeconds += seconds
                    timedDistance += edges[i].length
                }
            }
        }
        let missing = max(0, length - timedDistance)
        let pace = missing > 0 && total > timedSeconds ? (total - timedSeconds) / missing
            : (timedDistance > 0 ? timedSeconds / timedDistance : 0)
        let estimated = timedSeconds + missing * pace
        let factor = total > 0 && estimated > 0 ? total / estimated : 1
        for i in edges.indices {
            let seconds = (edges[i].seconds ?? edges[i].length * pace) * factor
            edges[i].elapsed = duration
            edges[i].seconds = seconds
            duration += seconds
        }
        var previous = 0.0
        for point in stops where point.role == "via" {
            if let hit = project(lat: point.latitude, lon: point.longitude, previous: previous, minimum: previous) {
                previous = hit.distance
                if !point.name.isEmpty { destinations.append((previous, point.name)) }
            }
        }
    }

    func next(after along: Double) -> (Double, String)? {
        destinations.first { $0.0 > along + 10 }
    }

    func remaining(at along: Double) -> Double {
        guard let edge = edges.first(where: { $0.at + $0.length >= along }) else { return 0 }
        let used = min(1, max(0, (along - edge.at) / edge.length))
        return max(0, duration - edge.elapsed - used * (edge.seconds ?? 0))
    }

    func project(lat: Double, lon: Double, previous: Double?, minimum: Double = 0) -> Match? {
        guard (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        var match: (distance: Double, offset: Double)?
        var nearest: (offset: Double, edge: Edge, fraction: Double)?
        for edge in edges {
            let x = (lon - edge.start.longitude).remainder(dividingBy: 360) * edge.scale
            let y = (lat - edge.start.latitude) * Self.meters
            let along = min(1, max(0, (x * edge.dx + y * edge.dy) / (edge.length * edge.length)))
            let offset = hypot(x - along * edge.dx, y - along * edge.dy)
            let distance = edge.at + along * edge.length
            // At a crossing or return leg prefer the last confirmed stretch.
            if distance + 0.1 < minimum { continue }
            if offset < (nearest?.offset ?? .infinity) { nearest = (offset, edge, along) }
            guard let nearest, offset <= nearest.offset + 10 else { continue }
            if let best = match, best.offset <= nearest.offset + 10 {
                if let previous {
                    if abs(previous - best.distance) <= abs(previous - distance) { continue }
                } else if best.offset <= offset + 0.1 { continue }
            }
            match = (distance, offset)
        }
        guard let nearest, let match else { return nil }
        let edge = nearest.edge
        let latitude = edge.start.latitude + nearest.fraction * edge.dy / Self.meters
        let longitude = edge.start.longitude + (edge.scale == 0 ? 0 : nearest.fraction * edge.dx / edge.scale)
        let point = RoutePoint(latitude: latitude, longitude: longitude.remainder(dividingBy: 360))
        return Match(distance: match.distance, offset: nearest.offset, nearest: point)
    }
}

extension MapWindow {
    mutating func fitDeviation(from position: RoutePoint, to nearest: RoutePoint) {
        let delta = (nearest.longitude - position.longitude).remainder(dividingBy: 360)
        let endpoint = RoutePoint(latitude: nearest.latitude, longitude: position.longitude + delta)
        fit([[position, endpoint]], maximumZoom: 19)
        longitude = longitude.remainder(dividingBy: 360)
    }
}
