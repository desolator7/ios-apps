import SwiftUI
import Charts

enum Units {
    static func gap(_ meters: Double) -> String {
        meters < 1000 ? "\(Int(meters.rounded())) m" : km(meters)
    }

    static func km(_ meters: Double) -> String {
        (meters / 1000).formatted(.number.precision(.fractionLength(2))) + " km"
    }

    static func time(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

struct Metrics: View {
    let distance: Double
    let seconds: Double
    let ascent: Double

    var body: some View {
        HStack {
            value(Units.km(distance), "Strecke")
            Spacer()
            value(Units.time(seconds), "Dauer")
            Spacer()
            value("\(Int(ascent.rounded())) m", "Aufstieg")
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }

    private func value(_ number: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(WanderTheme.secondaryText)
            Text(number).font(.headline)
        }.accessibilityElement(children: .combine)
    }
}

struct TourRow: View {
    let tour: Tour
    var primary: TourSortField? = nil
    var offlineOnly = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var visibility: (symbol: String, title: String) {
        switch tour.visibility {
        case "public": return ("globe", "Öffentlich")
        case "group": return ("person.2", "Gruppe")
        default: return ("lock", "Privat")
        }
    }

    private var loop: Bool? {
        guard let start = tour.overview.first?.first, let finish = tour.overview.last?.last,
              tour.overview.count > 1 || (tour.overview.first?.count ?? 0) > 1 else { return nil }
        return tour.isLoop ?? (start.latitude == finish.latitude && start.longitude == finish.longitude)
    }

    private func date(_ raw: String?) -> String? {
        guard let raw, let date = Tour.instant(raw) else { return nil }
        if raw.count == 10 { return raw.split(separator: "-").reversed().joined(separator: ".") }
        return date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().locale(Locale(identifier: "de_DE")))
    }

    private var extra: String? {
        switch primary {
        case .createdAt: return date(tour.createdAt).map { "Tourdatum " + $0 }
        case .updatedAt: return date(tour.updatedAt).map { "Geändert " + $0 }
        case .lastVisit: return date(tour.lastVisit).map { "Zuletzt begangen " + $0 }
        case .descent: return "Abstieg \(Int(tour.descent.rounded())) m"
        case .activity where !tour.location.isEmpty: return tour.activityTitle
        default: return nil
        }
    }

    private var distance: String {
        if tour.distance < 1000 { return "\(Int(tour.distance.rounded())) m" }
        return (tour.distance / 1000).formatted(.number.locale(Locale(identifier: "de_DE")).precision(.fractionLength(1))) + " km"
    }

    private var duration: String {
        let minutes = Int((tour.duration / 60).rounded())
        return minutes < 60 ? "\(minutes) Min." : String(format: "%d:%02d Std.", minutes / 60, minutes % 60)
    }

    @ViewBuilder private var metadata: some View {
        HStack(spacing: 5) {
            if tour.activity != "other" {
                Image(systemName: tour.activity == "hike" ? "figure.hiking" : "bicycle")
                    .accessibilityLabel(tour.activityTitle)
            }
            if let loop {
                Image(systemName: loop ? "arrow.clockwise" : "arrow.right")
                    .accessibilityLabel(loop ? "Rundweg" : "Einwegstrecke")
            }
            Text(tour.location.isEmpty ? tour.activityTitle : tour.location).lineLimit(1)
        }.foregroundStyle(WanderTheme.secondaryText)
        if tour.planned {
            HStack(spacing: 3) {
                Image(systemName: "bookmark")
                Text(date(tour.plannedDate) ?? "Geplant")
            }.foregroundStyle(WanderTheme.accent).layoutPriority(1)
        }
        if tour.completed > 0 {
            HStack(spacing: 2) {
                Image(systemName: tour.openStage ? "checkmark" : "checkmark.circle.fill")
                Text(String(tour.completed))
            }
            .foregroundStyle(tour.openStage ? WanderTheme.gold : WanderTheme.success)
            .padding(.horizontal, tour.openStage ? 4 : 0)
            .background(tour.openStage ? WanderTheme.night : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tour.openStage ? "\(tour.completed). Begehung noch offen" : "\(tour.completed) Mal abgeschlossen")
        }
    }

    @ViewBuilder private var metrics: some View {
        Label(distance, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        Label(duration, systemImage: "clock")
        Label("\(Int(tour.ascent.rounded())) m", systemImage: "arrow.up.right")
    }

    var body: some View {
        let compact = widthClass != .regular
        let size: CGFloat = compact ? 62 : 78
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                  : AnyLayout(HStackLayout(spacing: compact ? 9 : 12))
        layout {
            TourThumbnail(tour: tour, offlineOnly: offlineOnly).frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 4) {
                layout { metadata }.font(.caption)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: visibility.symbol).font(.caption).foregroundStyle(WanderTheme.accent)
                        .accessibilityLabel(visibility.title)
                    Text(tour.name).font(.headline.bold().width(.condensed)).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                if let extra { Text(extra).font(.caption).foregroundStyle(WanderTheme.secondaryText) }
                if tour.distance > 0 {
                    layout { metrics }
                        .labelStyle(CompactMetricStyle())
                        .font(.footnote.bold().width(.condensed)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Text("Ohne Strecke").font(.caption).foregroundStyle(WanderTheme.secondaryText)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !compact && !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(WanderTheme.mutedText)
            }
        }
        .foregroundStyle(WanderTheme.text)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
        .contentShape(Rectangle())
    }
}

private struct CompactMetricStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.foregroundStyle(WanderTheme.accent)
            configuration.title
        }
    }
}

struct Elevation: View {
    struct Sample: Identifiable {
        let id: Int
        let segment: Int
        let distance: Double
        let elevation: Double
    }
    private let samples: [Sample]

    let progress: Double?

    init(lines: [[RoutePoint]], progress: Double? = nil) {
        self.progress = progress
        var result: [Sample] = []
        var distance = 0.0
        let stride = max(1, lines.reduce(0) { $0 + $1.count } / 500)
        for (index, line) in lines.enumerated() {
            for (i, p) in line.enumerated() {
                if i > 0 {
                    let before = line[i - 1]
                    let dx = (p.longitude - before.longitude) * cos(p.latitude * .pi / 180)
                    distance += hypot(dx, p.latitude - before.latitude) * 111.195
                }
                if let h = p.elevation, i % stride == 0 || i == line.count - 1 {
                    result.append(Sample(id: result.count, segment: index, distance: distance, elevation: h))
                }
            }
        }
        samples = result
    }

    var body: some View {
        if samples.count > 1 {
            Chart {
                ForEach(samples) { point in
                    LineMark(x: .value("km", point.distance), y: .value("m", point.elevation),
                         series: .value("Abschnitt", point.segment)).foregroundStyle(WanderTheme.accent)
                }
                if let progress {
                    RuleMark(x: .value("Position", progress / 1000)).foregroundStyle(WanderTheme.track)
                }
            }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 100)
                .accessibilityLabel("Höhenprofil")
        }
    }
}
