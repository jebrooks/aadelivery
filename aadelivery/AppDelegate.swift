import UIKit
import GoogleNavigation

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    if let apiKey = SecretsStore.value(forKey: "GoogleMapsAPIKey") {
      GMSServices.provideAPIKey(apiKey)
    } else {
      print("Missing Google Maps API key.")
    }

    return true
  }
}
