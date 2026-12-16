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
//  `testTwoAnimatedPresents_goOneAtATime` moved, body unchanged, to
//  `Examples/App/HostedTests/TransitionArrivalTests.swift`: it waits for a present transition
//  to finish, which a bare XCTest host never does.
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
        DeferredMisuseReportLifetime.begin()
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
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A coordinator that is told when a screen fails to appear.
    private func makeCoordinator() -> FailureAwareCoordinator {
        let coordinator = FailureAwareCoordinator()
        DeferredMisuseReportLifetime.register(coordinator.host)
        return coordinator
    }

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

    // MARK: - A screen that cannot arrive fails on the spot

    /// The library's own push with no navigation controller to push onto. The closure that
    /// does the push is ours and returns having done nothing, so there is nothing to wait
    /// for: the verdict is reached at once, and carried out on the next run loop turn, not
    /// three seconds later and not inside `route(...)` — a caller that has just been handed
    /// a child coordinator is still using it on that call stack.
    func testBuiltInPushWithNowhereToPush_failsOnTheTurnAfterRouteReturns() {
        let coordinator = makeCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        var dismissed = 0
        let dismissedRan = expectation(description: "dismissed: the route's onDismiss ran")

        coordinator.route(.push, to: Text("nowhere"), onDismiss: { dismissed += 1; if dismissed == 1 { dismissedRan.fulfill() } })

        // Inside the call, and on the same call stack after it: nothing has been taken back.
        XCTAssertEqual(dismissed, 0, "route(...) returned before anything was torn down")
        XCTAssertEqual(coordinator.stack.value.count, 1, "the record is still on the books")
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty)

        wait(for: [dismissedRan], timeout: 3)

        XCTAssertEqual(dismissed, 1, "onDismiss ran, and without waiting for the timeout")
        XCTAssertEqual(coordinator.stack.value.count, 0, "the record is gone")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer])
        XCTAssertEqual(asserted.count, 1, "DEBUG's half: one report")
        XCTAssertEqual(observed.count, 1, "release's half: the same one")
        XCTAssertTrue(asserted.first?.contains("UINavigationController") == true,
                      "and it says what to do about it: \(asserted.first ?? "")")

        // Not a second time, whichever path comes along next.
        // No navigation container to arrive on, so the route behind the failed one is a modal, and the anchor
        // presenting it is what shows it went up (a bare host never reports the present as over).
        coordinator.route(.modal, to: Text("sentinel"))
        awaitObserved("the sentinel modal is put up behind the failed route", timeout: 3, until: { fixture.base.presentedViewController != nil })
        coordinator.host.reconcile()
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertEqual(coordinator.failures.count, 1)
    }

    /// The reason the failure waits for a turn. A child coordinator handed back by
    /// `route(...)` is routed onto by the caller, on the same call stack; a failure carried
    /// out inside `route(...)` had already emptied that child's host by then, so the route
    /// chained onto it was recorded on a flow nobody would ever tear down and its `onDismiss`
    /// never ran.
    func testFailedPush_takesARouteChainedOntoTheReturnedChildWithIt() throws {
        let coordinator = TestNavigationCoordinator()
        DeferredMisuseReportLifetime.register(coordinator.host)
        let fixture = NavlessFixture(coordinator: coordinator)
        var flowDismissed = 0
        let flowDismissedRan = expectation(description: "flowDismissed: the route's onDismiss ran")
        var stepDismissed = 0

        let flow = try XCTUnwrap(
            coordinator.route(to: \.childCoordinator, onDismiss: { flowDismissed += 1; if flowDismissed == 1 { flowDismissedRan.fulfill() } })
                .unwrap(TestChildCoordinator.self)
        )
        flow.route(.push, to: Text("step2"), onDismiss: { stepDismissed += 1 })

        XCTAssertNotNil(flow.parent, "the child was given its parent before anything was torn down")
        XCTAssertEqual(flow.stack.value.count, 1, "the chained route is on the child's books")
        XCTAssertEqual(stepDismissed, 0)

        wait(for: [flowDismissedRan], timeout: 3)

        XCTAssertEqual(flowDismissed, 1)
        XCTAssertEqual(stepDismissed, 1, "the cascade took the route chained onto the returned child")
        XCTAssertEqual(flow.stack.value.count, 0)
        XCTAssertNil(flow.parent, "no parent left on a child nobody holds")

        // No navigation container to arrive on, so the route behind the failed one is a modal, and the anchor
        // presenting it is what shows it went up (a bare host never reports the present as over).
        coordinator.route(.modal, to: Text("sentinel"))
        awaitObserved("the sentinel modal is put up behind the failed route", timeout: 3, until: { fixture.base.presentedViewController != nil })
        flow.host.reconcile()
        coordinator.host.reconcile()
        XCTAssertEqual(flowDismissed, 1, "exactly once")
        XCTAssertEqual(stepDismissed, 1, "exactly once")
    }

    /// The caller is told first. In DEBUG the report ends the process, so an `onDismiss`
    /// that routes again has to find it already made.
    func testFailure_isReportedAndToldToTheCoordinator_beforeOnDismissRuns() {
        let coordinator = makeCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        var events: [String] = []
        PresentationMisuse.assertHandler = { _ in events.append("report") }
        coordinator.didFail = { events.append("screenDidFailToAppear") }

        let dismissRan = expectation(description: "onDismiss ran")
        coordinator.route(.push, to: Text("nowhere"), onDismiss: {
            events.append("onDismiss")
            dismissRan.fulfill()
        })
        wait(for: [dismissRan], timeout: 3)

        XCTAssertEqual(events, ["report", "screenDidFailToAppear", "onDismiss"])
    }

    /// `route(to: \.x, onDismiss: { route(to: \.x, ...) })` fails in the same state every
    /// time. Carried out inside the call that was one stack frame deeper per attempt, with no
    /// report before the first of them; now each attempt is a turn of its own and has been
    /// reported before the next one begins.
    func testOnDismissThatRoutesAgain_endsWithoutRecursion_andEachAttemptIsReported() {
        let coordinator = makeCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        var attempts = 0
        var reportsSeenAtAttempt: [Int] = []
        let threeFailures = expectation(description: "three attempts are told they failed")
        threeFailures.expectedFulfillmentCount = 3
        coordinator.didFail = { threeFailures.fulfill() }

        func attempt() {
            attempts += 1
            reportsSeenAtAttempt.append(asserted.count)
            coordinator.route(.push, to: Text("again"), onDismiss: {
                if attempts < 3 { attempt() }
            })
        }
        attempt()

        XCTAssertEqual(attempts, 1, "the first failure was not carried out inside route(...)")

        wait(for: [threeFailures], timeout: 3)

        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(coordinator.failures.count, 3)
        XCTAssertEqual(asserted.count, 3, "one report per attempt")
        XCTAssertEqual(reportsSeenAtAttempt, [0, 1, 2],
                       "each attempt began after the one before it had been reported")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    /// The failure was decided and is waiting for its turn when something else takes the
    /// record off the books. It is not failed on top of that: no second `onDismiss`, no
    /// report for a screen that was already dealt with. The queue is released all the same.
    func testRecordTakenOffTheBooksBeforeTheDeferredFailure_isNotFailedAgain() {
        let coordinator = makeCoordinator()
        let fixture = NavlessFixture(coordinator: coordinator)
        var dismissed = 0

        coordinator.route(.push, to: Text("nowhere"), onDismiss: { dismissed += 1 })
        coordinator.popToRoot()
        XCTAssertEqual(dismissed, 1, "the unwind dismissed it")

        coordinator.route(.modal, to: Text("after"))
        awaitObserved("fixture.base.presentedViewController != nil", timeout: 3, until: { fixture.base.presentedViewController != nil })

        XCTAssertNotNil(fixture.base.presentedViewController, "the queue was released")
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertTrue(coordinator.failures.isEmpty, "nothing was left to fail")
        XCTAssertTrue(asserted.isEmpty)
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
        awaitObserved("fixture.base.presentedViewController != nil", timeout: 3, until: { fixture.base.presentedViewController != nil })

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
        let failed = expectation(description: "the route is told it failed")
        coordinator.didFail = { failed.fulfill() }

        // Inside a pool of its own, as the caller of a real navigation is: a run loop turn
        // drains its pool, and this test body is not one.
        autoreleasepool {
            coordinator.route(doesNothing, to: Text("dropped"), onDismiss: { dismissed += 1 })
        }
        XCTAssertEqual(coordinator.stack.value.count, 1, "not judged on the same call stack: it may be late")
        coordinator.route(.push, to: Text("next"))

        wait(for: [failed], timeout: 1.5)

        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.notOnScreenAfterPresent])
        XCTAssertLessThan(Date().timeIntervalSince(started), NavigationHost.transitionTimeout,
                          "did not wait for the timeout")
        XCTAssertEqual(dismissed, 1, "onDismiss exactly once")
        XCTAssertEqual(asserted.count, 1, "one report")
        XCTAssertEqual(observed.count, 1)

        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 2", until: { fixture.navigation.viewControllers.count == 2 }, timeout: 1.5)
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
        let failed = expectation(description: "the route is told it timed out")
        coordinator.didFail = { failed.fulfill() }

        coordinator.route(doesNothing, to: UIViewController(), onDismiss: { dismissed += 1 })

        // 0.2 s is under the 0.5 s timeout set above: the window is the claim, "not failed yet".
        fixture.awaitNothingMoreObserved("the route was failed before its shortened timeout ran out", for: 0.2) {
            !coordinator.failures.isEmpty || dismissed != 0 || coordinator.stack.value.count != 1
        }
        XCTAssertEqual(coordinator.stack.value.count, 1, "still waiting: it might be late")
        XCTAssertTrue(coordinator.stack.value.first?.state == .presenting)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertEqual(dismissed, 0)

        wait(for: [failed], timeout: 2)

        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.timedOut])
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertEqual(coordinator.stack.value.count, 0, "no record left `.presenting` for good")
        XCTAssertEqual(asserted.count, 0)
        XCTAssertEqual(observed.count, 1)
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

        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 2", until: { fixture.navigation.viewControllers.count == 2 }, timeout: 2)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 2, "base + the route behind the failed one")
        XCTAssertEqual(coordinator.failures.count, 1)
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    /// The presentation that shows its screen after the wait is over. The route has been
    /// taken back by then, so the screen is nobody's route: it is not reported as one
    /// appearing, and it is a stranger among the coordinator's places, which `popLast` closes.
    func testScreenArrivingAfterATimeoutFailure_isNotReportedAsTheRoute_andIsAStranger() {
        let coordinator = makeCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.host.transitionTimeoutForTesting = 0.3
        let late = UIViewController()
        let pushesLate = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                // A delayed producer: the delay is the condition (later than the 0.3 s timeout above).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    parent.navigationController?.pushViewController(viewController, animated: false)
                }
            },
            dismiss: { _ in }
        )

        let failed = expectation(description: "the route is told it timed out")
        coordinator.didFail = { failed.fulfill() }
        coordinator.route(pushesLate, to: late)
        wait(for: [failed], timeout: 2)
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.timedOut])

        // The host gave the route up at 0.3 s; the screen is pushed by the delayed producer at 0.8 s, so there is
        // no host transition to wait for.
        fixture.awaitObserved("the late screen is pushed", timeout: 2, until: { fixture.navigation.viewControllers.count == 2 })
        fixture.awaitNothingMoreObserved("the late screen was reported as the failed route, or the stack changed", for: 0.2) {
            coordinator.appeared.contains { $0 === late }
                || fixture.navigation.viewControllers.count != 2
                || coordinator.stack.value.count != 1
        }

        XCTAssertEqual(fixture.navigation.viewControllers.count, 2, "it did arrive, late")
        XCTAssertFalse(coordinator.appeared.contains { $0 === late }, "and is not reported as the route that failed")
        XCTAssertEqual(coordinator.stack.value.count, 1, "it is a stranger among the places now")
        XCTAssertNil(coordinator.stack.currentRouteKey)

        coordinator.popLast()
        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 1", until: { fixture.navigation.viewControllers.count == 1 }, timeout: 3)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 1, "and the coordinator can close it")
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

        fixture.awaitHostIdle(of: [coordinator.host], "coordinator.stack.value.first?.state == .live", until: { coordinator.stack.value.first?.state == .live }, timeout: 2)
        // 0.8 s is past the 0.6 s timeout set above: the window is the claim, "still not failed after it".
        fixture.awaitNothingMoreObserved("the late presentation was failed after all", for: 0.8) {
            !coordinator.failures.isEmpty || coordinator.stack.value.first?.state != .live || dismissed != 0
        }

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
                // A delayed producer: the screen comes up after the first look, before the 0.4 s watchdog.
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

        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 2", until: { fixture.navigation.viewControllers.count == 2 }, timeout: 2)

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

        let failed = expectation(description: "the route is told it failed")
        coordinator.didFail = { failed.fulfill() }
        coordinator.route(.push, to: Text("nowhere"))
        wait(for: [failed], timeout: 3)

        XCTAssertEqual(observed.count, 1, "the log path was taken")
        XCTAssertTrue(observed.first?.contains("failed to appear") == true)
        XCTAssertEqual(coordinator.failures.count, 1, "the coordinator was told")
        XCTAssertEqual(coordinator.failures.first?.reason, .noNavigationContainer)
        XCTAssertTrue(asserted.isEmpty, "and nothing asserted")
    }

    /// The new requirement has a default, so a coordinator that does not care is untouched.
    func testACoordinatorThatIgnoresTheCallback_isUnaffected() {
        let coordinator = TestReentryCoordinator()
        DeferredMisuseReportLifetime.register(coordinator.host)
        let fixture = NavlessFixture(coordinator: coordinator)
        defer { withExtendedLifetime(fixture) {} }

        coordinator.route(.push, to: Text("nowhere"))
        awaitObserved("observed.count == 1", timeout: 3, until: { self.observed.count == 1 })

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

        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 3", until: { fixture.navigation.viewControllers.count == 3 }, timeout: 3)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 3, "and the second follows")
        XCTAssertTrue(coordinator.failures.isEmpty)
    }

    // MARK: - Busy context retry give-up

    private func makeBusyNavigation(
        for coordinator: FailureAwareCoordinator
    ) -> (window: UIWindow, navigation: UINavigationController, base: BusyControlViewController) {
        let base = BusyControlViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let navigation = UINavigationController(rootViewController: base)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        base.loadViewIfNeeded()
        window.layoutIfNeeded()
        coordinator.host.bind(base: base)
        DeferredMisuseReportLifetime.register(coordinator.host)
        return (window, navigation, base)
    }

    /// `armBusyDeadline()` bounds how long a `.busy` context holds queued routes. Once the
    /// timeout expires, pending routes fail with `.timedOut` (logged, not DEBUG-asserted),
    /// run `onDismiss` once each, and clear the stack so a subsequent push lands once the
    /// context stops being busy.
    func testScheduleRetryGiveUp_whenContextStaysBusy_failsPendingRoutesWithTimedOut() {
        let coordinator = makeCoordinator()
        coordinator.host.transitionTimeoutForTesting = 0.2

        let busy = makeBusyNavigation(for: coordinator)
        defer { busy.window.isHidden = true }

        busy.base.simulatedBusy = true

        var firstDismissed = 0
        var secondDismissed = 0
        let bothFailed = expectation(description: "both pending routes fail with .timedOut")
        bothFailed.expectedFulfillmentCount = 2
        coordinator.didFail = { bothFailed.fulfill() }
        coordinator.route(.push, to: Text("pending 1"), onDismiss: { firstDismissed += 1 })
        coordinator.route(.push, to: Text("pending 2"), onDismiss: { secondDismissed += 1 })

        XCTAssertEqual(coordinator.stack.value.count, 2)
        XCTAssertTrue(coordinator.failures.isEmpty)

        wait(for: [bothFailed], timeout: 2)

        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.timedOut, .timedOut])
        XCTAssertEqual(firstDismissed, 1)
        XCTAssertEqual(secondDismissed, 1)
        XCTAssertTrue(coordinator.stack.value.isEmpty)
        XCTAssertEqual(observed.count, 2)
        XCTAssertTrue(asserted.isEmpty)

        busy.base.endSimulatedBusy()
        let nextScreen = UIViewController()
        coordinator.route(.push, to: nextScreen)

        awaitHostIdle(of: [coordinator.host], "the route pushed once the context stopped being busy", until: {
            busy.navigation.viewControllers.count >= 2 && coordinator.stack.value.first?.state == .live
        }, timeout: 2)

        XCTAssertEqual(busy.navigation.viewControllers.count, 2)
        XCTAssertTrue(busy.navigation.viewControllers.last === nextScreen)
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertEqual(coordinator.stack.value.first?.state, .live)

        // A route behind it: once it has arrived, nothing the earlier ones set off is still to come.
        coordinator.route(.push, to: UIViewController())
        if let sentinel = coordinator.stack.value.last {
            awaitArrival(of: sentinel.id, on: coordinator.host, "the sentinel route arrives behind the pushed screen", timeout: 3)
        } else {
            XCTFail("the sentinel route was not recorded")
        }
        XCTAssertEqual(coordinator.failures.count, 2)
        XCTAssertTrue(asserted.isEmpty)
    }

    /// Cancelling a busy-deferred route via `popToRoot()` clears any `retryDeadline` it
    /// started, so a new route issued while the context is still busy past the old
    /// deadline does not fail synchronously against the stale deadline.
    func testScheduleRetry_staleDeadlineClearedAfterPopToRoot_doesNotImmediatelyFailNextRoute() {
        let coordinator = makeCoordinator()
        coordinator.host.transitionTimeoutForTesting = 0.2

        let busy = makeBusyNavigation(for: coordinator)
        defer { busy.window.isHidden = true }

        busy.base.simulatedBusy = true

        var cancelledDismissed = 0
        coordinator.route(.push, to: Text("route A"), onDismiss: { cancelledDismissed += 1 })
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertTrue(coordinator.failures.isEmpty)

        coordinator.popToRoot()
        XCTAssertEqual(cancelledDismissed, 1)
        XCTAssertTrue(coordinator.stack.value.isEmpty)

        // 0.3 s is past the 0.2 s timeout set above: a stale deadline would have fired by now.
        awaitNothingMoreObserved("a stale deadline failed a route after popToRoot", for: 0.3) {
            !coordinator.failures.isEmpty
        }
        XCTAssertTrue(coordinator.failures.isEmpty)

        let nextScreen = UIViewController()
        coordinator.route(.push, to: nextScreen)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertEqual(coordinator.stack.value.first?.state, .pending)

        awaitNothingMoreObserved("the new route failed against the stale deadline", for: 0.05) {
            !coordinator.failures.isEmpty || coordinator.stack.value.count != 1
        }
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertEqual(coordinator.stack.value.count, 1)

        busy.base.endSimulatedBusy()

        awaitHostIdle(of: [coordinator.host], "the route pushed once the context stopped being busy", until: {
            busy.navigation.viewControllers.last === nextScreen && coordinator.stack.value.first?.state == .live
        }, timeout: 2)

        XCTAssertEqual(busy.navigation.viewControllers.count, 2)
        XCTAssertTrue(busy.navigation.viewControllers.last === nextScreen)
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertEqual(coordinator.stack.value.first?.state, .live)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty)
    }
}

// MARK: - Test Helpers

@MainActor
private final class FailureAwareCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<FailureAwareCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    /// The screens reported as appearing. The coordinator's own anchor is among them, so a test
    /// asks about the screen it cares about, not whether the list is empty.
    private(set) var appeared: [UIViewController] = []

    func screenDidAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        appeared.append(viewController)
    }

    /// Called as the first thing `screenDidFailToAppear` does, to see where it falls among
    /// the other things a failure sets off.
    var didFail: (() -> Void)?

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        didFail?()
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

    deinit {
        window.isHidden = true
    }
}

private final class SilentContainer: UIViewController {
    override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }
}

private final class BusyControlViewController: UIViewController {
    var simulatedBusy = false

    override var isBeingPresented: Bool {
        simulatedBusy || super.isBeingPresented
    }

    /// Ends the busy the way UIKit ends a presentation that has no coordinator: the screen
    /// finishes appearing, so it gets `viewDidAppear` (and its lifecycle probe hears it).
    /// The screen is first taken out of the appeared state, because UIKit sends no
    /// `viewDidAppear` to one that already is.
    func endSimulatedBusy() {
        beginAppearanceTransition(false, animated: false)
        endAppearanceTransition()
        simulatedBusy = false
        beginAppearanceTransition(true, animated: false)
        endAppearanceTransition()
    }
}
