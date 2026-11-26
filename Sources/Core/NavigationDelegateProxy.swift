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
/// ### Putting it back
///
/// The proxy is what `delegate` reads back as, so an app that borrows the slot saves the
/// proxy (`previous = nav.delegate`), sets its own delegate, and later sets `previous`
/// again. From the outside that is the proxy being assigned to its own slot, which is not
/// how an app drops a delegate on purpose — it is the end of a borrow. So the proxy
/// remembers what it was forwarding to each time a delegate replaces it, and when it is
/// assigned again it goes back to the one it remembered. Without that the borrower's
/// delegate would stay forwarded to for good, still picking the transitions after the
/// borrower believed it had left.
///
/// The memory is a stack of weak references, in step with how borrows nest: the last one
/// to take the slot is the first to give it back. A remembered delegate that has gone away
/// in the meantime is skipped. Assigning the proxy when nothing was borrowed changes
/// nothing.
///
/// - Note: The proxy is installed only on containers Stinsen creates itself. A container an
///   app or a library made is never touched; it is brought up to date on the next
///   navigation call or lifecycle signal, as before.
///
/// ### Handed back to itself
///
/// `navigationController.delegate` reads back as the proxy, not as the app's delegate. A
/// library that saves it to chain to later (`previous = nav.delegate`, then sets itself and
/// forwards to `previous`) forwards to the proxy, which forwards to the library: a loop.
/// The animators in the library's `AnimatorTransition` do exactly this for `willShow`,
/// `didShow` and, in the interactive one, `animationControllerFor`.
///
/// So the proxy does not forward a call it is already forwarding. While one of those three
/// is on its way to the delegate, the same call arriving again — same screens, same
/// operation — returns at once: no second forward, no second `didShow` reconcile, and the
/// delegate that bounced it hears it once. The check is on the call, not on the callback
/// kind, because a delegate is allowed to navigate from inside `didShow`, and that arrives
/// as a *different* call (another screen) that has to go through like any other. Only the
/// synchronous stretch counts: once the forward has returned the call is over, and an
/// identical one later is a new navigation.
///
/// `interactionControllerFor` is not guarded: nothing is known to hand it back, and an
/// animator is not a call that has a screen to compare.
///
/// What the guard costs: a bounced call is dropped, not passed on, so whatever the library
/// meant to reach behind the proxy does not hear it. Without the proxy, `previousDelegate`
/// would have been the app's own delegate and would have received `willShow` and `didShow`.
/// And when two animators are stacked on one navigation controller (`setupAnimator`, then
/// `setupInteraction`), the second saves the proxy where it would have saved the first
/// animator, so its `animationControllerFor` bounce ends in `nil` and the first animator's
/// transition is not used. The loop is gone and that degradation is the price; passing a
/// bounced call on to the delegate the borrower replaced would remove it.
final class NavigationDelegateProxy: NSObject, UINavigationControllerDelegate {

    /// Weak, as `UINavigationController.delegate` itself is: the app owns its delegate.
    private weak var forwardee: (any UINavigationControllerDelegate)?

    /// What to do once UIKit has finished a push or a pop.
    private let didShow: @MainActor () -> Void

    private var observation: NSKeyValueObservation?

    /// What `forwardee` was before each delegate that replaced it, oldest first.
    private var replaced: [Replaced] = []

    /// One delegate the proxy used to forward to. Weak, for the same reason `forwardee` is.
    private struct Replaced {
        weak var delegate: (any UINavigationControllerDelegate)?
        /// There was no delegate at all. Distinct from one that has since gone away, because
        /// going back to "no delegate" is a result, and going back to a dead one is not.
        let wasNone: Bool

        var isGone: Bool { !wasNone && delegate == nil }
    }

    /// True while the proxy is putting itself back in the slot, so that its own write
    /// coming back through the observer is not read as somebody assigning the proxy.
    private var isPuttingItselfBack = false

    /// A call being forwarded to the delegate right now. Two are equal when a delegate
    /// handing the call back would be handing back this one.
    private struct InFlight: Equatable {
        enum Kind { case willShow, didShow, animationController }
        let kind: Kind
        let screens: [ObjectIdentifier]
        /// `animated`, or the operation — whatever else is part of the call.
        let detail: Int
    }

    /// Calls being forwarded, innermost last. More than one is legitimate: a delegate that
    /// navigates from inside `didShow` starts another call before the first has returned.
    private var inFlight: [InFlight] = []

    /// Whether `call` may be forwarded. `false` means it is already on its way, and what is
    /// arriving is the delegate handing it back to the proxy. Pair every `true` with `end()`.
    private func begin(_ call: InFlight) -> Bool {
        guard !inFlight.contains(call) else { return false }
        inFlight.append(call)
        return true
    }

    private func end() {
        inFlight.removeLast()
    }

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
            // Our own write, coming back through the observer.
            guard !proxy.isPuttingItselfBack else { return }
            let replacement = change.newValue ?? nil
            if replacement === proxy {
                // Somebody handed back the proxy they saved: the borrow is over.
                proxy.goBackToWhatWasReplaced()
                return
            }
            proxy.remember(thenForwardTo: replacement)
            proxy.isPuttingItselfBack = true
            navigation.delegate = proxy
            proxy.isPuttingItselfBack = false
        }
        return proxy
    }

    /// Forwards to `delegate` from now on, and keeps what it was forwarding to for when the
    /// proxy is handed back.
    private func remember(thenForwardTo delegate: (any UINavigationControllerDelegate)?) {
        // The same delegate set again (an app that assigns itself on every appearance) is
        // not a new borrow, and recording it would only grow the stack.
        let isSameAgain = delegate != nil && delegate === forwardee
        if !isSameAgain {
            replaced.removeAll { $0.isGone }
            replaced.append(Replaced(delegate: forwardee, wasNone: forwardee == nil))
        }
        forwardee = delegate
    }

    /// Forwards to the delegate that was replaced most recently and is still around.
    private func goBackToWhatWasReplaced() {
        // Nothing was borrowed, so there is nothing to give back.
        guard !replaced.isEmpty else { return }
        while let last = replaced.popLast() {
            if last.isGone { continue }
            forwardee = last.delegate
            return
        }
        // Everything it could go back to has gone away, which reads the same as the weak
        // `delegate` of a controller whose delegate was released.
        forwardee = nil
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
        guard begin(InFlight(kind: .willShow, screens: [ObjectIdentifier(viewController)], detail: animated ? 1 : 0)) else { return }
        defer { end() }
        forwardee?.navigationController?(navigationController, willShow: viewController, animated: animated)
    }

    @MainActor
    func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        // Before `didShow()`, not after: the reconcile belongs to the outer call, and a
        // call handed back to us must not run it a second time.
        guard begin(InFlight(kind: .didShow, screens: [ObjectIdentifier(viewController)], detail: animated ? 1 : 0)) else { return }
        defer { end() }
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
        guard begin(InFlight(
            kind: .animationController,
            screens: [ObjectIdentifier(fromVC), ObjectIdentifier(toVC)],
            detail: operation.rawValue
        )) else { return nil }
        defer { end() }
        return forwardee?.navigationController?(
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
