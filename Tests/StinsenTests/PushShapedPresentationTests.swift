//
//  PushShapedPresentationTests.swift
//  StinsenTests
//
//  U1-B1 promise 2 (`values.md` §4): a push goes onto the navigation container the core
//  picks — the one the frontmost screen sits in or holds — and a push with nowhere to go
//  fails where somebody can see it instead of doing nothing.
//
//  The core hands a push-shaped presentation (`AnyPresentationType(make:push:dismiss:)`,
//  and the built-in `.push`) its `UINavigationController`. Nothing in these closures looks
//  for one: the closures below take the one they are given and push onto it, so a test
//  that sees the wrong controller is seeing the core's choice and nobody else's.
//
//  With no navigation container the closure is not called, the route fails the way any
//  screen that cannot arrive fails (`TransitionArrivalTests`), and `onDismiss` still runs
//  exactly once — it is what an awaiting `route(to:)` is waiting for.
//
//  Waits end on their event, never on a duration. The one fixed window is in tests that
//  assert something did *not* happen again, which can only be "not for a while".
//
//  ### Where "no navigation container" comes from
//
//  The `...overAModalWithoutNavigation_*` tests do not put a modal up. A bare XCTest host
//  never finishes a present transition, so a modal over `HostFixture` stays `isBeingPresented`
//  and the host waits for it instead of reaching the push. They run on `NavlessHostFixture`,
//  an anchor that is the window's root with no navigation controller anywhere: the frontmost
//  screen is then the same kind of screen a modal without navigation is. The names are the
//  original ones and still read "over a modal"; that the modal covers a navigation controller
//  underneath is `ScreenChainTests`' to say (`testNavigationContainer_*`), not these.
//
//  The `...insideAModalWithItsOwnNavigation_*` and `...whileAChildCoordinatorIsShownModally_*`
//  tests do present, and wait for it, which a bare host cannot do. They moved, bodies unchanged,
//  to `Examples/App/HostedTests/PushShapedPresentationTests.swift`, which runs inside the example
//  app. `ScreenChainTests` asks their rule without a window.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

@MainActor
final class PushShapedPresentationTests: XCTestCase {

    private var asserted: [String] = []
    private var originalHandler: ((String) -> Void)!

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        asserted = []
        originalHandler = PresentationMisuse.assertHandler
        // `assertionFailure` ends the process, so DEBUG's half of a report goes to a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in self.asserted.append(message) }
    }

    override func tearDown() {
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        originalHandler = nil
        super.tearDown()
    }

    // MARK: - The closure is handed the navigation container, and nothing else

    func testCustomPush_closureReceivesTheNavigationContainerTheCoreChose() {
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        var received: [UINavigationController] = []

        coordinator.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    received.append(navigation)
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: Text("pushed")
        )
        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 2", until: { fixture.navigation.viewControllers.count == 2 }, timeout: 3)

        XCTAssertEqual(received.count, 1, "called once")
        XCTAssertTrue(received.first === fixture.navigation,
                      "the navigation controller the anchor sits in, handed over rather than found")
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertTrue(asserted.isEmpty, "nothing was misused: \(asserted)")
    }

    /// `route(_:to: View)` and `route(_:to: UIViewController)` each erase the presentation
    /// again on the way into the record. A target that did not survive the second erasure
    /// would reach the host as "the frontmost screen", and the closure would never be
    /// handed a navigation controller.
    func testCustomPush_throughBothRouteOverloads_receivesTheSameNavigationContainer() {
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        var received: [UINavigationController] = []
        let push = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            push: { navigation, viewController in
                received.append(navigation)
                navigation.pushViewController(viewController, animated: false)
            },
            dismiss: { _ in }
        )

        coordinator.route(push, to: Text("view"))
        coordinator.route(push, to: UIViewController())
        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 3", until: { fixture.navigation.viewControllers.count == 3 }, timeout: 3)

        XCTAssertEqual(received.count, 2, "one call per overload")
        XCTAssertTrue(received.allSatisfy { $0 === fixture.navigation },
                      "both are the navigation controller the core chose")
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
    }

    // MARK: - No navigation container: the closure is not called, and it is seen

    func testCustomPush_overAModalWithoutNavigation_isNotCalled_andFailsOnce() {
        let coordinator = PushCoordinator()
        let fixture = NavlessHostFixture(coordinator: coordinator)
        var pushCalls = 0
        var dismissed = 0
        let dismissedRan = expectation(description: "dismissed: the route's onDismiss ran")

        coordinator.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    pushCalls += 1
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: Text("nowhere"),
            onDismiss: { dismissed += 1; if dismissed == 1 { dismissedRan.fulfill() } }
        )
        // The failure is carried out a turn after the call returns, so it is waited for.
        wait(for: [dismissedRan], timeout: 3)

        XCTAssertEqual(pushCalls, 0, "the closure was never called")
        XCTAssertEqual(dismissed, 1, "onDismiss ran")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer],
                       "told once, through the same callback as any screen that cannot arrive")
        XCTAssertEqual(asserted.count, 1, "reported once")
        XCTAssertTrue(asserted.first?.contains("UINavigationController") == true,
                      "and says what is missing: \(asserted.first ?? "")")
        XCTAssertNil(fixture.base.presentedViewController, "nothing was put up instead")
        XCTAssertEqual(coordinator.stack.value.count, 0, "the failed route is off the books")

        // Not a second time, whichever path comes along next.
        // No navigation container to arrive on, so the route behind the failed one is a modal, and the anchor
        // presenting it is what shows it went up (a bare host never reports the present as over).
        coordinator.route(.modal, to: Text("sentinel"))
        awaitObserved("the sentinel modal is put up behind the failed route", timeout: 3, until: { fixture.base.presentedViewController != nil })
        coordinator.host.reconcile()
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertEqual(coordinator.failures.count, 1)
        XCTAssertEqual(pushCalls, 0)
    }

    func testCustomPush_overAModalWithoutNavigation_letsTheNextRouteGoUp() {
        let coordinator = PushCoordinator()
        let fixture = NavlessHostFixture(coordinator: coordinator)
        var dismissed = 0

        coordinator.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: Text("nowhere"),
            onDismiss: { dismissed += 1 }
        )
        coordinator.route(.modal, to: Text("next"))
        // `presentedViewController` is set when `present` is called, not when the transition
        // ends, which a bare host never reports.
        awaitObserved("fixture.base.presentedViewController != nil", timeout: 3, until: { fixture.base.presentedViewController != nil })

        XCTAssertEqual(dismissed, 1)
        XCTAssertNotNil(fixture.base.presentedViewController, "the route behind the failed one went up")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer])
    }

    /// What the lib's awaiting `route(to:)` needs: its continuation is resumed from the
    /// route's `onDismiss` (`NavigationCoordinatable+Concurrency.swift` in
    /// `heydealer-ios-library`), and the core has no awaitable route of its own. This stands
    /// in for that await with a wait on the same signal, so a failure that did not run
    /// `onDismiss` would leave it unresumed.
    func testCustomPush_overAModalWithoutNavigation_freesAnAwaiterOnTheRoute() {
        let coordinator = PushCoordinator()
        let fixture = NavlessHostFixture(coordinator: coordinator)
        var freed = 0
        let freedOnce = expectation(description: "the route's onDismiss resumed the awaiter")

        coordinator.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: Text("nowhere"),
            onDismiss: {
                freed += 1
                if freed == 1 { freedOnce.fulfill() }
            }
        )
        wait(for: [freedOnce], timeout: 3)

        XCTAssertEqual(freed, 1, "the awaiter was resumed, by the route's onDismiss")
    }

    // MARK: - A push-shaped presentation that cannot take the screen

    /// A presentation typed to `SlideViewController`, handed a plain view controller. It
    /// reports the misuse and pushes nothing. The core is told it did not push, so the route
    /// fails on the next turn instead of holding the queue until the timeout — and is
    /// reported once more as a failed route, not as a timeout.
    func testCustomPush_givenAViewControllerOfAnotherType_failsWithoutWaitingForTheTimeout() {
        final class SlideViewController: UIViewController {}
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        var dismissed = 0
        let started = Date()
        let slide = AnyPresentationType(
            make: { _, _ -> SlideViewController in SlideViewController() },
            push: { navigation, viewController in
                navigation.pushViewController(viewController, animated: false)
            },
            dismiss: { _ in }
        )

        fixture.awaitCallback("onDismiss runs for the route that failed", timeout: 1.5) { fulfill in
            coordinator.route(slide, to: UIViewController(), onDismiss: {
                dismissed += 1
                if dismissed == 1 { fulfill() }
            })
        }

        XCTAssertEqual(dismissed, 1, "onDismiss ran")
        XCTAssertLessThan(Date().timeIntervalSince(started), NavigationHost.transitionTimeout,
                          "without waiting for the timeout")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.notOnScreenAfterPresent],
                       "a failed route, not a timeout")
        XCTAssertEqual(asserted.count, 2, "the presentation's own report, then the failed route's")
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1, "nothing was pushed")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    // MARK: - The old shape is unchanged

    /// `present:` is handed the frontmost screen, as it always was. Here that is a screen
    /// pushed over the anchor, so "the anchor" and "the frontmost screen" are different
    /// objects and the test can tell which one it got.
    func testOldPresentInit_stillReceivesTheFrontmostScreen() {
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let pushed = UIViewController()
        coordinator.route(.push, to: pushed)
        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 2", until: { fixture.navigation.viewControllers.count == 2 }, timeout: 3)
        XCTAssertTrue(fixture.navigation.viewControllers.last === pushed, "precondition")
        var parentSeen: UIViewController?

        fixture.awaitCallback("present: is called with the frontmost screen", timeout: 3) { fulfill in
            coordinator.route(
                AnyPresentationType(
                    make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                    present: { parent, viewController in
                        let first = parentSeen == nil
                        parentSeen = parent
                        parent.present(viewController, animated: false)
                        if first { fulfill() }
                    },
                    dismiss: { _ in }
                ),
                to: Text("old shape")
            )
        }

        XCTAssertTrue(parentSeen === pushed, "the frontmost screen, not the anchor")
        XCTAssertFalse(parentSeen === fixture.base)
    }

    // MARK: - Shown by a child coordinator

    // MARK: - The built-in .push is the same shape

    func testBuiltInPush_isPushShaped_andStillTheLibrarys() {
        let push = AnyPresentationType.push

        guard case .navigationContainer = push.target else {
            return XCTFail("the built-in push takes the core's navigation container")
        }
        XCTAssertTrue(push.isBuiltIn, "so its teardown is still collapsed by the library")
        XCTAssertEqual(push.kind, .push)
    }

    func testBuiltInPush_pushesOntoTheNavigationContainerTheCoreChose() {
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let screen = UIViewController()

        coordinator.route(.push, to: screen)
        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 2", until: { fixture.navigation.viewControllers.count == 2 }, timeout: 3)

        XCTAssertTrue(fixture.navigation.viewControllers.last === screen)
        XCTAssertTrue(asserted.isEmpty, "nothing was misused: \(asserted)")
    }

    /// The default dismiss is kept: closing a built-in push still pops it.
    func testBuiltInPush_isStillTakenBackByPopLast() {
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        var dismissed = 0
        coordinator.route(.push, to: Text("pushed"), onDismiss: { dismissed += 1 })
        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 2", until: { fixture.navigation.viewControllers.count == 2 }, timeout: 3)

        coordinator.popLast()
        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 1", until: { fixture.navigation.viewControllers.count == 1 }, timeout: 3)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
        XCTAssertEqual(dismissed, 1)
    }

    func testBuiltInPush_overAModalWithoutNavigation_failsOnce_andPushesNothing() {
        let coordinator = PushCoordinator()
        let fixture = NavlessHostFixture(coordinator: coordinator)
        var dismissed = 0
        let dismissedRan = expectation(description: "dismissed: the route's onDismiss ran")

        coordinator.route(.push, to: Text("nowhere"), onDismiss: { dismissed += 1; if dismissed == 1 { dismissedRan.fulfill() } })
        // The failure is carried out a turn after the call returns, so it is waited for.
        wait(for: [dismissedRan], timeout: 3)

        XCTAssertEqual(dismissed, 1, "onDismiss ran")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer])
        XCTAssertEqual(asserted.count, 1, "reported once")
        XCTAssertTrue(asserted.first?.contains("UINavigationController") == true,
                      "and says what to do about it: \(asserted.first ?? "")")
        XCTAssertNil(fixture.base.presentedViewController, "nothing was put up instead")
        XCTAssertEqual(coordinator.stack.value.count, 0, "the failed route is off the books")

        // No navigation container to arrive on, so the route behind the failed one is a modal, and the anchor
        // presenting it is what shows it went up (a bare host never reports the present as over).
        coordinator.route(.modal, to: Text("sentinel"))
        awaitObserved("the sentinel modal is put up behind the failed route", timeout: 3, until: { fixture.base.presentedViewController != nil })
        coordinator.host.reconcile()
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertEqual(coordinator.failures.count, 1)
    }

    func testBuiltInPush_overAModalWithoutNavigation_letsTheNextRouteGoUp() {
        let coordinator = PushCoordinator()
        let fixture = NavlessHostFixture(coordinator: coordinator)
        var dismissed = 0

        coordinator.route(.push, to: Text("nowhere"), onDismiss: { dismissed += 1 })
        coordinator.route(.modal, to: Text("next"))
        // `presentedViewController` is set when `present` is called, not when the transition
        // ends, which a bare host never reports.
        awaitObserved("fixture.base.presentedViewController != nil", timeout: 3, until: { fixture.base.presentedViewController != nil })

        XCTAssertEqual(dismissed, 1)
        XCTAssertNotNil(fixture.base.presentedViewController, "the route behind the failed one went up")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer])
    }

    func testBuiltInPush_overAModalWithoutNavigation_freesAnAwaiterOnTheRoute() {
        let coordinator = PushCoordinator()
        let fixture = NavlessHostFixture(coordinator: coordinator)
        var freed = 0
        let freedOnce = expectation(description: "the route's onDismiss resumed the awaiter")

        coordinator.route(.push, to: Text("nowhere"), onDismiss: {
            freed += 1
            if freed == 1 { freedOnce.fulfill() }
        })
        wait(for: [freedOnce], timeout: 3)

        XCTAssertEqual(freed, 1, "the awaiter was resumed, by the route's onDismiss")
    }

    /// The one way past the core is the public `presented(parent:)`, and it is a trap with
    /// no fallback — a fallback through `parent.navigationController` is the second rule
    /// this change removed.
    func testBuiltInPush_calledThroughPublicPresented_reportsAndPushesNothing() {
        let push = AnyPresentationType.push
        let parent = UIViewController()
        let navigation = UINavigationController(rootViewController: parent)
        navigation.loadViewIfNeeded()
        let content = push.makeViewController(content: Text("x"))

        push.presented(parent: parent, content: content, onAppeared: {}, onDismissed: {})

        XCTAssertEqual(asserted.count, 1)
        XCTAssertEqual(navigation.viewControllers.count, 1,
                       "nothing may be pushed through parent.navigationController")
    }
}

// MARK: - Test Helpers

@MainActor
private final class PushCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<PushCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View {
        Text("Main")
    }
}
