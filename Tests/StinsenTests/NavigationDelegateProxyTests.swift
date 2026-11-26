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

    /// The proxy holds its delegates weakly, as UIKit does. One that is gone by the time the
    /// borrow ends is skipped, and the one before it is the one that comes back.
    func testHandingBack_skipsADelegateThatWentAway() {
        let app = RecordingDelegate()
        let proxy = installProxy(over: app)
        let saved = navigation.delegate
        XCTAssertTrue(saved === proxy)
        let outer = RecordingDelegate()
        let last = RecordingDelegate()
        navigation.delegate = outer

        // app, then outer, then `middle`, then `last` on top; `middle` is released while
        // `last` still holds the slot.
        weak var vanishing: RecordingDelegate?
        autoreleasepool {
            let middle = RecordingDelegate()
            vanishing = middle
            navigation.delegate = middle
            navigation.delegate = last
        }
        XCTAssertNil(vanishing, "the delegate this test is about is really gone")

        navigation.delegate = saved
        _ = showAScreen()
        XCTAssertEqual(outer.didShowCount, 1, "`middle` was skipped, so it is `outer` that is back")
        XCTAssertEqual(last.didShowCount, 0)

        navigation.delegate = saved
        _ = showAScreen()
        XCTAssertEqual(app.didShowCount, 1)
        XCTAssertEqual(outer.didShowCount, 1)
    }

    func testHandingBack_whenEverythingItCouldGoBackToWentAway_forwardsToNobody() {
        var app: RecordingDelegate? = RecordingDelegate()
        let proxy = installProxy(over: app)
        let saved = navigation.delegate
        XCTAssertTrue(saved === proxy)
        let borrower = RecordingDelegate()
        navigation.delegate = borrower

        app = nil
        navigation.delegate = saved

        XCTAssertNil(showAScreen())
        XCTAssertEqual(borrower.didShowCount, 0)
        XCTAssertEqual(proxyDidShowCount, 1)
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

@MainActor
private final class StubAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.05 }
    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {}
}
