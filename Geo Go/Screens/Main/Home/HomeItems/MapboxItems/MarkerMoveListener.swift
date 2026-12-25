//
//  MarkerMoveListener.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 02/07/24.
//

import SwiftUI
import Combine
import MapboxMaps
import Turf
import CoreLocation


struct CustomMapView: UIViewRepresentable {
    @Binding var markerOffset: CGFloat
    @Binding var currentCenterCoordinate: CLLocationCoordinate2D
    @ObservedObject var viewModel: MainViewModel
    
    var vp: CameraOptions
    var mapStyle: StyleURI
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    var isEdgeInsetsChanging: Bool = false
    
    func makeUIView(context: Context) -> MapView {
        let view = MapView(frame: .zero, mapInitOptions: MapInitOptions(cameraOptions: vp, styleURI: mapStyle))
        setupOrnaments(mapView: view)
        
        LogConfiguration.setLoggingLevelForUpTo(.none)
        context.coordinator.setupMapView(view)
        context.coordinator.subscribeToRouteCoordinates(viewModel, mapView: view)
        
        return view
    }
    
    func updateUIView(_ uiView: MapView, context: Context) {
        
    }
    
   
    func dismantleUIView(_ uiView: MapView, coordinator: Coordinator) {
        coordinator.cleanup()
    }
    
    private func setupOrnaments(mapView: MapView) {
        
        let locale = Locale.current
        let settingsService = SettingsServiceFactory.getInstance(storageType: .persistent)
        switch settingsService.set(key: MapboxCommonSettings.language, value: "\(locale)") {
            case .success:
                print("Successfully set MapboxCommonSettings.language \(locale)")
            case .failure(let error):
                assertionFailure("Failed to set MapboxCommonSettings.language with error: \(error)")
        }

        let ornamentOptions = OrnamentOptions(
            scaleBar: ScaleBarViewOptions(visibility: .hidden),
            compass: CompassViewOptions(visibility: .hidden),
            logo: OrnamentConfigurations.hiddenLogoOptions,
            attributionButton: OrnamentConfigurations.hiddenAttributionButtonOptions
        )
        mapView.gestures.options.rotateEnabled = false
        mapView.gestures.options.pitchEnabled = false
        mapView.ornaments.options = ornamentOptions
    }
    
    class Coordinator: NSObject {
        var parent: CustomMapView
        private var carAnimationManager: CarAnimationManager?
        private var trackedCar: TrackedCar?
        /// The stage of the ride whose whole line has been brought into view.
        private var shownLineFor: Int?

        private var cancellables = Set<AnyCancellable>()
        
        private var cameraChangedObserver: Cancelable?
        private var cameraIdleObserver: Cancelable?
        private var styleObserver: Cancelable?
        
        init(_ parent: CustomMapView) {
            self.parent = parent
        }
        
        func setupMapView(_ mapView: MapView) {
            carAnimationManager = CarAnimationManager(mapView: mapView)
            trackedCar = TrackedCar(mapView: mapView)
        }
       
        
        
        func subscribeToRouteCoordinates(_ viewModel: MainViewModel, mapView: MapView) {
            viewModel.$sDriverLists
                .sink { [weak self] driverLists in
                    self?.carAnimationManager?.updateCarMarkers(driverList: driverLists)
                }
                .store(in: &cancellables)
        

            viewModel.$routeCoordinates
                .compactMap { $0 }
                .sink { coor in
                    guard viewModel.status == 1, coor.count > 1 else { return }
                    drawRoute(mapView, coor.map { $0.toCLL() })
                    setCameraBounds(mapView, coor)
                }
                .store(in: &cancellables)
            
            viewModel.$refocusButtonListener
                .sink { isButtonClicked in
                    if viewModel.status != 2 && viewModel.status != 3 {
                        mapView.camera.ease(to: CameraOptions(center: viewModel.location, zoom: 15, pitch: 0), duration: 0.7)
                    } else {
                        if let details = viewModel.getOrderDetail {
                            mapView.camera.ease(to: CameraOptions(center: details.route.first?.toMyPoint().toCLL() ?? viewModel.location, zoom: 15, pitch: 0), duration: 0.7)
                        }
                    }
                }
                .store(in: &cancellables)
            
            // The model changes just after it says so; all of these read it, so they wait for that.
            viewModel.$driverPosition
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.showDriver(viewModel) }
                .store(in: &cancellables)

            viewModel.$driveLine
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.showDriveLine(viewModel, mapView) }
                .store(in: &cancellables)

            // After a restart the map can be there before the order is.
            viewModel.$getOrderDetail
                .map { $0?.route.map { "\($0.point.coordinates.lat) \($0.point.coordinates.lon)" } }
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.showStops(viewModel, mapView) }
                .store(in: &cancellables)

            // Nothing can be drawn before the style is there, and an order may have been loaded by then.
            styleObserver = mapView.mapboxMap.onStyleLoaded.observeNext { [weak self] _ in
                DispatchQueue.main.async {
                    self?.showStops(viewModel, mapView)
                    self?.showDriveLine(viewModel, mapView)
                    self?.showDriver(viewModel)
                }
            }
            
            viewModel.$locationHolder
                .sink { list in
                    if viewModel.status == 1 && list.count > 1 {
                        let loc = list.map { $0.toMyPoint() }
                        setCameraBounds(mapView, loc)
                    }
                }
                .store(in: &cancellables)
            
            cameraChangedObserver = mapView.mapboxMap.onCameraChanged.observe { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if !self.parent.isEdgeInsetsChanging {
                        let vm = self.parent.viewModel
                        if (vm.status == 0 || vm.status == 1) && vm.locationHolder.count <= 1 {
                            self.parent.markerOffset = -50
                        }
                    }
                }
            }
            
           
            cameraIdleObserver = mapView.mapboxMap.onMapIdle.observe { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if !self.parent.isEdgeInsetsChanging {
                        let vm = self.parent.viewModel
                        if (vm.status == 0 || vm.status == 1) && vm.locationHolder.count <= 1 {
                            self.parent.markerOffset = 0
                            let center = mapView.mapboxMap.cameraState.center
                            self.parent.currentCenterCoordinate = center
                        }
                    }
                }
            }
            
            viewModel.$status
                .sink { [weak self] status in
                    self?.statusHandler(status, viewModel, mapView)
                }
                .store(in: &cancellables)
        }
        
        private func showDriver(_ viewModel: MainViewModel) {
            if let position = viewModel.driverPosition, (3...5).contains(viewModel.status) {
                trackedCar?.move(to: position)
            } else {
                trackedCar?.remove()
            }
        }

        private func showDriveLine(_ viewModel: MainViewModel, _ mapView: MapView) {
            guard viewModel.status > 2 else { return }
            let line = viewModel.driveLine
            guard line.count > 1 else {
                removeRoute(mapView: mapView, "line-source")
                shownLineFor = nil
                return
            }
            drawRoute(mapView, line)
            trackedCar?.showInFront()
            if shownLineFor != viewModel.status {
                shownLineFor = viewModel.status
                setCameraBounds(mapView, line.map { MyPoint(latitude: $0.latitude, longitude: $0.longitude) })
            }
        }

        /// Where the ride starts, until it has; then where it goes.
        private func showStops(_ viewModel: MainViewModel, _ mapView: MapView) {
            guard (3...5).contains(viewModel.status), let route = viewModel.getOrderDetail?.route else { return }
            if viewModel.status < 5, let pickup = route.first {
                addClientMarkerAnnotation(mapView, pickup.toPoint())
            } else if viewModel.status == 5, route.count > 1, let destination = route.last {
                addDestMarkerAnnotation(mapView: mapView, destination: destination.toPoint())
            }
            trackedCar?.showInFront()
        }
        
        
        private func statusHandler(_ status: Int, _ viewModel: MainViewModel, _ mapView: MapView){
            let loc = viewModel.locationHolder.isEmpty ? viewModel.location : viewModel.locationHolder[0].addressLocation
            
            
            switch status {
                case 0:
                    self.parent.isEdgeInsetsChanging = true
                    removeRoute(mapView: mapView,"line-source")
                    trackedCar?.remove()
                    removeClientMarkerAnnotation(mapView: mapView)
                    removeDestMarkerAnnotation(mapView: mapView)
                    removeCircleLayers(mapView: mapView)
                    mapView.viewAnnotations.removeAll()
                    
                    var options = CameraOptions(center: loc, zoom: 15, pitch: 0)
                    
                    let edgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
                    options.padding = edgeInsets
                    mapView.camera.fly(to: options, duration: 0.4){_ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            self.parent.isEdgeInsetsChanging = false
                        }
                    }
                case 1:
                    let holder = viewModel.locationHolder
                    if holder.isEmpty { return }
                    
                    if holder.count == 1 {
                        self.configureCamera(mapView: mapView, padding: 250)
                    }else {
                        var pointFeatures = holder.map { coordinate -> Feature in
                            return Feature(geometry: .point(Point(coordinate.addressLocation)))
                        }
                        let myPoints = holder.map { point in
                            return MyPoint(latitude: point.addressLocation.latitude, longitude: point.addressLocation.longitude)
                        }
                        mapView.viewAnnotations.removeAll()
                        addViewAnnotation(coordinate: holder.first!.addressLocation, mapView: mapView)
                        setCameraBounds(mapView, myPoints)
                        
                        pointFeatures.removeLast()
                        addCircleLayers(mapView: mapView, userLocations: pointFeatures)
                        let point = myPoints.last!.toPoint()
                        addDestMarkerAnnotation(mapView: mapView, destination: point)
                    }
                    
                    
                case 2:
                    mapView.viewAnnotations.removeAll()
                    removeClientMarkerAnnotation(mapView: mapView)
                    removeDestMarkerAnnotation(mapView: mapView)
                    removeCircleLayers(mapView: mapView)
                    removeRoute(mapView: mapView, "line-source")
                    
                    
                    if let coor = viewModel.getOrderDetail?.route.first?.point.coordinates {
                        let locFromServer = CLLocationCoordinate2D(latitude: coor.lat, longitude: coor.lon)
                        let loc = viewModel.locationHolder.first?.addressLocation ?? locFromServer
                        
                        let initialOptions = CameraOptions(center: loc, padding: .zero, zoom: 15)
                        
                        mapView.camera.fly(to: initialOptions, duration: 0.0) { _ in
                            let finalOptions = CameraOptions(center: loc, zoom: 14)
                            mapView.camera.fly(to: finalOptions, duration: 5.0)
                        }
                    }

                case 3, 4, 5:
                    self.carAnimationManager?.removeCarIconsFromMap()
                    removeRoute(mapView: mapView, "line-source")
                    if status == 5 { removeClientMarkerAnnotation(mapView: mapView) }
                    shownLineFor = nil
                    DispatchQueue.main.async { [weak self] in
                        self?.showStops(viewModel, mapView)
                        self?.showDriveLine(viewModel, mapView)
                        self?.showDriver(viewModel)
                    }
                default:
                    break
            }
        }
       
        func configureCamera(mapView: MapView, padding: CGFloat) {
            self.parent.isEdgeInsetsChanging = true
            let currentCamera = mapView.mapboxMap.cameraState
            
            let edgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: padding, right: 0)
            
            var cameraOptions = CameraOptions(center: currentCamera.center, zoom: currentCamera.zoom, bearing: currentCamera.bearing, pitch: currentCamera.pitch)
            cameraOptions.padding = edgeInsets
            
            mapView.camera.fly(to: cameraOptions, duration: 0.4){_ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self.parent.isEdgeInsetsChanging = false
                }
            }
        }
        
        deinit {
            cameraChangedObserver?.cancel()
            cameraIdleObserver?.cancel()
            styleObserver?.cancel()
        }
        
        func cleanup() {
            cancellables.forEach { $0.cancel() }
            cancellables.removeAll()
            cameraChangedObserver = nil
            cameraIdleObserver = nil
            carAnimationManager = nil
            trackedCar?.remove()
            trackedCar = nil
            styleObserver = nil
        }
        
    }
}
