import SwiftUI
import CoreLocation

struct RecordingBar: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var live: LiveSharing
    @Environment(\.verticalSizeClass) private var vertical
    @ObservedObject var model: Explorer
    let recording: Recording
    let course: Course
    let along: Double?
    let offCourse: Bool
    let navigation: Bool
    let open: (Tour) -> Void
    let edit: (Tour) -> Void
    @State private var stop = false

    var body: some View {
        VStack(spacing: 5) {
            if recorder.routing {
                Text("Valhalla berechnet die Lücke …").font(.caption)
            } else if recording.interrupted == true {
                Text(recorder.isRecording ? "Warte auf den ersten neuen Standort …" : "Mit „Weiter“ wird die Lücke geschätzt.").font(.caption)
            } else if let estimate = recording.gapDescription {
                Text(estimate).font(.caption).foregroundStyle(WanderTheme.warning)
            }
            if model.planner == nil, vertical != .compact, let route = model.active, route.hasNavigableRoute {
                HStack {
                    Button(route.name) { open(route) }.font(.subheadline.bold()).lineLimit(1)
                    Spacer()
                    Button("Live-Route bearbeiten", systemImage: "pencil") { edit(route) }.font(.caption)
                }
                if course.length > 0 {
                    ProgressView(value: min(1, (along ?? 0) / course.length))
                    HStack {
                        if offCourse { Text("Abseits der Route").foregroundStyle(WanderTheme.warning) }
                        else {
                            Text("\(Units.km(course.length - (along ?? 0))) übrig")
                            if let next = course.next(after: along ?? 0) {
                                Text("· \(next.1) in \(Units.km(next.0 - (along ?? 0)))").lineLimit(1)
                            }
                        }
                        Spacer()
                        if course.duration > 0 {
                            let remain = course.remaining(at: along ?? 0)
                            Text(Units.time(remain))
                            if recorder.isRecording, !offCourse, let fix = recorder.location,
                               Course.acceptsFix(accuracy: fix.horizontalAccuracy, age: fix.timestamp.timeIntervalSinceNow) {
                                Text("· " + Date().addingTimeInterval(remain).formatted(date: .omitted, time: .shortened))
                            }
                        }
                    }.font(.caption2).foregroundStyle(WanderTheme.secondaryText)
                }
            }
            HStack(spacing: 12) {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Units.time(recording.duration(at: tick.date))) · \(Units.km(recording.totalDistance)) · ↗ \(Int(recording.ascent)) m")
                            .font(.subheadline.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                        HStack {
                            if !recorder.isRecording { Text("Pausiert").foregroundStyle(WanderTheme.warning) }
                            else if let fix = recorder.location, tick.date.timeIntervalSince(fix.timestamp) < 30 {
                                Text("GPS ±\(Int(fix.horizontalAccuracy)) m").foregroundStyle(WanderTheme.success)
                            } else { Text("Warte auf GPS …") }
                            if let group = live.audience { Button("Teilen beenden · \(group.name)") { live.stop() } }
                            else { Button("Live teilen") { model.sheet = .group } }
                        }.font(.caption2).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Button(recorder.isRecording ? "Pause" : "Weiter",
                       systemImage: recorder.isRecording ? "pause.fill" : "play.fill") {
                    if recorder.isRecording { recorder.pause() } else { recorder.resume() }
                }.frame(width: 44, height: 44).background(WanderTheme.control, in: Circle())
                Button(navigation ? "Live-Navigation beenden" : "Aufzeichnung beenden", systemImage: "stop.fill") { stop = true }
                    .foregroundStyle(WanderTheme.error).frame(width: 44, height: 44)
                    .background(WanderTheme.control, in: Circle())
                    .confirmationDialog(navigation ? "Live-Navigation beenden?" : "Aufzeichnung beenden?",
                                        isPresented: $stop, titleVisibility: .visible) {
                        Button("Beenden") { recorder.finish(navigation: navigation) }
                    } message: { Text("Die Live-Freigabe endet. Danach kannst du die GPX zuordnen, unzugeordnet speichern oder verwerfen.") }
            }.labelStyle(.iconOnly)
        }.disabled(recorder.closing).padding(.horizontal, 12).padding(.vertical, 6).wanderPanel()
    }

}
