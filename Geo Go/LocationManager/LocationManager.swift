//
//  LocationManager.swift
//  Geo Go
//
//  Created by Jaloliddin Abdullaev on 21/06/24.
//


import Foundation
import CoreLocation

func bearing(from startLocation: CLLocationCoordinate2D, to endLocation: CLLocationCoordinate2D) -> Double {
    let lat1 = startLocation.latitude.radians
    let lon1 = startLocation.longitude.radians
    
    let lat2 = endLocation.latitude.radians
    let lon2 = endLocation.longitude.radians
    
    let deltaLon = lon2 - lon1
    let y = sin(deltaLon) * cos(lat2)
    let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
    let bearingRadians = atan2(y, x)

    var bearingDegrees = bearingRadians.degrees
    if bearingDegrees < 0 {
        bearingDegrees += 360
    }
    
    return bearingDegrees
}

extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}


final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var location: CLLocation?
    private var locationManager = CLLocationManager()
    private var isPermissionRequested = false
    
    /// The place to use instead of the phone's own. Debug builds: only a developer's test place, also for the test
    /// account. Release builds: Tashkent for the test account.
    static var fixedPlace: CLLocationCoordinate2D? {
#if DEBUG
        return TestPlace.current
#else
        guard UserDefaults.standard.string(forKey: Constants.USER_PHONE) == Constants.DEFAULT_PHONE_NUMBER else { return nil }
        return CLLocationCoordinate2D(latitude: 41.31928184188881, longitude: 69.2594939976967)
#endif
    }
    
    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
    }
    
    /// The passenger has said no, or the phone does not allow it.
    var isRefused: Bool {
        Self.fixedPlace == nil && [.denied, .restricted].contains(locationManager.authorizationStatus)
    }

    func requestLocation() {
        if let place = Self.fixedPlace {
            use(place)
            return
        }
        
        let status = locationManager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            locationManager.startUpdatingLocation()
        } else if !isPermissionRequested {
            isPermissionRequested = true
            locationManager.requestWhenInUseAuthorization()
        }
    }
    
    private func use(_ place: CLLocationCoordinate2D) {
        UserDefaults.standard.set(place.latitude, forKey: "lat")
        UserDefaults.standard.set(place.longitude, forKey: "lon")
        
        location = CLLocation(latitude: place.latitude, longitude: place.longitude)
        DataHolder.location = place
    }
    
    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        if Self.fixedPlace != nil { return }
        
        if isPermissionRequested && (status == .authorizedWhenInUse || status == .authorizedAlways) {
            isPermissionRequested = false
            locationManager.startUpdatingLocation()
        }
    }
    
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if Self.fixedPlace != nil { return }
        
        guard let newLocation = locations.last else { return }
        if newLocation != location {
            UserDefaults.standard.set(newLocation.coordinate.latitude, forKey: "lat")
            UserDefaults.standard.set(newLocation.coordinate.longitude, forKey: "lon")
            
            location = newLocation
            DataHolder.location = newLocation.coordinate
            locationManager.stopUpdatingLocation()
        }
    }
    
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Location manager failed with error: \(error.localizedDescription)")
    }
}
