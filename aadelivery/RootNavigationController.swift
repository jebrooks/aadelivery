import UIKit

final class RootNavigationController: UINavigationController {
  override var childForStatusBarHidden: UIViewController? {
    topViewController
  }

  override var prefersStatusBarHidden: Bool {
    topViewController?.prefersStatusBarHidden ?? false
  }
}
