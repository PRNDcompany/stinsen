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
/// in the meantime is skipped — unless the delegate in the slot is still alive, in which
/// case the one that went away is read as the borrower giving back out of order, and the
/// slot keeps its delegate (the library's animators give back from `deinit`, in the order
/// their screens are released). Assigning the proxy when nothing was borrowed changes
/// nothing.
///
/// What it cannot tell apart is an assignment of the proxy to itself by an app that never
/// borrowed anything, over a delegate the app set after the proxy was installed. That looks
/// exactly like the end of a borrow of a slot that was empty, and the proxy goes back to
/// having no delegate to forward to. The app's own delegate is then silent until the app sets
/// it again. Assign the proxy back only to end a borrow.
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
/// So a call that comes back is not forwarded again to the same place. While one of those
/// three is on its way to the delegate, the same call arriving again — same screens, same
/// operation — is the delegate handing it back, and it goes to the delegate that one
/// *replaced*: the proxy remembers it (see "Putting it back"), and it is exactly what the
/// delegate meant to reach by saving the slot before taking it. If that delegate hands the
/// call back as well, it goes one further back, and so on. When there is nobody further
/// back, or whoever there was has gone away, the call ends there: no delegate, `nil` for a
/// transition object, which UIKit reads as the default.
///
/// Each of them hears the call once, and the chain is as long as the borrows were, so it
/// cannot loop. The reconcile that follows a `didShow` belongs to the outer call and runs
/// once, never for a call that came back. The check is on the call, not on the callback
/// kind, because a delegate is allowed to navigate from inside `didShow`, and that arrives
/// as a *different* call (another screen) that has to go through like any other. Only the
/// synchronous stretch counts: once the forward has returned the call is over, and an
/// identical one later is a new navigation.
///
/// This is what lets two animators be stacked on one navigation controller
/// (`setupAnimator`, then `setupInteraction`): the second saved the proxy where it would
/// have saved the first, and its `animationControllerFor` reaches the first's through here.
/// Handing a call back to the proxy no longer costs the app's own delegate its
/// `willShow` and `didShow` either — they reach it at the end of the chain.
///
/// `interactionControllerFor` is not guarded: nothing is known to hand it back, and an
/// animator is not a call that has a screen to compare.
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
    /// The same call more than once is a delegate handing it back, and how many times says
    /// how far back along `replaced` it goes.
    private var inFlight: [InFlight] = []

    /// Who a call goes to, and whether it is on its way back from a delegate.
    private struct Destination {
        let delegate: (any UINavigationControllerDelegate)?
        /// A call that came back to the proxy. It is not a new navigation, so what the proxy
        /// does once per navigation (the reconcile) is not done for it.
        let isBounce: Bool
    }

    /// Where `call` goes. Pair every call with `end()`, bounced or not: how deep a bounce is
    /// is read off how many of the same call are open.
    private func begin(_ call: InFlight) -> Destination {
        let depth = inFlight.filter { $0 == call }.count
        inFlight.append(call)
        guard depth > 0 else { return Destination(delegate: forwardee, isBounce: false) }
        return Destination(delegate: replacedDelegate(behind: depth), isBounce: true)
    }

    /// The delegate `depth` steps back from the one being forwarded to: the first is what
    /// `forwardee` replaced, the second is what that replaced, and so on. A delegate that
    /// has gone away is not a step; there is nobody there to hand a call to. Past the end,
    /// or at a point where there was no delegate at all, there is nobody.
    private func replacedDelegate(behind depth: Int) -> (any UINavigationControllerDelegate)? {
        var remaining = depth
        for entry in replaced.reversed() where !entry.isGone {
            remaining -= 1
            if remaining == 0 { return entry.wasNone ? nil : entry.delegate }
        }
        return nil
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
    ///
    /// The exception is a most recent one that has already gone away while the delegate
    /// forwarded to now is alive. Borrows are not always given back last-first: the library's
    /// animators give theirs back from `deinit`, in whatever order their screens are released,
    /// so a borrower lower down can finish before the one above it. The one that went away is
    /// the likelier one to be handing the slot back — it cannot be answered for any more —
    /// and the delegate in the slot is not done. So only the record of the one that went away
    /// is dropped, and the delegate in the slot stays; skipping past it to an older record
    /// would cut off the delegate still forwarded to, and then the app's own.
    private func goBackToWhatWasReplaced() {
        // Nothing was borrowed, so there is nothing to give back.
        guard !replaced.isEmpty else { return }
        while let last = replaced.popLast() {
            if last.isGone {
                if forwardee != nil { return }
                continue
            }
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
        let destination = begin(InFlight(kind: .willShow, screens: [ObjectIdentifier(viewController)], detail: animated ? 1 : 0))
        defer { end() }
        destination.delegate?.navigationController?(navigationController, willShow: viewController, animated: animated)
    }

    @MainActor
    func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        // Before `didShow()`, not after: the reconcile belongs to the outer call, and a
        // call handed back to us must not run it a second time.
        let destination = begin(InFlight(kind: .didShow, screens: [ObjectIdentifier(viewController)], detail: animated ? 1 : 0))
        defer { end() }
        if !destination.isBounce { didShow() }
        destination.delegate?.navigationController?(navigationController, didShow: viewController, animated: animated)
    }

    @MainActor
    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        let destination = begin(InFlight(
            kind: .animationController,
            screens: [ObjectIdentifier(fromVC), ObjectIdentifier(toVC)],
            detail: operation.rawValue
        ))
        defer { end() }
        return destination.delegate?.navigationController?(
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
