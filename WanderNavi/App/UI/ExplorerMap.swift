import MapKit
import MapLibre
import SwiftUI

enum MapPick {
    case tour(Int), place(Int), location(MapLocation), photos([String]), waypoint(Int)
}

struct ExplorerMap: UIViewRepresentable {
    let base: MapBase
    let tiles: MKTileOverlay?
    let window: MapWindow
    let move: Int
    let content: MapContentState
    let changed: (MapWindow, Bool) -> Void
    let picked: (MapPick) -> Void
    let failed: () -> Void
    @Environment(\.colorScheme) var appearance

    func makeUIView(context: Context) -> MapSurface { MapSurface() }
    func updateUIView(_ view: MapSurface, context: Context) { view.apply(self) }
}

/// Both engines show north-up Mercator maps. Only the active engine owns a map view.
final class MapSurface: UIView, MLNMapViewDelegate, UIGestureRecognizerDelegate {
    // Separate delegates because MapKit and MapLibre share Objective-C selectors.
    @MainActor private final class AppleDelegate: NSObject, MKMapViewDelegate {
        weak var owner: MapSurface?

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { owner?.redraw() }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            owner?.redraw()
            owner?.report()
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            return MKOverlayRenderer(overlay: overlay)
        }
    }

    private let appleDelegate = AppleDelegate()
    private var apple: MKMapView?
    private var free: MLNMapView?
    private let ink = MapInk()
    private let marker = UserMarker(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
    private var state: ExplorerMap?
    private var applied = -1
    private var lastSize: CGSize = .zero
    private var gesture = false
    private var pending: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(WanderTheme.background)
        ink.isOpaque = false
        ink.isUserInteractionEnabled = false
        ink.backgroundColor = .clear
        ink.contentMode = .redraw
        addSubview(ink)
        addSubview(marker)
        let tap = UITapGestureRecognizer(target: self, action: #selector(selectItem(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)
        let pin = UILongPressGestureRecognizer(target: self, action: #selector(dropPin(_:)))
        pin.delegate = self
        pin.cancelsTouchesInView = false
        addGestureRecognizer(pin)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = self
        addGestureRecognizer(pan)
    }
    required init?(coder: NSCoder) { nil }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { gesture = true; report() }
    }

    @objc private func dropPin(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let state else { return }
        let p = recognizer.location(in: ink)
        let view = ink.windowState
        let lat = MapWindow.latitude(MapWindow.y(view.latitude) + (p.y - bounds.midY) / view.world)
        let lon = (view.longitude + (p.x - bounds.midX) * 360 / view.world).remainder(dividingBy: 360)
        state.picked(.location(MapLocation(name: "Markierter Punkt", lat: lat, lon: lon)))
    }

    @objc private func selectItem(_ recognizer: UITapGestureRecognizer) {
        guard let state else { return }
        let p = recognizer.location(in: ink)
        if let item = ink.hit(p) { state.picked(item) }
    }

    func apply(_ value: ExplorerMap) {
        let old = state
        state = value
        ink.data = value.content
        marker.update(location: value.content.position, enabled: value.content.compass)
        placeMarker()
        if value.base == .open {
            if let apple {
                apple.delegate = nil
                apple.removeFromSuperview()
                self.apple = nil
            }
            let url = URL(string: "https://tiles.openfreemap.org/styles/" + (value.appearance == .dark ? "dark" : "liberty"))!
            if free == nil {
                let map = MLNMapView(frame: bounds, styleURL: url)
                free = map
                map.automaticallyAdjustsContentInset = false
                map.isRotateEnabled = false
                map.isPitchEnabled = false
                map.attributionButton.tintColor = UIColor(WanderTheme.text)
                map.attributionButton.backgroundColor = UIColor(WanderTheme.bar)
                map.attributionButton.layer.cornerRadius = 6
                map.delegate = self
                insertSubview(map, belowSubview: ink)
                applied = -1
            } else if old?.appearance != value.appearance { free?.styleURL = url }
        } else {
            if let free {
                free.delegate = nil
                free.removeFromSuperview()
                self.free = nil
            }
            if apple == nil {
                let map = MKMapView(frame: bounds)
                apple = map
                map.isPitchEnabled = false
                map.isRotateEnabled = false
                map.showsScale = true
                appleDelegate.owner = self
                map.delegate = appleDelegate
                insertSubview(map, belowSubview: ink)
                applied = -1
            }
            if let apple, old?.base != value.base || applied < 0 {
                switch value.base {
                case .satellite: apple.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
                case .hybrid:
                    let configuration = MKHybridMapConfiguration(elevationStyle: .flat)
                    configuration.pointOfInterestFilter = .excludingAll
                    apple.preferredConfiguration = configuration
                default:
                    let configuration = MKStandardMapConfiguration(elevationStyle: .flat)
                    configuration.pointOfInterestFilter = .excludingAll
                    apple.preferredConfiguration = configuration
                }
            }
            if let apple, old?.tiles !== value.tiles || old?.base != value.base {
                apple.removeOverlays(apple.overlays)
                if value.base == .topo, let tiles = value.tiles { apple.addOverlay(tiles, level: .aboveLabels) }
            }
        }
        if applied != value.move { setNeedsLayout() }
        ink.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        marker.orient()
        guard let state, bounds.width > 0, bounds.height > 0 else { return }
        let window = lastSize != .zero && applied == state.move ? ink.windowState : state.window
        guard lastSize != bounds.size || applied != state.move else { return }
        lastSize = bounds.size
        applied = state.move
        free?.frame = bounds
        apple?.frame = bounds
        ink.frame = bounds
        if let apple {
            let center = MKMapPoint(CLLocationCoordinate2D(latitude: window.latitude, longitude: window.longitude))
            let scale = MKMapRect.world.size.width / window.world
            let w = bounds.width * scale, h = bounds.height * scale
            apple.setVisibleMapRect(MKMapRect(x: center.x - w/2, y: center.y - h/2, width: w, height: h), animated: false)
        } else if let free {
            free.setCenter(CLLocationCoordinate2D(latitude: window.latitude, longitude: window.longitude),
                           zoomLevel: window.zoom, animated: false)
        }
        redraw()
        report()
    }

    private func redraw() {
        guard bounds.width > 0, applied >= 0 else { return }
        var view = MapWindow()
        view.width = bounds.width
        view.height = bounds.height
        if let apple {
            let rect = apple.visibleMapRect
            guard rect.width > 0 else { return }
            let center = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
            view.longitude = center.longitude
            view.latitude = center.latitude
            view.zoom = log2(bounds.width * MKMapRect.world.size.width / (rect.width * 512))
        } else if let free {
            view.latitude = free.centerCoordinate.latitude
            view.longitude = free.centerCoordinate.longitude
            view.zoom = free.zoomLevel
        } else { return }
        guard view.zoom.isFinite, view.latitude.isFinite, view.longitude.isFinite else { return }
        ink.windowState = view
        placeMarker()
        ink.setNeedsDisplay()
    }

    private func placeMarker() {
        guard let coordinate = state?.content.position?.coordinate else { return }
        let view = ink.windowState
        let dx = (coordinate.longitude - view.longitude).remainder(dividingBy: 360) / 360
        let dy = MapWindow.y(coordinate.latitude) - MapWindow.y(view.latitude)
        marker.center = CGPoint(x: bounds.midX + dx * view.world, y: bounds.midY + dy * view.world)
    }

    // Coalesce delegate callbacks, especially while dragging the results drawer.
    private func report() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.window != nil, self.applied == self.state?.move else { return }
            self.redraw()
            self.state?.changed(self.ink.windowState, self.gesture)
            self.gesture = false
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075, execute: work)
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        if state?.appearance == .dark { styleDarkMap(style) }
        // OpenMapTiles uses name:de and name_de. Keep road shields and numbers intact.
        for case let layer as MLNSymbolStyleLayer in style.layers {
            let field = layer.text.mgl_jsonExpressionObject
            let expression = String(describing: field)
            guard expression.contains("name_en") || expression.contains("name:en") else { continue }
            let localized: [Any] = ["coalesce", ["get", "name:de"], ["get", "name_de"], ["get", "name"], field]
            layer.text = NSExpression(mglJSONObject: localized)
        }
    }

    private func styleDarkMap(_ style: MLNStyle) {
        func color(_ rgb: UInt32) -> NSExpression { NSExpression(forConstantValue: WanderTheme.rgb(rgb)) }
        let lines: [String: UInt32] = [
            "waterway": 0x4086ac, "highway_path": 0xc5c2a8, "highway_minor": 0x687e8b,
            "highway_major_inner": 0x98a6ac, "highway_major_subtle": 0x70818c,
            "highway_motorway_inner": 0xb59977, "highway_motorway_subtle": 0x897662,
            "railway": 0x7e8290, "railway_minor": 0x7e8290, "railway_transit": 0x7e8290
        ]
        for layer in style.layers {
            if let background = layer as? MLNBackgroundStyleLayer {
                background.backgroundColor = color(0x111c25)
            } else if let fill = layer as? MLNFillStyleLayer {
                switch layer.identifier {
                case "building":
                    fill.fillColor = color(0x4b6071)
                    fill.fillOutlineColor = color(0x8195a3)
                case "water": fill.fillColor = color(0x164766)
                case "landuse_park": fill.fillColor = color(0x294b3b)
                default: break
                }
            } else if let line = layer as? MLNLineStyleLayer, let rgb = lines[layer.identifier] {
                line.lineColor = color(rgb)
            } else if let label = layer as? MLNSymbolStyleLayer {
                label.textColor = color(layer.identifier == "water_name" ? 0x9bd8f6 : 0xdce6eb)
                label.textHaloColor = color(0x101921)
                label.textHaloWidth = NSExpression(forConstantValue: 1.3)
            }
        }
        guard let source = style.source(withIdentifier: "openmaptiles") else { return }
        // A sprite pattern overrides the fill color. Tint the forest underneath it.
        if let wood = style.layer(withIdentifier: "landcover_wood"), style.layer(withIdentifier: "forest-fill") == nil {
            let forest = MLNFillStyleLayer(identifier: "forest-fill", source: source)
            forest.sourceLayerIdentifier = "landcover"
            forest.predicate = NSPredicate(format: "%K == %@", "class", "wood")
            forest.minimumZoomLevel = wood.minimumZoomLevel
            forest.fillColor = color(0x1a4037)
            style.insertLayer(forest, below: wood)
        }
        guard !style.layers.contains(where: { ($0 as? MLNSymbolStyleLayer)?.sourceLayerIdentifier == "housenumber" }) else { return }
        let numbers = MLNSymbolStyleLayer(identifier: "house-numbers", source: source)
        numbers.sourceLayerIdentifier = "housenumber"
        numbers.minimumZoomLevel = 17
        numbers.text = NSExpression(forKeyPath: "housenumber")
        numbers.textFontNames = NSExpression(forConstantValue: ["Noto Sans Regular"])
        numbers.textFontSize = NSExpression(forConstantValue: 11)
        numbers.textColor = color(0xdce6eb)
        numbers.textHaloColor = color(0x101921)
        numbers.textHaloWidth = NSExpression(forConstantValue: 1)
        style.addLayer(numbers)
    }

    func mapViewRegionIsChanging(_ mapView: MLNMapView) { redraw() }
    func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) { redraw(); report() }
    func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.free === mapView else { return }
            self.state?.failed()
        }
    }
}

struct MapContentState {
    var settings: ExplorerSettings
    var tours: [Tour]
    var places: [MapPlace]
    var nearby: [MapLocation]
    var photos: [PhotoInfo]
    var people: [GroupPosition]
    var active: Tour?
    var recording: Recording?
    var position: CLLocation?
    var compass: Bool
    var deviation: Course.Match?
    var pin: MapLocation?
}

/// Draw overlays in screen space to keep widths, hit areas, and ordering identical between engines.
private final class MapInk: UIView {
    var data: MapContentState? {
        didSet { markers = data?.active?.waypointMarkers ?? [] }
    }
    private var markers: [WaypointMarker] = []
    var windowState = MapWindow()
    private var targets: [(CGPoint, MapPick, CGFloat)] = []
    private var paths: [(CGPath, Int)] = []
    private var icons = [String: UIImage]()
    private var origin = CGPoint.zero
    private var scale = 1.0

    private func project(_ lat: Double, _ lon: Double) -> CGPoint {
        CGPoint(x: origin.x + (lon - windowState.longitude).remainder(dividingBy: 360) / 360 * scale,
                y: origin.y + MapWindow.y(lat) * scale)
    }

    func hit(_ p: CGPoint) -> MapPick? {
        for (center, target, radius) in targets.reversed() where hypot(center.x - p.x, center.y - p.y) <= radius { return target }
        for (line, id) in paths.reversed() {
            if line.copy(strokingWithWidth: 22, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p) { return .tour(id) }
        }
        return nil
    }

    private func badge(_ center: CGPoint, _ symbol: String, _ color: UIColor, label: String? = nil,
                       item: MapPick? = nil, size: CGFloat = 26, done: Bool = false) {
        guard bounds.insetBy(dx: -20, dy: -20).contains(center) else { return }
        let r = size / 2
        let circle = UIBezierPath(ovalIn: CGRect(x: center.x-r, y: center.y-r, width: size, height: size))
        color.setFill()
        circle.fill()
        UIColor.white.setStroke()
        circle.lineWidth = 1.6
        circle.stroke()
        if icons[symbol] == nil {
            icons[symbol] = UIImage(systemName: symbol)?.withTintColor(.white, renderingMode: .alwaysOriginal)
        }
        if let icon = icons[symbol] {
            let factor = r * 1.14 / max(icon.size.width, icon.size.height)
            let w = icon.size.width * factor, h = icon.size.height * factor
            icon.draw(in: CGRect(x: center.x-w/2, y: center.y-h/2, width: w, height: h))
        }
        if let item { targets.append((center,item,21)) }
        if done { badge(CGPoint(x: center.x+r*0.8, y: center.y-r*0.8), "checkmark", UIColor(WanderTheme.check), size: size * 0.62) }
        if let label, !label.isEmpty { caption(label, at: CGPoint(x: center.x, y: center.y+r+2)) }
    }

    private func waypoint(_ marker: WaypointMarker, tour: Int, showName: Bool) {
        let center = project(marker.point.latitude, marker.point.longitude)
        guard bounds.insetBy(dx: -22, dy: -22).contains(center) else { return }
        func disk(_ radius: CGFloat, _ color: UIColor) {
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius,
                                        width: radius * 2, height: radius * 2)).fill()
        }
        disk(16, .white)
        if !marker.endpoint { disk(14.5, UIColor(WanderTheme.night)) }
        disk(marker.endpoint ? 14 : 12.5, marker.endpoint ? WanderTheme.rgb(0x123d4c) : UIColor(WanderTheme.gold))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: marker.symbol.count >= 3 ? 11 : 14),
            .foregroundColor: marker.endpoint ? UIColor.white : UIColor(WanderTheme.night)
        ]
        let symbol = marker.symbol as NSString
        let size = symbol.size(withAttributes: attributes)
        symbol.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
        let target = marker.stop.map { MapPick.waypoint($0.id) } ?? .tour(tour)
        targets.append((center, target, 22))
        if marker.stop?.role == "note" {
            let info = CGPoint(x: center.x + 12, y: center.y - 12)
            badge(info, "info", UIColor(WanderTheme.check), size: 16)
            targets.append((info, target, 8))
        }
        if showName { caption(marker.title, at: CGPoint(x: center.x, y: center.y + 19)) }
    }

    private func caption(_ title: String, at point: CGPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: UIColor(WanderTheme.paper)
        ]
        let text = String(title.prefix(28)) as NSString
        let size = text.size(withAttributes: attributes)
        let rect = CGRect(x: point.x - size.width/2, y: point.y, width: size.width, height: size.height)
        UIColor(WanderTheme.night).withAlphaComponent(0.88).setFill()
        UIBezierPath(roundedRect: rect.insetBy(dx: -4, dy: -2), cornerRadius: 4).fill()
        text.draw(in: rect, withAttributes: attributes)
    }

    private func stroke(_ path: UIBezierPath, _ color: UIColor, width: CGFloat, dashed: Bool = false) {
        color.setStroke()
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        if dashed { path.setLineDash([9, 10], count: 2, phase: 0) }
        path.stroke()
    }

    override func draw(_ rect: CGRect) {
        targets.removeAll(keepingCapacity: true)
        paths.removeAll(keepingCapacity: true)
        guard let data else { return }
        let settings = data.settings
        let zoom = Int(windowState.zoom.rounded(.down))
        scale = windowState.world
        origin = CGPoint(x: bounds.midX, y: bounds.midY - MapWindow.y(windowState.latitude) * scale)
        if settings.tours && zoom >= settings.tourZoom {
            for tour in data.tours where tour.id != data.active?.id && windowState.contains(tour) {
                let path = UIBezierPath()
                var anchor: CGPoint?
                for line in tour.overview {
                    for (i,p) in line.enumerated() {
                        let point = project(p.latitude, p.longitude)
                        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        if anchor == nil && bounds.contains(point) { anchor = point }
                    }
                }
                let color = tour.completed > 0 ? UIColor(WanderTheme.mapStart) : UIColor(WanderTheme.overview)
                stroke(path, color.withAlphaComponent(0.82), width: 3.5)
                paths.append((path.cgPath, tour.id))
                if let anchor, zoom >= settings.tourNames { caption(tour.name, at: anchor) }
            }
        }
        if settings.route, let active = data.active {
            for (index,line) in active.lines.enumerated() {
                let path = UIBezierPath()
                for (i,p) in line.enumerated() {
                    let point = project(p.latitude, p.longitude)
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                let dash = active.isStraight(index)
                stroke(path, UIColor(WanderTheme.routeOutline), width: 7, dashed: dash)
                stroke(path, UIColor(WanderTheme.gold), width: 4, dashed: dash)
                paths.append((path.cgPath, active.id))
            }
        }
        if settings.track, let track = data.recording {
            let path = UIBezierPath()
            for gap in track.gaps {
                let estimate = UIBezierPath()
                for (i,p) in gap.line.enumerated() {
                    let point = project(p.latitude, p.longitude)
                    if i == 0 { estimate.move(to: point) } else { estimate.addLine(to: point) }
                }
                stroke(estimate, UIColor(WanderTheme.warning), width: 4, dashed: true)
            }
            for line in track.segments {
                for (i,p) in line.enumerated() {
                    let point = project(p.latitude, p.longitude)
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            stroke(path, UIColor(WanderTheme.track), width: 4, dashed: true)
        }
        let markerScale = 0.5 + 0.5 * min(1, max(0, (windowState.zoom - 6) / 8))
        if zoom >= settings.osmZoom {
            for p in data.nearby {
                let layer = PlaceLayer.layers.first { $0.id == p.category }
                badge(project(p.lat,p.lon), layer?.symbol ?? "mappin", UIColor(WanderTheme.osm),
                      label: zoom >= settings.osmNames ? p.name : nil, item: .location(p), size: 26 * markerScale)
            }
        }
        if settings.places && zoom >= settings.placeZoom {
            for p in data.places {
                let color = UIColor(p.collected == true ? WanderTheme.collected : WanderTheme.place)
                badge(project(p.lat,p.lon), p.symbol, color, label: zoom >= settings.placeNames ? p.name : nil,
                      item: .place(p.id), size: 26 * markerScale, done: p.collected == true)
            }
        }
        if settings.route, let tour = data.active {
            for marker in markers { waypoint(marker, tour: tour.id, showName: zoom >= 14) }
        }
        if settings.photos {
            var markers = PhotoMarkers(bounds: bounds)
            for photo in data.photos {
                guard let p = photo.position else { continue }
                markers.add(photo.url, at: project(p.lat, p.lon))
            }
            for (point,images) in markers.groups {
                badge(point, "camera.fill", UIColor(WanderTheme.night), label: images.count > 1 ? "\(images.count) Fotos" : nil,
                      item: .photos(images), size: 31)
            }
        }
        for person in data.people {
            badge(project(person.lat, person.lon), "person.fill", UIColor(WanderTheme.position), label: person.name)
        }
        if let pin = data.pin { badge(project(pin.lat, pin.lon), "mappin", UIColor(WanderTheme.mapGoal), item: .location(pin)) }
        if settings.route, let gap = data.deviation, let position = data.position?.coordinate {
            let from = project(position.latitude, position.longitude)
            let to = project(gap.nearest.latitude, gap.nearest.longitude)
            let line = UIBezierPath()
            line.move(to: from)
            line.addLine(to: to)
            stroke(line, .white, width: 6, dashed: true)
            stroke(line, UIColor(WanderTheme.mapGoal), width: 3.5, dashed: true)
            let target = UIBezierPath(ovalIn: CGRect(x: to.x - 5, y: to.y - 5, width: 10, height: 10))
            UIColor(WanderTheme.mapGoal).setFill()
            target.fill()
            stroke(target, .white, width: 2)
        }
    }
}

/// The heading belongs to the on-screen marker only. Rotating it neither redraws
/// the trail geometry nor publishes sensor readings to the recorder or group.
private final class UserMarker: UIView, @preconcurrency CLLocationManagerDelegate {
    private let sensor = CLLocationManager()
    private let pointer = CAShapeLayer()
    private var fix: CLLocation?
    private var enabled = false
    private var listening = false
    private var angle: Double?
    private var hasCompassReading = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Mein Standort"
        isHidden = true
        let tint = UIColor(WanderTheme.position)
        let halo = UIView(frame: bounds.insetBy(dx: 6, dy: 6))
        halo.layer.cornerRadius = 19
        halo.backgroundColor = tint.withAlphaComponent(0.23)
        addSubview(halo)
        let dot = UIView(frame: bounds.insetBy(dx: 15, dy: 15))
        dot.layer.cornerRadius = 10
        dot.layer.borderColor = UIColor.white.cgColor
        dot.layer.borderWidth = 3
        dot.backgroundColor = tint
        addSubview(dot)
        let triangle = UIBezierPath()
        triangle.move(to: CGPoint(x: 25, y: 0))
        triangle.addLine(to: CGPoint(x: 17, y: 14))
        triangle.addLine(to: CGPoint(x: 33, y: 14))
        triangle.close()
        pointer.frame = bounds
        pointer.path = triangle.cgPath
        pointer.fillColor = tint.cgColor
        pointer.strokeColor = UIColor.white.cgColor
        pointer.lineWidth = 1.5
        pointer.lineJoin = .round
        pointer.isHidden = true
        layer.addSublayer(pointer)
        sensor.headingFilter = 2
        sensor.delegate = self
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        configure()
    }

    func update(location: CLLocation?, enabled: Bool) {
        let changed = self.enabled != enabled || location?.timestamp != fix?.timestamp
        self.enabled = enabled
        fix = location
        isHidden = location == nil
        if changed { configure() }
    }

    func orient() {
        guard let scene = window?.windowScene else { return }
        let interface: UIInterfaceOrientation
        if #available(iOS 26, *) { interface = scene.effectiveGeometry.interfaceOrientation }
        else { interface = scene.interfaceOrientation }
        let direction: CLDeviceOrientation
        switch interface {
        case .landscapeLeft: direction = .landscapeRight
        case .landscapeRight: direction = .landscapeLeft
        case .portraitUpsideDown: direction = .portraitUpsideDown
        default: direction = .portrait
        }
        if sensor.headingOrientation != direction {
            sensor.headingOrientation = direction
            hasCompassReading = false
            rotate(nil)
        }
    }

    private func configure() {
        let allowed = sensor.authorizationStatus == .authorizedAlways || sensor.authorizationStatus == .authorizedWhenInUse
        guard enabled, window != nil, fix != nil, allowed else {
            if listening { sensor.stopUpdatingHeading() }
            listening = false
            hasCompassReading = false
            rotate(nil)
            return
        }
        orient()
        if !listening && CLLocationManager.headingAvailable() {
            sensor.startUpdatingHeading()
            listening = true
        }
        if !hasCompassReading { useCourse() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { configure() }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        guard listening, abs(heading.timestamp.timeIntervalSinceNow) < 10 else { return }
        let value = Compass.direction(previous: angle, trueHeading: heading.trueHeading,
                                      magneticHeading: heading.magneticHeading, headingAccuracy: heading.headingAccuracy)
        hasCompassReading = value != nil
        if let value { rotate(value) } else { useCourse() }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard listening else { return }
        hasCompassReading = false
        useCourse()
    }

    private func useCourse() {
        guard let fix, Course.acceptsFix(accuracy: fix.horizontalAccuracy, age: fix.timestamp.timeIntervalSinceNow) else {
            rotate(nil)
            return
        }
        rotate(Compass.direction(previous: angle, course: fix.course, speed: fix.speed))
    }

    private func rotate(_ degrees: Double?) {
        angle = degrees
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointer.isHidden = degrees == nil
        if let degrees {
            pointer.setAffineTransform(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            let bearing = (Int(degrees.rounded()) % 360 + 360) % 360
            accessibilityValue = (hasCompassReading ? "Blickrichtung " : "Bewegungsrichtung ") + "\(bearing)°"
        } else { accessibilityValue = nil }
        CATransaction.commit()
    }
}
