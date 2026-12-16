import UIKit

/// The navigation controller `NavigationCoordinatable.navigationController()` builds.
///
/// The library made it, so it reports its own appearance to the host that routes it
/// (see `ScreenLifecycleReporting`) instead of being watched by a child probe, which a
/// navigation controller would show as one of its screens.
final class CoordinatorOwnedNavigationController: UINavigationController, ScreenLifecycleReporting {
    let screenLifecycleReporter = ScreenLifecycleReporter()

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        screenLifecycleReporter.viewWillAppear(self, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        screenLifecycleReporter.viewDidAppear(self, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        screenLifecycleReporter.viewWillDisappear(self, animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        screenLifecycleReporter.viewDidDisappear(self, animated: animated)
    }
}
