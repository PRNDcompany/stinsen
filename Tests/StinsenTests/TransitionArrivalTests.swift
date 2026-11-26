//
//  TransitionArrivalTests.swift
//  StinsenTests
//
//  U1-B1 promise 4 (`values.md` §4): one transition at a time, and a route that is waiting
//  either arrives or fails where somebody can see it.
//
//  The host reads UIKit when a presentation returns. A screen that is there has arrived;
//  one of the library's own presentations that is not there never will; an app's that is
//  not there yet may be late, and gets `NavigationHost.transitionTimeout` before it counts
//  as failed. A failure removes the record, runs `onDismiss` once, tells the coordinator
//  why, reports through `PresentationMisuse`, and lets the queue go on.
//
//  Tests that wait for the timeout shorten it on the host rather than wait three seconds.
//
//  Some of these rest on what UIKit does the instant a push or present returns, which
//  `ArrivalMeasurementTests` measures. Where a test depends on one of those readings it
//  says so, so a failure can be traced to the reading and not to the design.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

@MainActor
final class TransitionArrivalTests: XCTestCase {

    private var asserted: [String] = []
    private var observed: [String] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?

    override func setUp() {
        super.setUp()
        asserted = []
        observed = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        // `assertionFailure` ends the process, so DEBUG's half of a report goes to a
        // recorder; `observer` is the half that release builds keep.
        PresentationMisuse.assertHandler = { [unowned self] message in self.asserted.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.observed.append(message) }
    }

    override func tearDown() {
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A coordinator that is told when a screen fails to appear.
    private func makeCoordinator() -> FailureAwareCoordinator { FailureAwareCoordinator() }

    /// A presentation that returns having shown nothing.
    private var doesNothing: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { _, _ in },
            dismiss: { _ in }
        )
    }

    /// A presentation that attaches its screen on the next run loop turn, and holds it until
    /// then — the way a presentation that means to show something later has to.
    private var attachesNextTurn: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                DispatchQueue.main.async {
                    parent.addChild(viewController)
                    parent.view.addSubview(viewController.view)
                    viewController.didMove(toParent: parent)
                }
            },
            dismiss: { viewController in
                viewController.willMove(toParent: nil)
                viewController.view.removeFromSuperview()
                viewController.removeFromParent()
            }
        )
    }

    private func animatedPush() -> AnyPresentationType {
        AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                parent.navigationController?.pushViewController(viewController, animated: true)
            },
            dismiss: { _ in }
        )
    }

    private func animatedPresent() -> AnyPresentationType {
        AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                parent.present(viewController, animated: true)
            },
            dismiss: { _ in }
        )
    }

    // MARK: - A screen that cannot arrive fails on the spot

    /// The library's own push with no navigation controller to push onto. The closure that
    /// does the push is ours and returns having done nothing, so there is nothing to wait
    /// for: the verdict is on the same call stack, not three seconds later.
    func testBuiltInPushWithNowhereToPush_failsBeforeRouteReturns() {
        let coordinator = makeCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        var dismissed = 0

        coordinator.route(.push, to: Text("nowhere"), onDismiss: { dismissed += 1 })

        // Nothing has been waited for: no run loop turn, no timeout.
        XCTAssertEqual(dismissed, 1, "onDismiss ran, and on the spot")
        XCTAssertEqual(coordinator.stack.value.count, 0, "the record is gone")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.notOnScreenAfterPresent])
        XCTAssertEqual(asserted.count, 1, "DEBUG's half: one report")
        XCTAssertEqual(observed.count, 1, "release's half: the same one")
        XCTAssertTrue(asserted.first?.contains("UINavigationController") == true,
                      "and it says what to do about it: \(asserted.first ?? "")")

        // Not a second time, whichever path comes along next.
        fixture.settle(0.3)
        coordinator.host.reconcile()
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertEqual(coordinator.failures.count, 1)
    }

    /// Two routes recorded before there was anywhere to put them, the first of which cannot
    /// go up: the second is not left waiting on it.
    func testFailureOfOneRoute_letsTheNextGoUp() {
        let coordinator = makeCoordinator()
        var firstDismissed = 0
        var secondDismissed = 0
        coordinator.route(.push, to: Text("fails"), onDismiss: { firstDismissed += 1 })
        coordinator.route(.modal, to: Text("goes up"), onDismiss: { secondDismissed += 1 })
        XCTAssertEqual(coordinator.stack.value.count, 2, "both recorded with nowhere to go yet")

        let fixture = NavlessFixture(coordinator: coordinator)
        fixture.settle(until: { fixture.base.presentedViewController != nil })

        XCTAssertNotNil(fixture.base.presentedViewController, "the second one was presented")
        XCTAssertEqual(firstDismissed, 1)
        XCTAssertEqual(secondDismissed, 0, "and is still open")
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertEqual(coordinator.failures.count, 1)
    }

    /// What the lib's awaiting `route(to:)` needs from the core: something that frees it.
    /// The core has no awaitable route of its own. The lib's (`heydealer-ios-library`,
    /// `NavigationCoordinatable+Concurrency.swift`) is a `withCheckedThrowingContinuation`
    /// resumed from the route's `onDismiss` — so a route stuck `.presenting` is an `await`
    /// that never returns. This stands in for that await: the same signal, an expectation.
    func testAnAwaiterOnTheRoute_isFreedByAFailure() async {
        let coordinator = makeCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        defer { withExtendedLifetime(fixture) {} }
        let freed = expectation(description: "the route's onDismiss ran")

        coordinator.route(.push, to: Text("nowhere"), onDismiss: { freed.fulfill() })

        await fulfillment(of: [freed], timeout: 1)
    }

    // MARK: - An app's presentation that shows nothing

    /// SwiftUI content, a closure that keeps nothing: the view controller the host built is
    /// held by nobody once the call is over, so it can never be shown. That is decidable
    /// without the timeout.
    ///
    /// Rests on the last `ARRIVAL_MEASUREMENT` (`nothing-shown-viewController-alive`): that
    /// the view controller is gone a run loop turn after the presentation returned.
    func testCustomPresentationThatDropsItsScreen_failsWithoutWaitingForTheTimeout() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        var dismissed = 0
        let started = Date()

        // Inside a pool of its own, as the caller of a real navigation is: a run loop turn
        // drains its pool, and this test body is not one.
        autoreleasepool {
            coordinator.route(doesNothing, to: Text("dropped"), onDismiss: { dismissed += 1 })
        }
        XCTAssertEqual(coordinator.stack.value.count, 1, "not judged on the same call stack: it may be late")
        coordinator.route(.push, to: Text("next"))

        fixture.settle(until: { !coordinator.failures.isEmpty }, timeout: 1.5)

        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.notOnScreenAfterPresent])
        XCTAssertLessThan(Date().timeIntervalSince(started), NavigationHost.transitionTimeout,
                          "did not wait for the timeout")
        XCTAssertEqual(dismissed, 1, "onDismiss exactly once")
        XCTAssertEqual(asserted.count, 1, "one report")
        XCTAssertEqual(observed.count, 1)

        fixture.settle(until: { fixture.navigation.viewControllers.count == 2 }, timeout: 1.5)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2, "and the next route went up")
        XCTAssertEqual(coordinator.stack.value.count, 1, "only the next route is left")
    }

    /// A screen the app supplied is held by its record, so it is not provably gone, and a
    /// presentation that returns without showing it is given the timeout like any late one.
    func testCustomPresentationThatShowsNothing_failsOnlyWhenTheTimeoutRunsOut() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.host.transitionTimeoutForTesting = 0.5
        var dismissed = 0

        coordinator.route(doesNothing, to: UIViewController(), onDismiss: { dismissed += 1 })

        fixture.settle(0.2)
        XCTAssertEqual(coordinator.stack.value.count, 1, "still waiting: it might be late")
        XCTAssertTrue(coordinator.stack.value.first?.state == .presenting)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertEqual(dismissed, 0)

        fixture.settle(until: { !coordinator.failures.isEmpty }, timeout: 2)

        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.timedOut])
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertEqual(coordinator.stack.value.count, 0, "no record left `.presenting` for good")
        XCTAssertEqual(asserted.count, 1)
    }

    /// The timeout failure also lets the queue go on, which is what `.presenting` forever
    /// used to prevent.
    func testTimeoutFailure_letsTheNextRouteGoUp() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.host.transitionTimeoutForTesting = 0.4

        coordinator.route(doesNothing, to: UIViewController())
        coordinator.route(.push, to: Text("next"))
        XCTAssertEqual(coordinator.stack.value.count, 2)

        fixture.settle(until: { fixture.navigation.viewControllers.count == 2 }, timeout: 2)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 2, "base + the route behind the failed one")
        XCTAssertEqual(coordinator.failures.count, 1)
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    // MARK: - An app's presentation that is merely late

    /// The closure that attaches on the next turn. After it returns the screen is not
    /// there, and that is not a failure: the README says the closure may take its time.
    ///
    /// This is the choice the design makes — "not there after return" waits out the timeout
    /// for an app's presentation — and the reason is this test and the 0.2s one in
    /// `NavigationCoordinatableTests`: from the outside a late closure and a closure that
    /// shows nothing look the same at the return.
    func testLateCustomPresentation_isNotAFailure() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.host.transitionTimeoutForTesting = 0.6
        var dismissed = 0

        coordinator.route(attachesNextTurn, to: Text("late"), onDismiss: { dismissed += 1 })
        XCTAssertTrue(coordinator.stack.value.first?.state == .presenting, "not there yet, not failed either")
        XCTAssertTrue(coordinator.failures.isEmpty)

        fixture.settle(until: { coordinator.stack.value.first?.state == .live }, timeout: 2)
        fixture.settle(0.8)   // past the shortened timeout

        XCTAssertTrue(coordinator.stack.value.first?.state == .live)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty)
        XCTAssertEqual(dismissed, 0)
    }

    /// Up inside a container that reports nothing, so nothing ends the transition but the
    /// watchdog. The watchdog reads UIKit before it judges: the screen is on screen, so it
    /// only releases the queue.
    func testWatchdogFindingTheScreenUp_releasesTheQueueAndFailsNothing() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.host.transitionTimeoutForTesting = 0.4
        let container = SilentContainer()
        var attached: UIViewController?

        let intoSilentContainer = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                attached = viewController
                parent.addChild(container)
                parent.view.addSubview(container.view)
                container.didMove(toParent: parent)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    container.addChild(viewController)
                    container.view.addSubview(viewController.view)
                    viewController.didMove(toParent: container)
                }
            },
            dismiss: { _ in }
        )
        coordinator.route(intoSilentContainer, to: Text("silent"))
        coordinator.route(.push, to: Text("behind it"))

        fixture.settle(until: { fixture.navigation.viewControllers.count == 2 }, timeout: 2)

        XCTAssertNotNil(attached?.parent)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2, "the queue went on after the watchdog")
        XCTAssertTrue(coordinator.failures.isEmpty, "a screen that is up did not fail")
        XCTAssertTrue(asserted.isEmpty)
        XCTAssertEqual(coordinator.stack.value.count, 2)
    }

    // MARK: - Release builds

    /// What a release build keeps: no assertion, but the log path and the coordinator's
    /// callback. `assertHandler` is empty here, which is what it is in release.
    func testReleasePath_reportsThroughTheLogHookAndTheLifecycleCallback() {
        PresentationMisuse.assertHandler = { _ in }
        let coordinator = makeCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        defer { withExtendedLifetime(fixture) {} }

        coordinator.route(.push, to: Text("nowhere"))

        XCTAssertEqual(observed.count, 1, "the log path was taken")
        XCTAssertTrue(observed.first?.contains("failed to appear") == true)
        XCTAssertEqual(coordinator.failures.count, 1, "the coordinator was told")
        XCTAssertEqual(coordinator.failures.first?.reason, .notOnScreenAfterPresent)
        XCTAssertTrue(asserted.isEmpty, "and nothing asserted")
    }

    /// The new requirement has a default, so a coordinator that does not care is untouched.
    func testACoordinatorThatIgnoresTheCallback_isUnaffected() {
        let coordinator = TestReentryCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        defer { withExtendedLifetime(fixture) {} }

        coordinator.route(.push, to: Text("nowhere"))

        XCTAssertEqual(coordinator.stack.value.count, 0)
        XCTAssertEqual(observed.count, 1)
    }

    // MARK: - One at a time, with animation

    /// Two animated pushes requested back to back. UIKit discards the second if it is
    /// issued while the first is still starting, so the second must not be handed over
    /// until the first is over. (`testDrainingPresentsOneScreenAtATime` covers the
    /// deep-link drain; this is the same promise for two routes issued while bound.)
    ///
    /// Rests on `push-animated` in `ARRIVAL_MEASUREMENT`: that the screen is in the stack
    /// as soon as the push returns.
    func testTwoAnimatedPushes_goOneAtATime() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let push = animatedPush()

        coordinator.route(push, to: Text("first"))
        coordinator.route(push, to: Text("second"))

        XCTAssertEqual(fixture.navigation.viewControllers.count, 2, "only the first was handed to UIKit")
        XCTAssertEqual(coordinator.stack.value.map(\.state), [.live, .pending],
                       "the first arrived on return; the second is waiting its turn")

        fixture.settle(until: { fixture.navigation.viewControllers.count == 3 })

        XCTAssertEqual(fixture.navigation.viewControllers.count, 3, "and the second follows")
        XCTAssertTrue(coordinator.failures.isEmpty)
    }

    func testTwoAnimatedPresents_goOneAtATime() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let present = animatedPresent()

        coordinator.route(present, to: Text("first"))
        coordinator.route(present, to: Text("second"))

        let first = fixture.base.presentedViewController
        XCTAssertNotNil(first, "the first was presented")
        XCTAssertNil(first?.presentedViewController, "the second was not handed over on top of it")
        XCTAssertEqual(coordinator.stack.value.map(\.state), [.live, .pending])

        fixture.settle(until: { first?.presentedViewController != nil })

        XCTAssertNotNil(first?.presentedViewController, "and follows once the first is over")
        XCTAssertTrue(coordinator.failures.isEmpty)
    }
}

// MARK: - Test Helpers

@MainActor
private final class FailureAwareCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<FailureAwareCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View {
        Text("Main")
    }
}

/// A window whose root is the coordinator's anchor and nothing else: no navigation
/// controller anywhere, so a push has nowhere to go.
@MainActor
private final class NavlessFixture {
    let window: UIWindow
    let base = UIViewController()

    init<T: NavigationCoordinatable>(coordinator: T) {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = base
        window.makeKeyAndVisible()
        base.loadViewIfNeeded()
        window.layoutIfNeeded()
        coordinator.host.bind(base: base)
    }

    func settle(_ duration: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(duration))
    }

    func settle(until condition: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    deinit {
        window.isHidden = true
    }
}

private final class SilentContainer: UIViewController {
    override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }
}
