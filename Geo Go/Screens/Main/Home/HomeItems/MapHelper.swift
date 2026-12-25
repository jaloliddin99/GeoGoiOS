//
//  MapHelper.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 17/12/24.
//

import SwiftUI
import Combine
@_spi(Experimental) import MapboxMaps
import Turf
import CoreLocation


func drawRoute(_ mapView: MapView, _ lineCoordinates: [CLLocationCoordinate2D]) {
    let sourceId = "line-source"
    let lineFeature = Feature(geometry: .lineString(LineString(lineCoordinates)))
    if mapView.mapboxMap.sourceExists(withId: sourceId) {
        do {
            if let _ = try? mapView.mapboxMap.source(withId: sourceId) as? GeoJSONSource {
                mapView.mapboxMap.updateGeoJSONSource(withId: sourceId, geoJSON: .feature(lineFeature))
            } else {
                try? mapView.mapboxMap.removeLayer(withId: "line-layer")
                try? mapView.mapboxMap.removeSource(withId: sourceId)
                createNewRouteSource(mapView, sourceId, lineFeature)
            }
        }
    } else {
        createNewRouteSource(mapView, sourceId, lineFeature)
    }
}

private func createNewRouteSource(_ mapView: MapView, _ sourceId: String, _ lineFeature: Feature) {
    var lineSource = GeoJSONSource(id: sourceId)
    lineSource.data = .feature(lineFeature)
    lineSource.lineMetrics = true
    
    var lineLayer = LineLayer(id: "line-layer", source: sourceId)
    lineLayer.lineColor = .constant(StyleColor(.main))

    
    let lowZoomWidth = 6
    let highZoomWidth = 6
    lineLayer.lineWidth = .expression(
        Exp(.interpolate) {
            Exp(.linear)
            Exp(.zoom)
            14
            lowZoomWidth
            18
            highZoomWidth
        }
    )
    lineLayer.lineCap = .constant(.round)
    lineLayer.lineJoin = .constant(.round)
    
    let layer = (DataHolder.status == 1 || DataHolder.status == 5) ? Constants.DEST_ICON_LAYER_ID : Constants.CLIENT_ICON_LAYER_ID
    
    do {
        try mapView.mapboxMap.addSource(lineSource)
        // Without that marker on the map the line is still wanted.
        let isMarked = mapView.mapboxMap.layerExists(withId: layer)
        try mapView.mapboxMap.addLayer(lineLayer, layerPosition: isMarked ? .below(layer) : nil)
    } catch {
        print("Error adding source or layer: \(error)")
    }
}

/// Shows all of `coordinates` in the part of the map that is above the panel, which covers `covered` of it.
func setCameraBounds(
    _ mapView: MapView,
    _ coordinates: [MyPoint],
    covered: CGFloat
) {
    guard !coordinates.isEmpty,
          let camera = try? mapView.mapboxMap.camera(
            for: coordinates.map { $0.toCLL() },
            // The map may still be moved up for the pin, and that would count twice.
            camera: CameraOptions(padding: .zero),
            coordinatesPadding: UIEdgeInsets(top: 100, left: 50, bottom: covered + 80, right: 50),
            maxZoom: 17,
            offset: nil
          ) else { return }
    var whole = camera
    whole.padding = .zero
    mapView.camera.fly(to: whole, duration: 0.5)
}

/// Marks the pickup of an order that has a destination, with how soon a car can be there.
func addViewAnnotation(coordinate: CLLocationCoordinate2D, mapView: MapView) {
    // The map is only ever drawn on from the main thread.
    MainActor.assumeIsolated {
        let mark = UIHostingConfiguration { PickupMark(viewModel: .shared) }
            .margins(.all, 0)
            .makeContentView()
        mark.backgroundColor = .clear
        let annotation = ViewAnnotation(coordinate: coordinate, view: mark)
        annotation.allowOverlap = true
        annotation.variableAnchors = [ViewAnnotationAnchorConfig(anchor: .bottom)]
        mapView.viewAnnotations.add(annotation)
    }
}

func addCircleLayers(mapView: MapView, userLocations: [Feature]){
    removeCircleLayers(mapView: mapView)
    let pointSourceId = "point-source"
    let pointLayerId = "point-layer"
    
    var pointSource = GeoJSONSource(id: pointSourceId)
    pointSource.data = .featureCollection(FeatureCollection(features: userLocations))
    
    var pointLayer = CircleLayer(id: pointLayerId, source: pointSourceId)
    pointLayer.circleColor = .constant(StyleColor(.white))
    pointLayer.circleRadius = .constant(5)
    pointLayer.circleStrokeWidth = .constant(3.0)
    pointLayer.circleStrokeColor = .constant(StyleColor(UIColor(Look.brand)))
    
    if mapView.mapboxMap.sourceExists(withId: pointSourceId) {
        try? mapView.mapboxMap.removeSource(withId: pointSourceId)
    }
    if mapView.mapboxMap.layerExists(withId: pointLayerId) {
        try? mapView.mapboxMap.removeLayer(withId: pointLayerId)
    }
    
    try? mapView.mapboxMap.addSource(pointSource)
    try? mapView.mapboxMap.addLayer(pointLayer, layerPosition: nil)
}


/// A small pin with a symbol in its head. It stands on the point it marks.
private func stopImage(_ symbol: String, color: UIColor) -> UIImage {
    let head: CGFloat = 36, stem: CGFloat = 10, edge: CGFloat = 4
    let size = CGSize(width: head + 2 * edge, height: head + stem + edge)
    return UIGraphicsImageRenderer(size: size).image { page in
        color.setFill()
        UIBezierPath(roundedRect: CGRect(x: size.width / 2 - 1.5, y: edge + head - 2, width: 3, height: stem + 2), cornerRadius: 1.5).fill()
        let circle = UIBezierPath(ovalIn: CGRect(x: edge, y: edge, width: head, height: head))
        page.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.25).cgColor)
        UIColor.white.setFill()
        circle.fill()
        page.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
        color.setFill()
        UIBezierPath(ovalIn: CGRect(x: edge + 2, y: edge + 2, width: head - 4, height: head - 4)).fill()
        let settings = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        guard let icon = UIImage(systemName: symbol, withConfiguration: settings)?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
        icon.draw(at: CGPoint(x: (size.width - icon.size.width) / 2, y: edge + (head - icon.size.height) / 2))
    }
}

func addDestMarkerAnnotation(mapView: MapView, destination: Point) {
    removeDestMarkerAnnotation(mapView: mapView)
    try? mapView.mapboxMap.addImage(stopImage("flag.checkered", color: UIColor(Look.textPrimary)), id: Constants.DEST_ICON_ID)
    var source = GeoJSONSource(id: Constants.DEST_ICON_SOURCE_ID)
    source.data = .feature(Feature(geometry: destination))
    try? mapView.mapboxMap.addSource(source)
    
    var layer = SymbolLayer(id: Constants.DEST_ICON_LAYER_ID, source: Constants.DEST_ICON_SOURCE_ID)
    layer.iconImage = .constant(.name(Constants.DEST_ICON_ID))
    layer.iconAnchor = .constant(.bottom)
    layer.iconAllowOverlap = .constant(true)
    
    do {
        try mapView.mapboxMap.addLayer(layer)
    } catch {
        print("Error adding car marker layer: \(error)")
    }
}


func addClientMarkerAnnotation(_ mapView: MapView, _ clientAddress: Point) {
    removeClientMarkerAnnotation(mapView: mapView)
    do {
        try mapView.mapboxMap.addImage(stopImage("figure.wave", color: UIColor(Look.brand)), id: Constants.CLIENT_ICON_ID)
        
        var source = GeoJSONSource(id: Constants.CLIENT_ICON_SOURCE_ID)
        source.data = .feature(Feature(geometry: clientAddress))
        try mapView.mapboxMap.addSource(source)
        
        var layer = SymbolLayer(id: Constants.CLIENT_ICON_LAYER_ID, source: Constants.CLIENT_ICON_SOURCE_ID)
        layer.iconImage = .constant(.name(Constants.CLIENT_ICON_ID))
        layer.iconAnchor = .constant(.bottom)
        layer.iconAllowOverlap = .constant(true)
        try mapView.mapboxMap.addLayer(layer)

    } catch {
        
    }
}




func removeRoute(mapView: MapView, _ sourceId: String) {
    do {
        let layers = mapView.mapboxMap.allLayerIdentifiers
        for layer in layers {
            if let source = mapView.mapboxMap.layerProperty(for: layer.id, property: "source").value as? String,
               source == sourceId {
                try mapView.mapboxMap.removeLayer(withId: layer.id)
            }
        }
        if mapView.mapboxMap.sourceExists(withId: sourceId) {
            try mapView.mapboxMap.removeSource(withId: sourceId)
        }
    } catch {
        print("Failed to remove source/layer from map: \(error)")
    }
}

func removeDestMarkerAnnotation(mapView: MapView) {
    // Check if the layer exists before trying to remove it
    if (try? mapView.mapboxMap.layer(withId: Constants.DEST_ICON_LAYER_ID)) != nil {
        do {
            try mapView.mapboxMap.removeLayer(withId: Constants.DEST_ICON_LAYER_ID)
        } catch {
            print("Error removing destination marker layer: \(error)")
        }
    }
    
    // Check if the source exists before trying to remove it
    if (try? mapView.mapboxMap.source(withId: Constants.DEST_ICON_SOURCE_ID)) != nil {
        do {
            try mapView.mapboxMap.removeSource(withId: Constants.DEST_ICON_SOURCE_ID)
        } catch {
            print("Error removing destination marker source: \(error)")
        }
    }
}

func removeClientMarkerAnnotation(mapView: MapView) {
    // Check if the layer exists before trying to remove it
    if (try? mapView.mapboxMap.layer(withId: Constants.CLIENT_ICON_LAYER_ID)) != nil {
        do {
            try mapView.mapboxMap.removeLayer(withId: Constants.CLIENT_ICON_LAYER_ID)
        } catch {
            print("Error removing client marker layer: \(error)")
        }
    }
    
    // Check if the source exists before trying to remove it
    if (try? mapView.mapboxMap.source(withId: Constants.CLIENT_ICON_SOURCE_ID)) != nil {
        do {
            try mapView.mapboxMap.removeSource(withId: Constants.CLIENT_ICON_SOURCE_ID)
        } catch {
            print("Error removing client marker source: \(error)")
        }
    }
}

func removeCircleLayers(mapView: MapView) {
    do{
        
        let pointSourceId = "point-source"
        let pointLayerId = "point-layer"
        
        if mapView.mapboxMap.sourceExists(withId: pointSourceId) {
            try? mapView.mapboxMap.removeSource(withId: pointSourceId)
        }
        if mapView.mapboxMap.layerExists(withId: pointLayerId) {
            try? mapView.mapboxMap.removeLayer(withId: pointLayerId)
        }
    }
    }
