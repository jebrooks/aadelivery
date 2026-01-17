import UIKit
import MapKit
import CoreLocation
import UserNotifications
import MessageUI
import GoogleNavigation

final class NavViewController: UIViewController, CLLocationManagerDelegate,
                               GMSNavigatorListener, GMSRoadSnappedLocationProviderListener,
                               MFMessageComposeViewControllerDelegate {

  private let locationManager = CLLocationManager()
  private var mapView: GMSMapView!
  private var marker: GMSMarker?
  private var pendingDestinationCoord: CLLocationCoordinate2D?
  private var lastFix: CLLocation?
  private var destinationCoordinate: CLLocationCoordinate2D?
  private var lastUploadAttemptAt: Date?
  private var lastStatusUploadAt: Date?
  private var lastUploadSucceeded = false
  private var deliveredAt: Date?
  private var uploadTask: Task<Void, Never>?
  private var customerItem: CustomerItem
  private var didStartNavigation = false
  private var arrivalTask: Task<Void, Never>?
  private let statusWriter = S3StatusWriter()
  private let statusUpdateInterval: TimeInterval = 5
  private var lastUploadLabel: UILabel?
  private var startSMSSent = false
  private var arrivalSMSSent = false
  private var pendingStartSMSSend = false
  private let suppressTransactionalActions: Bool
  private var lastETASource: ETASource?
  private var lastETAUpdatedAt: Date?
  private var lastRouteRefreshAt: Date?
  private var lastRouteRefreshLocation: CLLocation?
  private let routeRefreshInterval: TimeInterval = 15
  private let routeRefreshDistance: CLLocationDistance = 75
  private let arrivalDistance: CLLocationDistance = 35
  private let minDistanceBeforeLocation: CLLocationDistance = 482.8
  private var startLocation: CLLocation?

  // You can publish this to the rest of your app (NotificationCenter/Combine/delegate/etc.)
  private(set) var lastETA: Date?
    
  init(customerItem: CustomerItem, suppressTransactionalActions: Bool = false) {
    self.customerItem = customerItem
    if NavViewController.isValidCoordinate(customerItem.coordinate) {
      self.destinationCoordinate = customerItem.coordinate
    }
    self.suppressTransactionalActions = suppressTransactionalActions
    super.init(nibName: nil, bundle: nil)
  }
 
  required init?(coder: NSCoder) {
    fatalError("Use init(destination:) instead")
  }
    
  override func loadView() {

    let initialLocation = LocationProvider.shared.lastLocation?.coordinate ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let camera = GMSCameraPosition(target: initialLocation, zoom: 16)
    mapView = GMSMapView.map(withFrame: .zero, camera: camera)
    mapView.delegate = self
    print("mapView.delegate set")
    mapView.settings.isNavigationHeaderEnabled = false
    mapView.settings.isNavigationFooterEnabled = false
    mapView.navigator?.add(self)
    mapView.roadSnappedLocationProvider?.add(self)
    mapView.isMyLocationEnabled = true
    mapView.settings.myLocationButton = true
    mapView.followingPerspective = .topDownHeadingUp

    mapView.navigator?.timeUpdateThreshold = 5 // seconds
    mapView.navigator?.distanceUpdateThreshold = 50 // meters

    view = mapView
    addLastUploadLabel()
    if LocationProvider.shared.lastLocation == nil {
      mapView.alpha = 0
    }
      
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    print("NavViewController viewDidLoad")

    UIApplication.shared.isIdleTimerDisabled = true
    LocationProvider.shared.start()
    NotificationCenter.default.addObserver(self,
                                           selector: #selector(handleLocationUpdate(_:)),
                                           name: .locationUpdated,
                                           object: nil)

    locationManager.delegate = self
    locationManager.desiredAccuracy = kCLLocationAccuracyBest
    locationManager.requestWhenInUseAuthorization()
    locationManager.startUpdatingLocation()

    let options = GMSNavigationTermsAndConditionsOptions(companyName: "My Company")
    GMSNavigationServices.showTermsAndConditionsDialogIfNeeded(with: options) { [weak self] accepted in
      guard let self else { return }
      guard accepted else {
        // Handle “declined” (disable nav features, show message, etc.)
        return
      }

      // Enable the built-in navigation experience on the map.
      self.mapView.isNavigationEnabled = true
      self.mapView.settings.compassButton = true

      UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, error in
        if !granted || error != nil {
          print("Notification permission not granted (background guidance alerts may be limited).")
        }
      }

      self.startNavigationFromCustomerItem()
    }
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if mapView.alpha < 1 {
      mapView.alpha = 1
      print("NavViewController forcing mapView alpha to 1 on appear")
    }
    if mapView.isNavigationEnabled {
      startNavigationFromCustomerItem()
    }
  }

  deinit {
    NotificationCenter.default.removeObserver(self, name: .locationUpdated, object: nil)
  }

  @objc private func handleLocationUpdate(_ notification: Notification) {
    guard let loc = notification.userInfo?["location"] as? CLLocation else { return }
    updateMapForInitialLocation(loc)
  }

  @objc private func startNavigation() {
    startNavigationFromCustomerItem()
  }

  func requestStartSMS() {
    sendStartSMSIfNeeded()
  }

  // MARK: - Live ETA / progress

  func navigator(_ navigator: GMSNavigator, didUpdateRemainingTime time: TimeInterval) {
    guard time > 0 else { return }
    let eta = Date().addingTimeInterval(time)
    lastETA = eta
    lastETASource = .navigation
    lastETAUpdatedAt = Date()
    print("Remaining seconds: \(time), ETA: \(eta)")

    // Example: broadcast to the rest of your app
    NotificationCenter.default.post(
      name: .liveETAUpdated,
      object: self,
      userInfo: ["eta": eta, "remainingSeconds": time]
    )

    if pendingStartSMSSend {
      pendingStartSMSSend = false
      sendStartSMSIfNeeded()
    }
  }

    func navigator(_ navigator: GMSNavigator, didArriveAt waypoint: GMSNavigationWaypoint) {
    showDeliveryNotesAlert()
  }

  func locationProvider(_ locationProvider: GMSRoadSnappedLocationProvider, didUpdate location: CLLocation) {

  }
    
    private func startNavigationFromCustomerItem() {
      guard !didStartNavigation else { return }
      didStartNavigation = true
      arrivalTask?.cancel()
      startLocation = nil

      Task {
        do {
          guard let startCoordinate = await awaitCurrentLocation(timeoutSeconds: 5) else {
            print("No current location available yet; retry once location updates.")
            didStartNavigation = false
            return
          }

          let coordinate: CLLocationCoordinate2D
          if NavViewController.isValidCoordinate(customerItem.coordinate) {
            coordinate = customerItem.coordinate
          } else {
            coordinate = try await resolveAddress(customerItem.fullAddress)
          }
          await MainActor.run {
            self.startNavigationToCoordinate(to: coordinate)
          }
        } catch {
          print("Failed to resolve address: \(error)")
          didStartNavigation = false
        }
      }
    }

    private func awaitCurrentLocation(timeoutSeconds: TimeInterval) async -> CLLocationCoordinate2D? {
      let deadline = Date().addingTimeInterval(timeoutSeconds)
      while Date() < deadline {
        if let coordinate = lastFix?.coordinate {
          return coordinate
        }
        let mapCoordinate = await MainActor.run { mapView.myLocation?.coordinate }
        if let coordinate = mapCoordinate {
          return coordinate
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
      }
      return nil
    }

    private func startNavigationToCoordinate(to coordinate: CLLocationCoordinate2D) {
      setRoute(to: coordinate, attempt: 1)
    }

    private func showDeliveryNotesAlert() {
      deliveredAt = Date()
      sendArrivalSMSIfNeeded()
      uploadStatusIfNeeded(force: true)
      let notes = customerItem.deliveryInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
      let message = notes.isEmpty ? "No delivery notes were provided for this order." : notes

      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        NotificationCenter.default.post(name: .deliveryArrived,
                                        object: self,
                                        userInfo: ["notes": message,
                                                   "phone": customerItem.customerPhone ?? ""])
        if let navigationController = self.navigationController {
          navigationController.popViewController(animated: true)
        } else {
          self.dismiss(animated: true)
        }
      }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
      guard let loc = locations.last else { return }
      lastFix = loc
      print("✅ CoreLocation fix:", loc.coordinate)
      updateMapForInitialLocation(loc)

      if mapView.isNavigationEnabled, !didStartNavigation {
        startNavigationFromCustomerItem()
      }
      updateETAFromLocation(loc)
      uploadStatusIfNeeded()
      refreshRouteIfNeeded(with: loc)
      checkArrivalIfNeeded(with: loc)

      // myLocation may lag behind CoreLocation by a moment.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        if let ml = self.mapView.myLocation {
          print("✅ mapView.myLocation:", ml.coordinate)
        } else {
          print("⚠️ mapView.myLocation still nil (but CoreLocation is working).")
        }
      }
    }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
      let nsError = error as NSError
      print("❌ CoreLocation failed: \(nsError.domain) code=\(nsError.code) \(nsError.localizedDescription)")
    }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let status = manager.authorizationStatus
    print("CoreLocation authorization changed: \(status.rawValue)")
    if status == .authorizedAlways || status == .authorizedWhenInUse {
      manager.startUpdatingLocation()
    }
  }

  func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
    print("CoreLocation authorization changed (legacy): \(status.rawValue)")
    if status == .authorizedAlways || status == .authorizedWhenInUse {
      manager.startUpdatingLocation()
    }
  }

    func resolveAddress(_ address: String) async throws -> CLLocationCoordinate2D {
      let request = MKLocalSearch.Request()
      request.naturalLanguageQuery = address
      request.resultTypes = .address

      let search = MKLocalSearch(request: request)
      let response = try await search.start()

      guard let item = response.mapItems.first,
            let location = item.placemark.location else {
        throw NSError(domain: "Geocoding",
                      code: 0,
                      userInfo: [NSLocalizedDescriptionKey: "Address not found"])
      }

      return location.coordinate
    }

}

private extension NavViewController {
  func setRoute(to coordinate: CLLocationCoordinate2D, attempt: Int) {
    guard mapView.isNavigationEnabled else {
      print("Navigation not enabled yet (T&C not accepted?)")
      retrySetRouteIfNeeded(coordinate: coordinate, attempt: attempt, reason: "nav not enabled")
      return
    }
    guard let navigator = mapView.navigator else {
      print("Navigator is nil")
      retrySetRouteIfNeeded(coordinate: coordinate, attempt: attempt, reason: "navigator nil")
      return
    }

    guard let waypoint = GMSNavigationWaypoint(
      location: coordinate,
      title: "Pinned Destination"
    ) else {
      print("Failed to create waypoint")
      return
    }

    navigator.setDestinations([waypoint]) { [weak self] status in
      guard let self else { return }
      print("setDestinations status: \(status)")
      guard status == .OK else {
        self.retrySetRouteIfNeeded(coordinate: coordinate, attempt: attempt, reason: "status \(status)")
        return
      }

      self.destinationCoordinate = coordinate
      self.pendingStartSMSSend = true
      self.uploadStatusIfNeeded(force: true)
      self.mapView.cameraMode = .following
      self.mapView.followingPerspective = .topDownHeadingUp
      self.mapView.navigator?.isGuidanceActive = false
    }
  }

  func retrySetRouteIfNeeded(coordinate: CLLocationCoordinate2D, attempt: Int, reason: String) {
    let nextAttempt = attempt + 1
    guard nextAttempt <= 3 else {
      print("Failed to set route after \(attempt) attempts (\(reason)).")
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      self?.setRoute(to: coordinate, attempt: nextAttempt)
    }
  }
}

private extension NavViewController {
  enum ETASource {
    case navigation
    case location
  }

  enum DeliveryStatus: String {
    case preparing
    case pickedUp = "picked_up"
    case inTransit = "in_transit"
    case arriving
    case delivered
  }

  func uploadStatusIfNeeded(force: Bool = false) {
    guard let location = lastFix else { return }
    let now = Date()
    if !force, let lastAttempt = lastUploadAttemptAt,
       now.timeIntervalSince(lastAttempt) < statusUpdateInterval {
      return
    }

    guard let destination = destinationCoordinate else { return }

    let status = statusForLocation(location)
    if startLocation == nil {
      startLocation = location
    }
    let distanceFromStart = startLocation.map { location.distance(from: $0) } ?? 0
    let includeLocation = distanceFromStart >= minDistanceBeforeLocation
    let heading = location.course >= 0 ? location.course : nil
    let payload = DriverStatusPayload(
      id: customerItem.id,
      customerName: customerItem.customerName,
      status: status.rawValue,
      driverLocation: DriverStatusPayload.DriverLocation(
        lat: includeLocation ? location.coordinate.latitude : nil,
        lng: includeLocation ? location.coordinate.longitude : nil,
        timestamp: location.timestamp,
        heading: heading
      ),
      destination: DriverStatusPayload.Destination(
        lat: destination.latitude,
        lng: destination.longitude,
        address: customerItem.fullAddress
      ),
      eta: lastETA,
      deliveredAt: deliveredAt
    )

    lastUploadAttemptAt = now
    uploadTask?.cancel()
    uploadTask = Task {
      let success = await statusWriter.uploadStatus(id: customerItem.id, payload: payload)
      await MainActor.run {
        lastUploadSucceeded = success
        if success {
          lastStatusUploadAt = Date()
        }
        updateLastUploadLabel()
      }
    }
  }

  func addLastUploadLabel() {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.textAlignment = .left
    label.textColor = .white
    label.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    label.backgroundColor = UIColor.black.withAlphaComponent(0.6)
    label.layer.cornerRadius = 6
    label.layer.masksToBounds = true
    label.text = "Tracking site updated: --"
    mapView.addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: mapView.leadingAnchor, constant: 12),
      label.topAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.topAnchor, constant: 12)
    ])
    lastUploadLabel = label
  }

  func updateLastUploadLabel() {
    guard let label = lastUploadLabel else { return }
    let timeText = lastStatusUploadAt.map { formatTime($0) } ?? "--"
    let statusText = lastUploadSucceeded ? "Tracking site updated" : "Tracking site update Failed"
    label.text = "\(statusText): \(timeText)"
    let padding = "  "
    label.text = padding + (label.text ?? "") + padding
  }

  func formatTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeStyle = .medium
    formatter.dateStyle = .none
    return formatter.string(from: date)
  }

  func statusForLocation(_ location: CLLocation) -> DeliveryStatus {
    if deliveredAt != nil {
      return .delivered
    }
    guard let destinationCoordinate else { return .inTransit }
    let destination = CLLocation(latitude: destinationCoordinate.latitude,
                                 longitude: destinationCoordinate.longitude)
    let distance = location.distance(from: destination)
    if distance < 200 {
      return .arriving
    }
    return .inTransit
  }

  static func isValidCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
    coordinate.latitude != 0 || coordinate.longitude != 0
  }
}

private extension NavViewController {
  func updateMapForInitialLocation(_ location: CLLocation) {
    if mapView.alpha < 1 {
      mapView.alpha = 1
    }
    if mapView.camera.target.latitude == 0 && mapView.camera.target.longitude == 0 {
      mapView.animate(toLocation: location.coordinate)
      mapView.animate(toZoom: 16)
    }
  }
}

private extension NavViewController {
  func updateETAFromLocation(_ location: CLLocation) {
    guard let destinationCoordinate else { return }
    let now = Date()
    if lastETASource == .navigation,
       let lastUpdate = lastETAUpdatedAt,
       now.timeIntervalSince(lastUpdate) < 15 {
      return
    }
    let measuredSpeed = max(location.speed, 0)
    let assumedSpeed: CLLocationSpeed = 13.4
    let speed = measuredSpeed >= 5 ? measuredSpeed : assumedSpeed
    let destination = CLLocation(latitude: destinationCoordinate.latitude,
                                 longitude: destinationCoordinate.longitude)
    let distance = location.distance(from: destination)
    var eta = now.addingTimeInterval(distance / speed)
    if eta <= now {
      eta = now.addingTimeInterval(60)
    }
    lastETA = eta
    lastETASource = .location
    lastETAUpdatedAt = now

    NotificationCenter.default.post(
      name: .liveETAUpdated,
      object: self,
      userInfo: ["eta": eta, "remainingSeconds": distance / speed]
    )

    if pendingStartSMSSend {
      pendingStartSMSSend = false
      sendStartSMSIfNeeded()
    }
  }

  func refreshRouteIfNeeded(with location: CLLocation) {
    guard mapView.isNavigationEnabled else { return }
    guard destinationCoordinate != nil else { return }
    let now = Date()
    if let lastRefresh = lastRouteRefreshAt,
       now.timeIntervalSince(lastRefresh) < routeRefreshInterval {
      return
    }
    if let lastLocation = lastRouteRefreshLocation,
       location.distance(from: lastLocation) < routeRefreshDistance {
      return
    }
    lastRouteRefreshAt = now
    lastRouteRefreshLocation = location
    if let destinationCoordinate {
      DispatchQueue.main.async { [weak self] in
        self?.setRoute(to: destinationCoordinate, attempt: 1)
      }
    }
  }

  func checkArrivalIfNeeded(with location: CLLocation) {
    guard deliveredAt == nil else { return }
    guard let destinationCoordinate else { return }
    let destination = CLLocation(latitude: destinationCoordinate.latitude,
                                 longitude: destinationCoordinate.longitude)
    if location.distance(from: destination) <= arrivalDistance {
        print("arrived.  destination: \(destinationCoordinate) curr location: \(location)")
      showDeliveryNotesAlert()
    }
  }
}

private extension NavViewController {
  func sendStartSMSIfNeeded() {
    guard !suppressTransactionalActions else { return }
    guard !startSMSSent else { return }
    guard lastETASource == .navigation else {
      pendingStartSMSSend = true
      return
    }
    let etaText = formattedETA()
    let address = customerItem.fullAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    let addressText = address.isEmpty ? "your address" : address
    let trackingUrl = "https://all-aboard-status.vercel.app/track/\(customerItem.id)"
    let body = "Your delicious Charcuterie is in transit!  All Aboard VA should arrive at \(addressText) around \(etaText).  You can track the delivery here: \(trackingUrl)"
    guard let phone = customerItem.customerPhone, !phone.isEmpty else {
      return
    }
    print("sending sms for delivery start.  url: \(trackingUrl)")
    presentSMSComposer(to: phone, body: body)
    startSMSSent = true
  }

  func sendArrivalSMSIfNeeded() {
    guard !suppressTransactionalActions else { return }
    guard !arrivalSMSSent else { return }
    let notes = customerItem.deliveryInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
    let body: String
    if notes.isEmpty {
      body = "All Aboard VA has arrived with your Charcuterie!"
    } else {
      body = "All Aboard VA has arrived with your Charcuterie!  The driver will follow the special instructions you gave us: \(notes)."
    }
    guard let phone = customerItem.customerPhone, !phone.isEmpty else {
      return
    }
    print("sending SMS to \(phone)")
    presentSMSComposer(to: phone, body: body)
    arrivalSMSSent = true
  }

  func formattedETA() -> String {
    guard let eta = lastETA else { return "unknown" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeStyle = .short
    formatter.dateStyle = .none
    return formatter.string(from: eta)
  }

  func presentSMSComposer(to phone: String, body: String) {
    guard MFMessageComposeViewController.canSendText() else {
      showSMSUnavailableAlert(body: body)
      return
    }
    let presentBlock = { [weak self] in
      guard let self else { return }
      let composer = MFMessageComposeViewController()
      composer.messageComposeDelegate = self
      composer.recipients = [phone]
      composer.body = body
      self.present(composer, animated: true)
    }
    if Thread.isMainThread {
      presentBlock()
    } else {
      DispatchQueue.main.async(execute: presentBlock)
    }
  }

  func showSMSUnavailableAlert(body: String) {
    let message = "SMS is not available on this device or simulator.\n\nMessage:\n\(body)"
    let presentBlock = { [weak self] in
      guard let self else { return }
      let alert = UIAlertController(title: "SMS Unavailable",
                                    message: message,
                                    preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "OK", style: .default))
      self.present(alert, animated: true)
    }
    if Thread.isMainThread {
      presentBlock()
    } else {
      DispatchQueue.main.async(execute: presentBlock)
    }
  }

}

extension NavViewController {
  func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                    didFinishWith result: MessageComposeResult) {
    controller.dismiss(animated: true)
  }
}


extension Notification.Name {
  static let liveETAUpdated = Notification.Name("liveETAUpdated")
  static let locationUpdated = Notification.Name("locationUpdated")
  static let deliveryArrived = Notification.Name("deliveryArrived")
}

extension NavViewController: GMSMapViewDelegate {
  func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
    // Drop/Move a pin
    print("in mapView()")
    if marker == nil {
      marker = GMSMarker(position: coordinate)
      marker?.map = mapView
    } else {
      marker?.position = coordinate
    }

    pendingDestinationCoord = coordinate
    print("Tapped: \(coordinate.latitude), \(coordinate.longitude)")

  }
}
