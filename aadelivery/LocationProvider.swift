import CoreLocation
import Foundation

final class LocationProvider: NSObject, CLLocationManagerDelegate {
  static let shared = LocationProvider()

  private let locationManager = CLLocationManager()
  private(set) var lastLocation: CLLocation?
  private var isStarted = false

  private override init() {
    super.init()
    locationManager.delegate = self
    locationManager.desiredAccuracy = kCLLocationAccuracyBest
  }

  func start() {
    guard !isStarted else { return }
    isStarted = true
    locationManager.requestWhenInUseAuthorization()
    locationManager.startUpdatingLocation()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let loc = locations.last else { return }
    lastLocation = loc
    NotificationCenter.default.post(name: .locationUpdated, object: self, userInfo: ["location": loc])
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    print("LocationProvider failed:", error)
  }
}
