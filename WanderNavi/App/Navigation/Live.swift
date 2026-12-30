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

/// Position on a polyline. A gap between segments is never a walkable edge.
struct Course {
    private struct Edge {
        let start: RoutePoint
        let scale, dx, dy, length, at: Double
    }
    private var edges = [Edge]()
    private(set) var length = 0.0
    private static let meters = 111_195.08

    struct Match {
        let distance: Double
        let offset: Double
    }

    init(_ lines: [[RoutePoint]]) {
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) {
                let scale = Self.meters * cos((a.latitude + b.latitude) * .pi / 360)
                let dx = (b.longitude - a.longitude).remainder(dividingBy: 360) * scale
                let dy = (b.latitude - a.latitude) * Self.meters
                let meters = hypot(dx, dy)
                guard meters > 0 else { continue }
                edges.append(Edge(start: a, scale: scale, dx: dx, dy: dy, length: meters, at: length))
                length += meters
            }
        }
    }

    func project(lat: Double, lon: Double, previous: Double?) -> Match? {
        var match: Match?
        var nearest = Double.infinity
        for edge in edges {
            let x = (lon - edge.start.longitude).remainder(dividingBy: 360) * edge.scale
            let y = (lat - edge.start.latitude) * Self.meters
            let along = min(1, max(0, (x * edge.dx + y * edge.dy) / (edge.length * edge.length)))
            let offset = hypot(x - along * edge.dx, y - along * edge.dy)
            guard offset <= nearest + 10 else { continue }
            nearest = min(nearest, offset)
            let distance = edge.at + along * edge.length
            // At a crossing or return leg prefer the last confirmed stretch.
            if let best = match, best.offset <= nearest + 10 {
                if let previous {
                    if abs(previous - best.distance) <= abs(previous - distance) { continue }
                } else if best.offset <= offset + 0.1 { continue }
            }
            match = Match(distance: distance, offset: offset)
        }
        return match
    }
}
