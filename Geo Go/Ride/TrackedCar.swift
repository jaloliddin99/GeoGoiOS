import MapboxMaps
import UIKit

/// The driver's car on the map. It glides from each position to the next and turns the short way round.
final class TrackedCar: NSObject {
    private weak var mapView: MapView?
    private var place: CLLocationCoordinate2D?
    private var heading = 0.0
    private var isLive = true
    private var glide: CarGlide?
    private var startedAt: CFTimeInterval = 0
    private var movedAt: CFTimeInterval = 0
    private var frames: CADisplayLink?

    private static let source = "tracked-car-source"
    private static let layer = "tracked-car-layer"
    private static let image = "tracked-car-image"

    init(mapView: MapView) {
        self.mapView = mapView
    }

    /// Takes the car to `position`. One that is not live is the last place the car was seen: it is shown faded.
    func move(to position: DriverPosition) {
        let now = CACurrentMediaTime()
        let glide = CarGlide(
            from: place ?? position.coordinate,
            to: position.coordinate,
            startHeading: heading,
            newHeading: position.heading,
            sinceLast: now - movedAt
        )
        let isFirst = place == nil
        movedAt = now
        startedAt = now
        isLive = position.isLive
        self.glide = glide

        if isFirst || glide.duration == 0 {
            finish(glide)
        } else if frames == nil {
            let frames = CADisplayLink(target: self, selector: #selector(step))
            frames.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            frames.add(to: .main, forMode: .common)
            self.frames = frames
        }
    }

    /// Puts the car above a route line or marker drawn after it.
    func showInFront() {
        guard place != nil, let map = mapView?.mapboxMap, map.layerExists(withId: Self.layer) else { return }
        try? map.moveLayer(withId: Self.layer, to: .default)
    }

    func remove() {
        stopFrames()
        place = nil
        guard let map = mapView?.mapboxMap else { return }
        if map.layerExists(withId: Self.layer) { try? map.removeLayer(withId: Self.layer) }
        if map.sourceExists(withId: Self.source) { try? map.removeSource(withId: Self.source) }
    }

    @objc private func step() {
        guard let glide else { return stopFrames() }
        let share = (CACurrentMediaTime() - startedAt) / glide.duration
        if share >= 1 {
            finish(glide)
        } else {
            draw(at: glide.place(at: share), heading: glide.heading(at: share))
        }
    }

    private func finish(_ glide: CarGlide) {
        stopFrames()
        draw(at: glide.to, heading: glide.heading(at: 1))
    }

    private func stopFrames() {
        frames?.invalidate()
        frames = nil
        glide = nil
    }

    private func draw(at place: CLLocationCoordinate2D, heading: Double) {
        self.place = place
        self.heading = heading
        guard let map = mapView?.mapboxMap else { return }

        var car = Feature(geometry: .point(Point(place)))
        car.properties = ["bearing": .number(heading), "opacity": .number(isLive ? 1 : 0.5)]

        if map.sourceExists(withId: Self.source) {
            map.updateGeoJSONSource(withId: Self.source, geoJSON: .feature(car))
        } else {
            var source = GeoJSONSource(id: Self.source)
            source.data = .feature(car)
            try? map.addSource(source)
        }
        guard !map.layerExists(withId: Self.layer), let picture = UIImage(named: "car_from_above") else { return }
        try? map.addImage(picture, id: Self.image)
        var layer = SymbolLayer(id: Self.layer, source: Self.source)
        layer.iconImage = .constant(.name(Self.image))
        layer.iconSize = .constant(0.08)
        layer.iconAllowOverlap = .constant(true)
        layer.iconIgnorePlacement = .constant(true)
        layer.iconRotationAlignment = .constant(.map)
        layer.iconRotate = .expression(Exp(.get) { "bearing" })
        layer.iconOpacity = .expression(Exp(.get) { "opacity" })
        try? map.addLayer(layer)
    }
}
