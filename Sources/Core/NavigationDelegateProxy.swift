import UIKit

/// Lets a navigation controller Stinsen made say, on the spot, that a screen was pushed
/// or popped — without taking the controller's delegate away from the app.
///
/// Everything else Stinsen learns about a screen leaving comes from a probe on that
/// screen, which is silent in a container that does not forward appearance callbacks, and
/// from the next navigation call. A navigation controller already announces every push
/// and pop it finishes, whoever asked for it — a back swipe, a back button, a SwiftUI
/// `NavigationLink`, the app's own `popViewController` — so listening there closes that
/// gap for the containers Stinsen owns.
///
/// ### The delegate is shared, not replaced
///
/// `UINavigationController` has one delegate slot and apps use it (custom transitions, a
/// hero library, hiding the bar per screen). The proxy sits in the slot and passes
/// everything on to whatever the app put there:
///
/// - Callbacks Stinsen cares about (`didShow`) and callbacks whose absence is
///   indistinguishable from `nil` (`willShow`, the two that hand back a transition
///   object) are implemented here and forwarded.
/// - Everything else (the orientation callbacks) is **not** implemented here: for those,
///   UIKit treats "the delegate has no opinion" differently from "the delegate said
///   nothing", so the proxy only answers `responds(to:)` for what the app's delegate
///   implements, and hands those calls over untouched.
///
/// An app that sets `delegate` afterwards, or sets it to `nil`, is not fighting the proxy:
/// the new value becomes the thing forwarded to, and the proxy goes back in the slot.
///
/// - Note: The proxy is installed only on containers Stinsen creates itself. A container an
///   app or a library made is never touched; it is brought up to date on the next
///   navigation call or lifecycle signal, as before.
///
/// ### Known hazard
///
/// `navigationController.delegate` reads back as the proxy, not as the app's delegate. An
/// app that saves it to chain to later (`previous = nav.delegate`, then sets itself and
/// forwards to `previous`) forwards to the proxy, which forwards to the app: a loop. The
/// four explicit callbacks are not guarded against that on purpose — a guard that drops a
/// forward while one is in flight also drops a legitimate nested navigation.
final class NavigationDelegateProxy: NSObject, UINavigationControllerDelegate {

    /// Weak, as `UINavigationController.delegate` itself is: the app owns its delegate.
    private weak var forwardee: (any UINavigationControllerDelegate)?

    /// What to do once UIKit has finished a push or a pop.
    private let didShow: @MainActor () -> Void

    private var observation: NSKeyValueObservation?

    private init(didShow: @escaping @MainActor () -> Void) {
        self.didShow = didShow
        super.init()
    }

    // MARK: - Installing

    /// Where a proxy is kept alive. UIKit's delegate is weak, so something has to hold it,
    /// and the controller it serves is the one object whose lifetime it must match.
    private static let associationKey = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)

    /// Puts a proxy in `navigationController`'s delegate slot, forwarding to whatever was
    /// there, and returns it. Calling it again returns the proxy already there: a second
    /// proxy would take the first one for the app's delegate and bury it.
    ///
    /// - Parameter didShow: Runs after every push or pop UIKit completes on the
    ///   controller, before the app's delegate hears about it, so the app's handler sees
    ///   state that is already up to date.
    @MainActor
    @discardableResult
    static func install(
        on navigationController: UINavigationController,
        didShow: @escaping @MainActor () -> Void
    ) -> NavigationDelegateProxy {
        if let existing = installed(on: navigationController) { return existing }

        let proxy = NavigationDelegateProxy(didShow: didShow)
        proxy.forwardee = navigationController.delegate
        navigationController.delegate = proxy
        objc_setAssociatedObject(
            navigationController,
            associationKey,
            proxy,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )

        // The slot is one KVO-compliant property, so the app replacing the delegate is
        // seen at the moment it happens. A subclass override could not do this for a
        // controller somebody else created, and the same entry point will have to serve
        // those once a library container opts in.
        proxy.observation = navigationController.observe(\.delegate, options: [.new]) { [weak proxy] navigation, change in
            guard let proxy else { return }
            let replacement = change.newValue ?? nil
            // Our own write, coming back through the observer.
            guard replacement !== proxy else { return }
            proxy.forwardee = replacement
            navigation.delegate = proxy
        }
        return proxy
    }

    @MainActor
    static func installed(on navigationController: UINavigationController) -> NavigationDelegateProxy? {
        objc_getAssociatedObject(navigationController, associationKey) as? NavigationDelegateProxy
    }

    // MARK: - Forwarding what is not implemented here

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || forwardee?.responds(to: aSelector) == true
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let forwardee, forwardee.responds(to: aSelector) { return forwardee }
        return super.forwardingTarget(for: aSelector)
    }

    // MARK: - UINavigationControllerDelegate

    @MainActor
    func navigationController(
        _ navigationController: UINavigationController,
        willShow viewController: UIViewController,
        animated: Bool
    ) {
        forwardee?.navigationController?(navigationController, willShow: viewController, animated: animated)
    }

    @MainActor
    func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        didShow()
        forwardee?.navigationController?(navigationController, didShow: viewController, animated: animated)
    }

    @MainActor
    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        forwardee?.navigationController?(
            navigationController,
            animationControllerFor: operation,
            from: fromVC,
            to: toVC
        ) ?? nil
    }

    @MainActor
    func navigationController(
        _ navigationController: UINavigationController,
        interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
    ) -> (any UIViewControllerInteractiveTransitioning)? {
        forwardee?.navigationController?(
            navigationController,
            interactionControllerFor: animationController
        ) ?? nil
    }
}
