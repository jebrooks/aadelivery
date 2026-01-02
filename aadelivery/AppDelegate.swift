import UIKit
import GoogleNavigation

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    GMSServices.provideAPIKey("AIzaSyAqBlf7W6YSfaV_kDDO_GfTZTlBVP6sBNU")

    // S3 upload config lives in Info.plist: S3BucketName, S3Region, S3PathPrefix,
    // AWSAccessKeyId, AWSSecretAccessKey, and optional AWSSessionToken.
    return true
  }
}

