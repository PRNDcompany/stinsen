//
//  NavigationDelegateProxyTests.swift
//  StinsenTests
//
//  Handing the proxy back. `navigationController.delegate` reads as the proxy, so a library
//  that borrows the slot (a custom transition, say) saves the proxy, sets its own
//  delegate, and sets the saved proxy again when it is done. The proxy has to read that as
//  the end of the borrow: whoever it forwarded to before gets the callbacks again, and the
//  borrower gets none.
//
//  These need no window and no transition. The proxy is asked directly, through the slot,
//  the same way UIKit asks it.
//

import XCTest
import UIKit
@testable import Stinsen

@MainActor
final class NavigationDelegateProxyTests: XCTestCase {

    private var navigation: UINavigationController!
    private var screen: UIViewController!
    private var proxyDidShowCount = 0

    override func setUp() {
        super.setUp()
        screen = UIViewController()
        navigation = UINavigationController(rootViewController: screen)
        proxyDidShowCount = 0
    }

    override func tearDown() {
        navigation = nil
        screen = nil
        super.tearDown()
    }

    /// Puts a proxy in the slot over `app`, as Stinsen does to a container it made.
    @discardableResult
    private func installProxy(over app: (any UINavigationControllerDelegate)? = nil) -> NavigationDelegateProxy {
        navigation.delegate = app
        return NavigationDelegateProxy.install(on: navigation) { [unowned self] in proxyDidShowCount += 1 }
    }

    /// What UIKit does after a push, and then asks which transition to run, through
    /// whatever is in the slot.
    private func showAScreen() -> (any UIViewControllerAnimatedTransitioning)? {
        let next = UIViewController()
        navigation.delegate?.navigationController?(navigation, willShow: next, animated: false)
        let animator = navigation.delegate?.navigationController?(
            navigation, animationControllerFor: .push, from: screen, to: next
        ) ?? nil
        navigation.delegate?.navigationController?(navigation, didShow: next, animated: false)
        return animator
    }

    // MARK: - The shape of AnimatorTransition

    /// `previous = nav.delegate`, set its own, later `nav.delegate = previous`.
    func testHandingBackTheSavedProxy_sendsTheCallbacksBackToTheAppDelegate() {
        let app = RecordingDelegate()
        let proxy = installProxy(over: app)

        let previous = navigation.delegate
        XCTAssertTrue(previous === proxy, "the slot reads as the proxy, which is why this has to work")
        let borrower = RecordingDelegate()
        navigation.delegate = borrower

        XCTAssertTrue(navigation.delegate === proxy, "the proxy goes back in the slot")
        XCTAssertTrue(showAScreen() === borrower.animator, "while borrowed, the borrower picks the transition")
        XCTAssertEqual(borrower.didShowCount, 1)
        XCTAssertEqual(app.didShowCount, 0)

        navigation.delegate = previous

        XCTAssertTrue(navigation.delegate === proxy)
        XCTAssertTrue(showAScreen() === app.animator, "the transition is the app's again")
        XCTAssertEqual(app.didShowCount, 1, "the app hears again")
        XCTAssertEqual(app.willShowCount, 1)
        XCTAssertEqual(borrower.didShowCount, 1, "the borrower hears nothing more")
        XCTAssertEqual(borrower.willShowCount, 1)
        XCTAssertEqual(borrower.animationQueries, 1)
        XCTAssertEqual(proxyDidShowCount, 2, "and the proxy kept doing its own job throughout")
    }

    func testHandingBackTheSavedProxy_whenThereWasNoAppDelegate_leavesNobodyForwardedTo() {
        let proxy = installProxy()
        let previous = navigation.delegate
        XCTAssertTrue(previous === proxy)
        let borrower = RecordingDelegate()
        navigation.delegate = borrower

        navigation.delegate = previous

        XCTAssertNil(showAScreen(), "no transition of anybody's")
        XCTAssertEqual(borrower.didShowCount, 0, "going back to nothing is going back")
        XCTAssertEqual(proxyDidShowCount, 1)
    }

    /// Two borrowers, the second inside the first. Each gives back what it took.
    func testBorrowsThatNest_areGivenBackLastFirst() {
        let app = RecordingDelegate()
        let proxy = installProxy(over: app)
        let outer = RecordingDelegate()
        let inner = RecordingDelegate()

        let savedByOuter = navigation.delegate
        navigation.delegate = outer
        let savedByInner = navigation.delegate
        navigation.delegate = inner
        XCTAssertTrue(savedByOuter === proxy && savedByInner === proxy)

        _ = showAScreen()
        XCTAssertEqual(inner.didShowCount, 1)

        navigation.delegate = savedByInner
        _ = showAScreen()
        XCTAssertEqual(outer.didShowCount, 1, "the inner borrower left: the outer one is back")
        XCTAssertEqual(inner.didShowCount, 1)
        XCTAssertEqual(app.didShowCount, 0)

        navigation.delegate = savedByOuter
        _ = showAScreen()
        XCTAssertEqual(app.didShowCount, 1, "the outer borrower left: the app is back")
        XCTAssertEqual(outer.didShowCount, 1)
        XCTAssertEqual(inner.didShowCount, 1)
    }

    // MARK: - What is not a hand back

    /// The proxy being assigned when nothing was borrowed is not a borrow ending.
    func testAssigningTheProxyWhenNothingWasBorrowed_changesNothing() {
        let app = RecordingDelegate()
        installProxy(over: app)

        navigation.delegate = navigation.delegate

        _ = showAScreen()
        XCTAssertEqual(app.didShowCount, 1)
    }

    /// A delegate that sets itself on every appearance is not a stack of borrows: one
    /// hand back is enough to go to what was there before it.
    func testSettingTheSameDelegateAgain_isOneBorrow() {
        let app = RecordingDelegate()
        let proxy = installProxy(over: app)
        let borrower = RecordingDelegate()

        navigation.delegate = borrower
        navigation.delegate = borrower
        navigation.delegate = borrower
        navigation.delegate = proxy

        _ = showAScreen()
        XCTAssertEqual(app.didShowCount, 1)
        XCTAssertEqual(borrower.didShowCount, 0)
    }

    /// An app that replaces its delegate for good, with nobody handing anything back, keeps
    /// the behaviour it had: the newest one is forwarded to and the older ones hear nothing.
    func testReplacingTheDelegateForGood_stillForwardsOnlyToTheNewest() {
        let first = RecordingDelegate()
        installProxy(over: first)
        let second = RecordingDelegate()

        navigation.delegate = second

        _ = showAScreen()
        XCTAssertEqual(first.didShowCount, 0)
        XCTAssertEqual(second.didShowCount, 1)
    }

    // MARK: - Delegates that went away

    /// The proxy holds its delegates weakly, as UIKit does. With nobody alive in the slot, one
    /// that is gone by the time the borrow ends is skipped, and the one before it is the one
    /// that comes back.
    func testHandingBack_skipsADelegateThatWentAway_whenNobodyAliveIsInTheSlot() {
        let app = RecordingDelegate()
        let proxy = installProxy(over: app)
        let saved = navigation.delegate
        XCTAssertTrue(saved === proxy)
        let outer = RecordingDelegate()
        navigation.delegate = outer

        // app, then outer, then `middle`, then `last` on top; `middle` and `last` are both
        // released, so the slot has nobody alive in it when the borrow ends.
        weak var vanishingMiddle: RecordingDelegate?
        weak var vanishingLast: RecordingDelegate?
        autoreleasepool {
            let middle = RecordingDelegate()
            let last = RecordingDelegate()
            vanishingMiddle = middle
            vanishingLast = last
            navigation.delegate = middle
            navigation.delegate = last
        }
        XCTAssertNil(vanishingMiddle, "the delegates this test is about are really gone")
        XCTAssertNil(vanishingLast)

        navigation.delegate = saved
        _ = showAScreen()
        XCTAssertEqual(outer.didShowCount, 1, "`middle` was skipped, so it is `outer` that is back")

        navigation.delegate = saved
        _ = showAScreen()
        XCTAssertEqual(app.didShowCount, 1)
        XCTAssertEqual(outer.didShowCount, 1)
    }

    /// What the library's animators do: they give the slot back from `deinit`, in the order
    /// their screens are released, which is not the order they took it. Two stacked
    /// animators, the lower one released first: its give-back arrives when it is already
    /// gone, and the upper one is still in the slot and is not done.
    func testHandingBack_outOfOrder_lowerBorrowerFirst_keepsTheDelegateInTheSlot() {
        let app = RecordingDelegate()
        let proxy = installProxy(over: app)
        let saved = navigation.delegate
        XCTAssertTrue(saved === proxy)
        let upper = RecordingDelegate()
        weak var vanishingLower: RecordingDelegate?
        autoreleasepool {
            let lower = RecordingDelegate()
            vanishingLower = lower
            navigation.delegate = lower
            navigation.delegate = upper
        }
        XCTAssertNil(vanishingLower)

        navigation.delegate = saved   // the lower one's, arriving after it is gone
        _ = showAScreen()
        XCTAssertEqual(upper.didShowCount, 1, "the upper one is still the one in the slot")
        XCTAssertEqual(app.didShowCount, 0)

        navigation.delegate = saved   // the upper one's
        _ = showAScreen()
        XCTAssertEqual(app.didShowCount, 1, "and when it is done the app is back")
        XCTAssertEqual(upper.didShowCount, 1)
    }

    /// The shape `popToRoot` over two animator screens makes (a screen released before the one
    /// above it), with the app's delegate set after the proxy went in, which is the state
    /// `navigationController()` leaves a coordinator's controller in. The app's delegate must
    /// still be what the slot ends up forwarding to.
    func testHandingBack_outOfOrder_overAnAppDelegateSetAfterInstall_endsAtTheAppDelegate() {
        let proxy = installProxy()
        let saved = navigation.delegate
        XCTAssertTrue(saved === proxy)
        let app = RecordingDelegate()
        navigation.delegate = app
        let upper = RecordingDelegate()
        weak var vanishingLower: RecordingDelegate?
        autoreleasepool {
            let lower = RecordingDelegate()
            vanishingLower = lower
            navigation.delegate = lower
            navigation.delegate = upper
        }
        XCTAssertNil(vanishingLower)

        navigation.delegate = saved   // the lower one's, after it is gone
        navigation.delegate = saved   // the upper one's

        _ = showAScreen()
        XCTAssertEqual(app.didShowCount, 1, "the app's delegate was not cut off")
        XCTAssertEqual(upper.didShowCount, 0)
    }

    /// With the app's delegate set after install, the proxy assigned to itself by somebody who
    /// borrowed nothing is indistinguishable from a borrow of an empty slot ending. Pins
    /// today's behaviour, not a promise: nothing is forwarded to afterwards. The class
    /// comment says so.
    func testAssigningTheProxyToItself_overADelegateSetAfterInstall_CurrentBehavior_endsForwardingToIt() {
        installProxy()
        let app = RecordingDelegate()
        navigation.delegate = app

        navigation.delegate = navigation.delegate

        XCTAssertNil(showAScreen())
        XCTAssertEqual(app.didShowCount, 0, "the limit: it reads as the end of a borrow of nothing")
        XCTAssertEqual(proxyDidShowCount, 1, "the proxy still does its own job")
    }

    /// What it could go back to went away, but the delegate the borrower left in the slot is
    /// alive: the one that went away is read as the one giving back, and the slot keeps what
    /// it has.
    func testHandingBack_whenWhatItCouldGoBackToWentAway_butTheSlotsDelegateIsAlive_keepsIt() {
        var app: RecordingDelegate? = RecordingDelegate()
        let proxy = installProxy(over: app)
        let saved = navigation.delegate
        XCTAssertTrue(saved === proxy)
        let borrower = RecordingDelegate()
        navigation.delegate = borrower

        app = nil
        navigation.delegate = saved

        _ = showAScreen()
        XCTAssertEqual(borrower.didShowCount, 1, "the one alive in the slot is not dropped")
        XCTAssertEqual(proxyDidShowCount, 1)
    }

    /// Both the delegate the proxy replaced and the one that replaced it are gone, so there is
    /// nobody to forward to. Setting a delegate to `nil` is not enough to make one gone: the
    /// slot is observed with KVO, and the change dictionary UIKit hands the observer keeps the
    /// new delegate alive until the enclosing pool drains. They are made and dropped inside
    /// `autoreleasepool`, as the other tests here do, and the weak references say they went.
    func testHandingBack_whenEverythingItCouldGoBackToWentAway_forwardsToNobody() {
        weak var vanishingApp: RecordingDelegate?
        weak var vanishingBorrower: RecordingDelegate?
        autoreleasepool {
            let app = RecordingDelegate()
            vanishingApp = app
            installProxy(over: app)
            let borrower = RecordingDelegate()
            vanishingBorrower = borrower
            navigation.delegate = borrower
        }
        XCTAssertNil(vanishingApp, "the delegates this test is about are really gone")
        XCTAssertNil(vanishingBorrower)

        let saved = navigation.delegate
        XCTAssertTrue(saved === NavigationDelegateProxy.installed(on: navigation))
        navigation.delegate = saved

        XCTAssertNil(showAScreen())
        XCTAssertEqual(proxyDidShowCount, 1)
    }

    // MARK: - A delegate that hands the call back to the proxy

    /// What the library's animators do: `previousDelegate = nav.delegate` (the proxy), set
    /// themselves, and pass `willShow`, `didShow` and `animationControllerFor` on to
    /// `previousDelegate`. The proxy forwards to the animator and the animator forwards to
    /// the proxy. Without a guard that is a stack overflow on the first push.
    func testADelegateHandingCallsBackToTheProxy_endsWithoutRecursion_andIsToldOnce() {
        let proxy = installProxy()
        let bouncer = BouncingDelegate()
        bouncer.previous = navigation.delegate
        XCTAssertTrue(bouncer.previous === proxy, "saved the proxy, as the animators do")
        navigation.delegate = bouncer

        let animator = showAScreen()

        XCTAssertNil(animator, "the bounced query returns nothing rather than looping")
        XCTAssertEqual(bouncer.willShowCount, 1)
        XCTAssertEqual(bouncer.didShowCount, 1)
        XCTAssertEqual(bouncer.animationQueries, 1)
        XCTAssertEqual(proxyDidShowCount, 1, "the reconcile belongs to the outer call, and runs once")
    }

    /// The guard is over once the call returns: the next navigation is a new call.
    func testTheGuardEndsWithTheCall_soTheNextNavigationIsForwardedAgain() {
        let proxy = installProxy()
        let bouncer = BouncingDelegate()
        bouncer.previous = navigation.delegate
        XCTAssertTrue(bouncer.previous === proxy)
        navigation.delegate = bouncer

        _ = showAScreen()
        _ = showAScreen()

        XCTAssertEqual(bouncer.didShowCount, 2)
        XCTAssertEqual(bouncer.willShowCount, 2)
        XCTAssertEqual(bouncer.animationQueries, 2)
        XCTAssertEqual(proxyDidShowCount, 2)
    }

    /// The borrow ends the usual way after a bounce: handing the saved proxy back sends the
    /// callbacks to the app's delegate again.
    func testAfterABounce_handingTheProxyBack_returnsTheCallbacksToTheApp() {
        let app = RecordingDelegate()
        let proxy = installProxy(over: app)
        let bouncer = BouncingDelegate()
        let saved = navigation.delegate
        XCTAssertTrue(saved === proxy)
        bouncer.previous = saved
        navigation.delegate = bouncer
        _ = showAScreen()

        navigation.delegate = saved
        _ = showAScreen()

        XCTAssertEqual(bouncer.didShowCount, 1, "nothing more for the borrower")
        XCTAssertEqual(app.didShowCount, 2, "the bounce during the borrow reached the app too, then the app got the next show directly")
        XCTAssertEqual(proxyDidShowCount, 2)
    }

    // MARK: - A bounce goes to the delegate that was replaced

    /// What the animators now get instead of `nil`: the call they handed back to the proxy
    /// reaches the delegate they replaced, so the app still hears `willShow` and `didShow`
    /// and still supplies the transition.
    func testABounce_goesToTheDelegateTheBouncerReplaced() {
        let app = RecordingDelegate()
        installProxy(over: app)
        let bouncer = BouncingDelegate()
        bouncer.previous = navigation.delegate
        navigation.delegate = bouncer

        let animator = showAScreen()

        XCTAssertTrue(animator === app.animator, "the app's transition, not the default")
        XCTAssertEqual(bouncer.willShowCount, 1)
        XCTAssertEqual(bouncer.didShowCount, 1)
        XCTAssertEqual(bouncer.animationQueries, 1)
        XCTAssertEqual(app.willShowCount, 1, "and the app hears it, once")
        XCTAssertEqual(app.didShowCount, 1)
        XCTAssertEqual(app.animationQueries, 1)
        XCTAssertEqual(proxyDidShowCount, 1, "the reconcile belongs to the outer call, and runs once")
    }

    /// Two animators stacked on one controller: the app's delegate A, then B saving the proxy
    /// and taking the slot, then C doing the same. UIKit asks the proxy, which asks C; C
    /// hands the call back and it goes to B; B hands it back and it reaches A. Each of them
    /// hears it once, and nothing recurses.
    func testTwoBouncers_theCallReachesCThenBThenA_onceEach() {
        let app = RecordingDelegate()
        installProxy(over: app)
        let first = BouncingDelegate()
        first.previous = navigation.delegate
        navigation.delegate = first
        let second = BouncingDelegate()
        second.previous = navigation.delegate
        navigation.delegate = second

        let animator = showAScreen()

        XCTAssertTrue(animator === app.animator, "A's transition came back through both")
        XCTAssertEqual(second.animationQueries, 1)
        XCTAssertEqual(first.animationQueries, 1)
        XCTAssertEqual(app.animationQueries, 1)
        XCTAssertEqual([second.willShowCount, first.willShowCount, app.willShowCount], [1, 1, 1])
        XCTAssertEqual([second.didShowCount, first.didShowCount, app.didShowCount], [1, 1, 1])
        XCTAssertEqual(proxyDidShowCount, 1, "one navigation, one reconcile, however far the call went back")
    }

    /// The chain is as long as the borrows were. With no app delegate under them, the call
    /// ends at the first borrower and a transition object comes back as `nil`.
    func testTwoBouncers_withNoAppDelegateUnderThem_endAtTheFirst_withNil() {
        installProxy()
        let first = BouncingDelegate()
        first.previous = navigation.delegate
        navigation.delegate = first
        let second = BouncingDelegate()
        second.previous = navigation.delegate
        navigation.delegate = second

        let animator = showAScreen()

        XCTAssertNil(animator)
        XCTAssertEqual([second.willShowCount, first.willShowCount], [1, 1])
        XCTAssertEqual([second.didShowCount, first.didShowCount], [1, 1])
        XCTAssertEqual([second.animationQueries, first.animationQueries], [1, 1])
        XCTAssertEqual(proxyDidShowCount, 1)
    }

    /// A delegate that was replaced and has since gone away is not somebody to hand the
    /// call to; the one before it is.
    func testABounce_skipsAReplacedDelegateThatWentAway() {
        let app = RecordingDelegate()
        installProxy(over: app)
        var first: BouncingDelegate? = BouncingDelegate()
        first?.previous = navigation.delegate
        navigation.delegate = first
        let second = BouncingDelegate()
        second.previous = navigation.delegate
        navigation.delegate = second
        first = nil

        let animator = showAScreen()

        XCTAssertTrue(animator === app.animator)
        XCTAssertEqual(second.animationQueries, 1)
        XCTAssertEqual(app.animationQueries, 1)
        XCTAssertEqual(app.didShowCount, 1)
    }

    /// A delegate may navigate from inside `didShow`. That arrives as a different call, and a
    /// guard that dropped it would lose the second navigation's reconcile and its callbacks.
    func testANavigationStartedInsideDidShow_isNotMistakenForABounce() {
        installProxy()
        let delegate = ReenteringDelegate()
        navigation.delegate = delegate

        _ = showAScreen()

        XCTAssertEqual(delegate.didShowCount, 2, "the outer call and the one it started")
        XCTAssertEqual(proxyDidShowCount, 2, "each gets its own reconcile")
    }
}

// MARK: - Test Helpers

/// What an app's navigation delegate looks like: counts what it is told and supplies its
/// own transition.
@MainActor
private final class RecordingDelegate: NSObject, UINavigationControllerDelegate {
    private(set) var willShowCount = 0
    private(set) var didShowCount = 0
    private(set) var animationQueries = 0
    let animator = StubAnimator()

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        willShowCount += 1
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        didShowCount += 1
    }

    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        animationQueries += 1
        return animator
    }
}

/// A library's animator, as far as the proxy can tell: it saved whatever was in the slot
/// when it took it over (the proxy), and hands every call it is given back to it.
@MainActor
private final class BouncingDelegate: NSObject, UINavigationControllerDelegate {
    var previous: (any UINavigationControllerDelegate)?
    private(set) var willShowCount = 0
    private(set) var didShowCount = 0
    private(set) var animationQueries = 0

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        willShowCount += 1
        previous?.navigationController?(navigationController, willShow: viewController, animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        didShowCount += 1
        previous?.navigationController?(navigationController, didShow: viewController, animated: animated)
    }

    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        animationQueries += 1
        return previous?.navigationController?(navigationController, animationControllerFor: operation, from: fromVC, to: toVC) ?? nil
    }
}

/// A delegate that navigates from inside `didShow`, once.
@MainActor
private final class ReenteringDelegate: NSObject, UINavigationControllerDelegate {
    private let nested = UIViewController()
    private(set) var didShowCount = 0

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        didShowCount += 1
        guard viewController !== nested else { return }
        navigationController.delegate?.navigationController?(navigationController, didShow: nested, animated: false)
    }
}

@MainActor
private final class StubAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.05 }
    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {}
}
