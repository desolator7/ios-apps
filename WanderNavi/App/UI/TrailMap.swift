import MapKit
import SwiftUI

struct TrailMap: UIViewRepresentable {
    let tour: Tour?
    let recording: Recording?
    let tiles: MKTileOverlay?
    let centerRequest: Int
    var archived = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
        map.showsScale = true
        map.setRegion(MKCoordinateRegion(center: .init(latitude: 51.2, longitude: 10.4),
                                        latitudinalMeters: 770000, longitudinalMeters: 520000), animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let state = context.coordinator
        if state.tiles !== tiles {
            if let old = state.tiles { map.removeOverlay(old) }
            state.tiles = tiles
            if let tiles { map.insertOverlay(tiles, at: 0, level: .aboveLabels) }
        }
        let routeID = tour.map { "\($0.id)-\($0.revision)-\($0.isDetail)" }
        if state.routeID != routeID {
            state.routeID = routeID
            if let old = state.route { map.removeOverlay(old) }
            if let outline = state.routeOutline { map.removeOverlay(outline) }
            map.removeAnnotations(state.pins)
            state.route = nil
            state.routeOutline = nil
            state.pins = []
            if let tour {
                let paths = tour.lines.map { $0.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) } }
                state.route = state.draw(paths, on: map, planned: true)
                state.pins = tour.waypoints.filter { $0.role != "shape" && !$0.name.isEmpty }.map { stop in
                    let pin = MKPointAnnotation()
                    pin.coordinate = .init(latitude: stop.latitude, longitude: stop.longitude)
                    pin.title = stop.name
                    return pin
                }
                map.addAnnotations(state.pins)
                state.overview(map)
            }
        }
        if recording?.id != state.recordingID || state.count != recording?.pointCount {
            if let old = state.estimate { map.removeOverlay(old); state.estimate = nil }
            if let old = state.track { map.removeOverlay(old) }
            let newTrack = recording?.id != state.recordingID
            state.recordingID = recording?.id
            state.count = recording?.pointCount
            state.track = nil
            if let recording {
                if newTrack { state.follow = !archived }
                let lines = recording.segments.map { $0.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) } }
                let estimates = recording.gaps.map { $0.line.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) } }
                state.estimate = state.draw(estimates, on: map, estimated: true)
                state.track = state.draw(lines, on: map)
                if let last = lines.last?.last {
                    state.dot.coordinate = last
                    if !state.hasDot { map.addAnnotation(state.dot) }
                    if archived { state.overview(map) }
                    else if state.follow { state.center(map, zoom: !state.hasDot) }
                    state.hasDot = true
                }
            } else {
                map.removeAnnotation(state.dot)
                state.hasDot = false
            }
        }
        if state.centerRequest != centerRequest {
            state.centerRequest = centerRequest
            if state.hasDot {
                state.follow = true
                state.center(map, zoom: true)
            } else { state.overview(map) }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var routeID: String?
        var recordingID: UUID?
        var count: Int?
        var tiles: MKTileOverlay?
        var route: MKMultiPolyline?
        var routeOutline: MKMultiPolyline?
        var track: MKMultiPolyline?
        var estimate: MKMultiPolyline?
        var pins = [MKPointAnnotation]()
        let dot = MKPointAnnotation()
        var hasDot = false
        var centerRequest = 0
        var follow = true

        func draw(_ paths: [[CLLocationCoordinate2D]], on map: MKMapView, planned: Bool = false, estimated: Bool = false) -> MKMultiPolyline? {
            let lines = paths.filter { $0.count > 1 }.map { MKPolyline(coordinates: $0, count: $0.count) }
            guard !lines.isEmpty else { return nil }
            let group = MKMultiPolyline(lines)
            group.title = planned ? "Route" : (estimated ? "Estimate" : "GPX")
            if planned {
                let outline = MKMultiPolyline(lines)
                routeOutline = outline
                // Keep the recording visible when switching routes mid-hike.
                if let track {
                    map.insertOverlay(outline, below: track)
                    map.insertOverlay(group, below: track)
                } else {
                    map.addOverlays([outline, group], level: .aboveLabels)
                }
            } else {
                map.addOverlay(group, level: .aboveLabels)
            }
            return group
        }

        func center(_ map: MKMapView, zoom: Bool) {
            if zoom {
                map.setRegion(.init(center: dot.coordinate, latitudinalMeters: 950, longitudinalMeters: 950), animated: false)
            } else { map.setCenter(dot.coordinate, animated: true) }
        }

        func overview(_ map: MKMapView) {
            guard var box = (route ?? track ?? estimate)?.boundingMapRect else {
                if CLLocationCoordinate2DIsValid(dot.coordinate), recordingID != nil { center(map, zoom: true) }
                return
            }
            if let estimate { box = box.union(estimate.boundingMapRect) }
            map.setVisibleMapRect(box.insetBy(dx: -200, dy: -200),
                                  edgePadding: .init(top: 60, left: 36, bottom: 60, right: 36), animated: false)
        }

        func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) {
            if map.subviews.contains(where: { view in
                view.gestureRecognizers?.contains(where: { $0.state == .began || $0.state == .changed }) == true
            }) { follow = false }
        }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation === dot else {
                guard annotation is MKPointAnnotation else { return nil }
                let pin = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
                pin.markerTintColor = UIColor(WanderTheme.waypoint)
                pin.glyphTintColor = UIColor(WanderTheme.paper)
                pin.canShowCallout = true
                return pin
            }
            let marker = MKAnnotationView(annotation: dot, reuseIdentifier: nil)
            marker.image = UIImage(systemName: "location.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28))?
                .withTintColor(UIColor(WanderTheme.position), renderingMode: .alwaysOriginal)
            marker.backgroundColor = UIColor(WanderTheme.paper)
            marker.layer.cornerRadius = marker.bounds.width / 2
            marker.displayPriority = .required
            return marker
        }

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tile) }
            guard let lines = overlay as? MKMultiPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKMultiPolylineRenderer(multiPolyline: lines)
            if lines === routeOutline {
                renderer.strokeColor = UIColor(WanderTheme.routeOutline)
                renderer.lineWidth = 8
            } else if lines.title == "Route" {
                renderer.strokeColor = UIColor(WanderTheme.gold)
                renderer.lineWidth = 5
            } else {
                renderer.strokeColor = UIColor(lines.title == "Estimate" ? WanderTheme.warning : WanderTheme.track)
                renderer.lineWidth = 4
                renderer.lineDashPattern = [8, 8]
            }
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
    }
}
