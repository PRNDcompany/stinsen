//
//  NavigationCoordinatableTests.swift
//  StinsenTests
//
//  Comprehensive unit tests for NavigationCoordinatable public API
//

import XCTest
@testable import Stinsen
import SwiftUI

@MainActor
final class NavigationCoordinatableTests: XCTestCase {

    var coordinator: TestNavigationCoordinator!

    override func setUp() {
        super.setUp()
        coordinator = TestNavigationCoordinator()
        coordinator.setupRoot()
    }

    override func tearDown() {
        coordinator = nil
        super.tearDown()
    }

    func testConcreteRootSwitchOutputKeepsCoordinatorTypeWithoutAmbiguousInference() {
        let concrete = ConcreteRootOutputCoordinator()
        concrete.setupRoot()
        let child: ConcreteRootChildCoordinator = concrete.root(\.root.wrappedValue)
        let activeChild = concrete.stack.root.activeSlot?.item.child as? ConcreteRootChildCoordinator
        XCTAssertTrue(child === activeChild)

        let inferred = ConcreteRootOutputCoordinator()
        let inferredOutput = inferred.inferredRoot.using(coordinator: inferred, input: ())
        XCTAssertTrue(inferredOutput is AnyCoordinator)
    }

    // MARK: - Stack Management Tests

    func testInitialStackIsEmpty() {
        XCTAssertEqual(coordinator.stack.value.count, 0)
        XCTAssertEqual(coordinator.stack.currentRoute, -1)
    }

    /// The helpers in `HostFixture` end on their event, not on their ceiling: with the event one run loop
    /// turn away and a 5 s ceiling, each returns in a fraction of a second, and the three together stay
    /// under half of one.
    func testAwaitHelpersReturnOnTheEventNotOnTheCeiling() {
        let fixture = HostFixture(coordinator: coordinator)
        let ceiling: TimeInterval = 5
        let started = Date()

        XCTAssertTrue(fixture.awaitCallback("a callback one turn away", timeout: ceiling) { fulfill in
            DispatchQueue.main.async { fulfill() }
        })

        let idleFlag = ImmediateExitFlag()
        DispatchQueue.main.async { idleFlag.set = true }
        XCTAssertTrue(fixture.awaitHostIdle(of: [coordinator.host], "an idle host with a flag set one turn away",
                                            until: { idleFlag.set }, timeout: ceiling))

        let observedFlag = ImmediateExitFlag()
        DispatchQueue.main.async { observedFlag.set = true }
        XCTAssertTrue(fixture.awaitObserved("a flag set one turn away", timeout: ceiling) { observedFlag.set })

        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "a wait that ends on its event does not pay for the ceiling")
    }

    func testRouteToViewAppendsToStack() {
        // When
        coordinator.route(to: \.detailView)

        // Then
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    func testRouteToCoordinatorAppendsToStack() {
        // When
        let childCoordinator = coordinator.route(to: \.childCoordinator)

        // Then
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertNotNil(childCoordinator)
    }

    func testRouteToOpaqueCoordinatorAppendsToStack() {
        // When — uses `some Coordinatable` return type (type-erased to AnyCoordinator)
        let child = coordinator.route(to: \.opaqueChild)

        // Then
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertNotNil(child)
        XCTAssertNotNil(child.parent)
    }

    func testRouteWithInputPassesCorrectValue() {
        // Given
        let testInput = "Test Value"

        // When
        coordinator.route(to: \.detailWithInput, testInput)

        // Then
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertEqual(coordinator.stack.value.first?.input as? String, testInput)
    }

    func testPopToRootClearsStack() {
        // Given
        coordinator.route(to: \.detailView)
        coordinator.route(to: \.secondDetailView)
        XCTAssertEqual(coordinator.stack.value.count, 2)

        // When
        coordinator.popToRoot(nil)

        // Then
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    func testPopToRootRunsItsCompletion() {
        // Given
        coordinator.route(to: \.detailView)
        XCTAssertEqual(coordinator.stack.value.count, 1)

        // When
        var completed = false
        let completedOnce = expectation(description: "popToRoot's completion ran")
        coordinator.popToRoot {
            completed = true
            completedOnce.fulfill()
        }

        // Then — the completion runs when the rewind is done, rather than being filed
        // under an index for some later dismissal callback to look up.
        XCTAssertEqual(coordinator.stack.value.count, 0)
        XCTAssertFalse(completed, "the action runs after the call has returned")
        wait(for: [completedOnce], timeout: 3)
        XCTAssertTrue(completed)
    }

    // MARK: - Focus Tests

    func testFocusFirstFindsExistingRoute() throws {
        // Given
        coordinator.route(to: \.detailView)
        coordinator.route(to: \.secondDetailView)

        // When
        try coordinator.focusFirst(\.detailView)

        // Then
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    func testFocusFirstThrowsWhenRouteNotFound() {
        // Given
        coordinator.route(to: \.secondDetailView)

        // Then
        XCTAssertThrowsError(try coordinator.focusFirst(\.detailView)) { error in
            XCTAssertTrue(error is FocusError)
        }
    }

    func testFocusErrorRouteNotFound_localizedDescriptionNamesTheRoute() {
        // `LocalizedError.errorDescription` is `String?`; a `String` there does not satisfy the
        // requirement, and `localizedDescription` falls back to a generic "error 0" text.
        XCTAssertTrue((FocusError.routeNotFound as Error).localizedDescription.contains("Route not found"))
    }

    // MARK: - Root Management Tests

    func testRootSwitchesRootView() {
        // Given
        let root = coordinator.stack.root!
        let initialRoute = root.slots[root.activeSlotIndex].item.route

        // When
        coordinator.root(\.alternativeRoot)

        // Then
        XCTAssertNotEqual(root.slots[root.activeSlotIndex].item.route, initialRoute)
    }

    // MARK: - Animated Root Transition Tests

    func testAnimatedRootSwitchChangesActiveSlot() {
        // Given
        let initialSlot = coordinator.stack.root.activeSlotIndex

        // When — animation passed at call site
        coordinator.root(\.animatedRoot, animation: .easeInOut)

        // Then — animated transition → activeSlotIndex toggled
        XCTAssertNotEqual(coordinator.stack.root.activeSlotIndex, initialSlot)
    }

    func testAnimatedRootSwitchUpdatesZIndex() {
        // Given
        let initialZIndex = coordinator.stack.root.zIndex

        // When
        coordinator.root(\.animatedRoot, animation: .easeInOut)

        // Then — animated transition → zIndex +1
        XCTAssertEqual(coordinator.stack.root.zIndex, initialZIndex + 1)
    }

    func testNonAnimatedRootDoesNotChangeActiveSlot() {
        // When — no animation at call site
        coordinator.root(\.alternativeRoot)

        // Then — non-animated root → activeSlotIndex stays 0
        XCTAssertEqual(coordinator.stack.root.activeSlotIndex, 0)
    }

    func testNonAnimatedRootDoesNotChangeZIndex() {
        // Given
        let initialZIndex = coordinator.stack.root.zIndex

        // When
        coordinator.root(\.alternativeRoot)

        // Then
        XCTAssertEqual(coordinator.stack.root.zIndex, initialZIndex)
    }

    // MARK: - Parent-Child Relationship Tests

    func testChildCoordinatorHasCorrectParent() {
        // When
        let child = coordinator.route(to: \.childCoordinator)

        // Then
        XCTAssertNotNil(child.parent)
    }

    func testDismissChildRemovesFromStack() {
        // Given
        let child = coordinator.route(to: \.childCoordinator)
        XCTAssertEqual(coordinator.stack.value.count, 1)

        // When
        coordinator.dismissChild(coordinator: child)

        // Then
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    // MARK: - Stack State Tests

    func testCurrentRouteReturnsTopOfStack() {
        // Given
        coordinator.route(to: \.detailView)
        coordinator.route(to: \.secondDetailView)

        // Then
        XCTAssertNotEqual(coordinator.stack.currentRoute, -1)
    }

    // MARK: - Reconcile regressions (screens closed by something other than us)

    // These were `disappear(_ id:)` tests. The mechanism they covered is gone — an index
    // arriving from a per-level presentation controller, with the coordinator inferring
    // from it how much to remove — and it is the mechanism that caused the bug they were
    // written for (`7b1cac0`: dismissing the child also popped the parent).
    //
    // What has to stay true survives the rewrite unchanged: **a screen closed by a UI
    // gesture takes itself off the stack and nothing else.** Now that is answered by
    // asking UIKit rather than by arithmetic, so these drive a real navigation
    // controller and close screens behind the coordinator's back.

    /// Routes `count` screens onto a live navigation controller, one finished transition
    /// at a time.
    private func pushSettled(
        _ routes: [KeyPath<TestNavigationCoordinator, Stinsen.Transition<TestNavigationCoordinator, Presentation, Void, AnyView>>],
        on fixture: HostFixture
    ) {
        for route in routes {
            coordinator.route(to: route)
            guard let arriving = coordinator.stack.value.last else {
                return XCTFail("the route was not recorded")
            }
            fixture.awaitArrival(of: arriving.id, on: coordinator.host, "the screen routed to arrives and its transition ends", timeout: 3)
        }
    }

    func testReconcile_afterExternalPopOfTheTopScreen_keepsTheOneBelow() {
        let fixture = HostFixture(coordinator: coordinator)
        pushSettled([\.detailView, \.secondDetailView], on: fixture)  // A, B
        XCTAssertEqual(coordinator.stack.value.count, 2)

        let popped = fixture.navigation.popViewController(animated: false)
        fixture.awaitHostIdle(of: [coordinator.host], "UIKit has let go of the popped screen", until: { popped?.isAttachedToHierarchy != true }, timeout: 3)
        coordinator.host.reconcile()

        XCTAssertEqual(coordinator.stack.value.count, 1,
            "closing the child must not take the parent with it")
    }

    func testReconcile_afterExternalPopOfTheOnlyScreen_emptiesTheStack() {
        let fixture = HostFixture(coordinator: coordinator)
        pushSettled([\.detailView], on: fixture)
        XCTAssertEqual(coordinator.stack.value.count, 1)

        let popped = fixture.navigation.popViewController(animated: false)
        fixture.awaitHostIdle(of: [coordinator.host], "UIKit has let go of the popped screen", until: { popped?.isAttachedToHierarchy != true }, timeout: 3)
        coordinator.host.reconcile()

        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    /// A late callback for a screen we already removed used to pop again. Reconciling is
    /// idempotent by construction — it re-derives rather than stepping.
    func testReconcile_afterProgrammaticPop_isANoOp() {
        let fixture = HostFixture(coordinator: coordinator)
        pushSettled([\.detailView, \.secondDetailView], on: fixture)
        coordinator.popLast()
        fixture.awaitHostIdle(of: [coordinator.host], "the pop is over", until: {
            fixture.navigation.viewControllers.count == 2 && fixture.navigation.transitionCoordinator == nil
        }, timeout: 3)
        XCTAssertEqual(coordinator.stack.value.count, 1)

        coordinator.host.reconcile()
        coordinator.host.reconcile()

        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    func testReconcile_afterExternalPop_removesOnlyWhatUIKitRemoved() {
        let fixture = HostFixture(coordinator: coordinator)
        pushSettled([\.detailView, \.secondDetailView, \.detailView], on: fixture)
        XCTAssertEqual(coordinator.stack.value.count, 3)

        let popped = fixture.navigation.popViewController(animated: false)
        fixture.awaitHostIdle(of: [coordinator.host], "UIKit has let go of the popped screen", until: { popped?.isAttachedToHierarchy != true }, timeout: 3)
        coordinator.host.reconcile()

        XCTAssertEqual(coordinator.stack.value.count, 2)
    }

    /// Each screen's `onDismiss` runs once and only once, whichever side closed it.
    func testReconcile_firesOnDismissExactlyOnceForAnExternallyClosedScreen() {
        let fixture = HostFixture(coordinator: coordinator)
        var fired = 0
        coordinator.route(.push, to: Text("detail"), onDismiss: { fired += 1 })
        if let arriving = coordinator.stack.value.last {
            fixture.awaitArrival(of: arriving.id, on: coordinator.host, "the screen arrives and its transition ends", timeout: 3)
        } else {
            XCTFail("the route was not recorded")
        }

        let popped = fixture.navigation.popViewController(animated: false)
        fixture.awaitHostIdle(of: [coordinator.host], "UIKit has let go of the popped screen", until: { popped?.isAttachedToHierarchy != true }, timeout: 3)
        coordinator.host.reconcile()
        coordinator.host.reconcile()

        XCTAssertEqual(fired, 1)
    }

    // MARK: - The transition queue holds for every screen, not just the first

    /// Two screens routed before there is anywhere to put them, then a render.
    ///
    /// This is the deep-link shape: `route` twice while the coordinator has no anchor,
    /// so both are recorded as pending, and the first render drains them. Draining read
    /// "is a transition in flight" once on the way in and then presented every pending
    /// record in a loop — so both went to UIKit in the same run loop turn, which is
    /// precisely the thing UIKit discards.
    ///
    /// This pins the property rather than reproducing a past failure: before the queue
    /// was checked per screen, the old code was saved by `resolveContext()` refusing the
    /// second one for an unrelated reason (a just-pushed controller has no window yet).
    /// That is not a guarantee, and this test is what makes it one.
    func testDrainingPresentsOneScreenAtATime() {
        coordinator.route(.push, to: Text("first"))
        coordinator.route(.push, to: Text("second"))
        XCTAssertEqual(coordinator.stack.value.count, 2, "both recorded with nowhere to go yet")

        let fixture = HostFixture(coordinator: coordinator)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 2,
            "only the first goes up: base + first")

        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 3", until: { fixture.navigation.viewControllers.count == 3 }, timeout: 3)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3,
            "the second follows once the first transition finishes")
    }

    // MARK: - A presentation that arrives late

    /// A custom presentation that attaches its screen on a later run loop turn.
    ///
    /// Deferring is normal for a custom presentation — an animation to set up, a layout
    /// pass to wait for, a container to build — and `.presenting` is the state that exists
    /// to cover exactly that gap. It was being defeated one run loop turn after it was
    /// set: the built-in plumbing calls `onAppeared` a turn after `present` returns
    /// regardless of what the presentation did, that was taken as proof of arrival, and
    /// the next reconcile then found a `.live` record attached to nothing, deleted it and
    /// ran its `onDismiss`. The screen arrived afterwards with no record behind it —
    /// invisible to `popLast()`, invisible to `popToRoot()`, and already reported closed.
    func testDeferredCustomPresentationSurvivesUntilItAttaches() {
        let fixture = HostFixture(coordinator: coordinator)
        var dismissed = 0

        let deferredContainment = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                // A delayed producer: the late attachment is what this test is about, so the delay is the condition.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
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

        coordinator.route(deferredContainment, to: Text("later"), onDismiss: { dismissed += 1 })

        // Long enough for the `onAppeared` hop to have happened, short enough that the
        // presentation has not attached yet. That is the window this is about, and a
        // reconcile lands in it whenever anything else navigates or reports lifecycle.
        // The window is the condition (the producer above attaches at 0.2 s), so it stays a window: the
        // record must neither be closed nor dropped for as long as it lasts.
        awaitNothingMoreObserved("the record was closed or dropped before the presentation attached", for: 0.05) {
            dismissed != 0 || self.coordinator.stack.value.count != 1
        }
        coordinator.host.reconcile()

        XCTAssertEqual(coordinator.stack.value.count, 1, "still ours while it is on its way")
        XCTAssertEqual(dismissed, 0, "nothing closed — nothing had opened yet")

        fixture.awaitHostIdle(of: [coordinator.host], "coordinator.stack.value.first?.state == .live", until: { self.coordinator.stack.value.first?.state == .live }, timeout: 3)

        XCTAssertEqual(coordinator.stack.value.count, 1, "and it is up")
        XCTAssertTrue(coordinator.stack.value.first?.state == .live,
            "attached, so UIKit is the authority on it from here")
        XCTAssertEqual(dismissed, 0)
    }

    /// The other half: the exemption has to expire, and nothing may be relied on to end it.
    ///
    /// `.presenting` exempts a screen from UIKit's verdict because we cannot see it yet.
    /// A screen's own probe normally ends that by reporting its arrival — but a probe is
    /// silent inside a container that does not forward appearance callbacks, and attaching
    /// into a container of its own is an ordinary thing for a custom presentation to do.
    /// With nothing else looking, the exemption never expired: the screen was up, then
    /// closed by the app's own teardown, and the record sat in the stack through both
    /// because only `.live` records are ever checked against UIKit.
    func testCustomPresentationIntoASilentContainerIsStillReconciled() {
        let fixture = HostFixture(coordinator: coordinator)
        var dismissed = 0
        var presented: UIViewController?
        let container = NonForwardingContainer()

        let deferredSilentContainment = AnyPresentationType(
            make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
            present: { parent, viewController in
                presented = viewController
                parent.addChild(container)
                parent.view.addSubview(container.view)
                container.didMove(toParent: parent)
                // Deferred as well as silent: attaching synchronously would be noticed by
                // the `onAppeared` hop, which is the path this one is meant to do without.
                // (A delayed producer: the delay is the condition.)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    container.addChild(viewController)
                    container.view.addSubview(viewController.view)
                    viewController.didMove(toParent: container)
                }
            },
            dismiss: { _ in }
        )

        coordinator.route(deferredSilentContainment, to: Text("overlay"), onDismiss: { dismissed += 1 })
        fixture.awaitObserved("presented?.parent != nil", timeout: 3, until: { presented?.parent != nil })
        coordinator.host.reconcile()

        XCTAssertEqual(coordinator.stack.value.count, 1, "up, and nothing said so")
        XCTAssertTrue(coordinator.stack.value.first?.state == .live,
            "attached is attached, whether or not it was announced")

        // Somebody else's teardown: the app removing its own containment.
        presented?.willMove(toParent: nil)
        presented?.view.removeFromSuperview()
        presented?.removeFromParent()
        coordinator.host.reconcile()

        XCTAssertEqual(coordinator.stack.value.count, 0, "gone from UIKit is gone from the stack")
        XCTAssertEqual(dismissed, 1)
    }

    // MARK: - A presentation is torn down by whoever built it

    /// An app's own presentation that declares itself a `.push`.
    ///
    /// `kind` is returned by whoever conforms to `PresentationType`, so it is a claim rather
    /// than a fact, and teardown used to believe it: a presentation declaring `.push` was
    /// folded into the batch `popToViewController` that closing a run of built-in screens
    /// uses, and its own `dismiss` closure — the reverse animation, the app's cleanup —
    /// never ran at all. Nothing warned, because from the outside the screen did go away.
    func testAppPresentationClaimingPushIsStillTornDownByItsOwnClosure() {
        let fixture = HostFixture(coordinator: coordinator)
        var dismissCalls = 0
        let tornDown = expectation(description: "the presentation's own dismiss closure ran")

        let containmentClaimingPush = AnyPresentationType(ContainmentClaimingPush(onDismiss: {
            dismissCalls += 1
            if dismissCalls == 1 { tornDown.fulfill() }
        }))

        coordinator.route(containmentClaimingPush, to: Text("overlay"))
        fixture.awaitHostIdle(of: [coordinator.host], "coordinator.stack.value.first?.state == .live", until: { self.coordinator.stack.value.first?.state == .live }, timeout: 3)
        XCTAssertEqual(coordinator.stack.value.count, 1)

        coordinator.popLast()
        wait(for: [tornDown], timeout: 3)

        XCTAssertEqual(dismissCalls, 1, "the app's teardown ran, whatever the kind claimed")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    // MARK: - A coordinator screen is resolved in the runtime presenting it

    /// A tab coordinator presented as a screen, by UIKit.
    ///
    /// The coordinator already answers "what am I as a view controller" — a real
    /// `UITabBarController`, which is the entire reason `viewController()` exists. Routing
    /// to it went through `view()` instead and hosted the SwiftUI `TabView`, so an app that
    /// had asked UIKit for everything else got a tab bar it could not configure or hook.
    func testRoutingToATabCoordinatorPresentsItsRealTabBarController() {
        let fixture = HostFixture(coordinator: coordinator)
        let tabs = ImperativeTabCoordinator()
        tabs.setupAllTabs()
        tabs.addTab(Text("one"), tabItem: { _ in Text("one") })

        coordinator.route(.modal, to: tabs)
        // A modal in a bare XCTest host never finishes its present, so the host never goes idle: watch the record itself.
        fixture.awaitObserved("the modal tab coordinator's record holds its view controller", timeout: 3, until: { self.coordinator.stack.value.first?.viewController != nil })

        let presented = coordinator.stack.value.first?.viewController
        XCTAssertTrue(presented is UITabBarController,
            "presented by UIKit, so the coordinator's own UIKit representation is what goes "
            + "up — got \(presented.map { String(describing: type(of: $0)) } ?? "nothing"), "
            + "records: \(coordinator.stack.value.count)")
    }

    // MARK: - A screen arriving that we did not start

    /// Something else pushes onto the same navigation controller, then we route.
    ///
    /// The frontmost screen is then one of theirs, mid-arrival: no window yet, and
    /// invisible to `transitionCoordinator` for the rest of the run loop turn. That was
    /// read as "nothing is on screen — wait to be told", and nobody was going to tell us:
    /// the wake-ups are our own screens' probes and that screen has none. The record sat
    /// there until the user happened to navigate again.
    func testRoutingBehindSomeoneElsesPushStillArrives() {
        let fixture = HostFixture(coordinator: coordinator)

        let foreign = UIViewController()
        fixture.navigation.pushViewController(foreign, animated: true)
        coordinator.route(.push, to: Text("ours"))

        fixture.awaitHostIdle(of: [coordinator.host], "fixture.navigation.viewControllers.count == 3", until: { fixture.navigation.viewControllers.count == 3 }, timeout: 3)

        XCTAssertEqual(fixture.navigation.viewControllers.count, 3,
            "base, their screen, then ours")
        XCTAssertTrue(coordinator.stack.value.first?.state == .live,
            "and it is on screen, not still waiting to be told")
    }

    // MARK: - When an app-supplied screen's view gets loaded

    /// A view controller the app supplied, routed with `.push`.
    ///
    /// In plain UIKit `viewDidLoad` runs during the push, by which time the screen is in the
    /// navigation controller — which is why `navigationController?.…` in `viewDidLoad` is
    /// such a common line. Attaching the lifecycle probe touched `host.view` to add a
    /// subview, and touching it loads it: `viewDidLoad` ran a step early, before the screen
    /// had been pushed anywhere, and that line silently did nothing.
    ///
    /// **Known failure**, recorded rather than left to be discovered.
    ///
    /// The subview is not removable: measured with containment alone, and with the probe's
    /// view loaded but not inserted, UIKit sends the probe nothing — lifecycle stops and the
    /// transition queue loses the arrival it waits on. Attaching after the presentation
    /// instead is worse, because an unanimated push reports `viewDidAppear` synchronously
    /// and the arrival would be missed outright.
    ///
    /// So this stands until appearance comes from the navigation controller and presentation
    /// controller delegates instead of from an injected child. Flip the expectation when it
    /// does; the assertion below is already the right one.
    func testAppSuppliedScreenSeesItsNavigationControllerInViewDidLoad() {
        XCTExpectFailure("""
            attaching the lifecycle probe loads the screen's view before it is pushed, so \
            viewDidLoad runs without a navigation controller
            """)

        let fixture = HostFixture(coordinator: coordinator)
        let screen = NavigationAwareScreen()

        coordinator.route(.push, to: screen)
        fixture.awaitObserved("screen.didLoad", timeout: 3, until: { screen.didLoad })

        XCTAssertTrue(screen.didLoad, "the screen was pushed, so its view was loaded")
        XCTAssertNotNil(screen.navigationControllerAtLoad,
            "viewDidLoad ran with the screen already in its navigation controller, as UIKit does it")
    }

    // MARK: - Deciding the root before anything has rendered

    /// Switching root on a coordinator that has never been rendered.
    ///
    /// Routing before the first render is explicitly supported — that is the deep-link case
    /// — and choosing a root at launch is the same shape of decision: check a token, pick
    /// the flow, then hand the coordinator to the window. This one trapped, on an
    /// implicitly-unwrapped `stack.root` that only the first render ever fills in. Nothing
    /// in the suite noticed because `setUp` renders the root by hand for every other test.
    func testRootBeforeFirstRenderDoesNotTrap() {
        let unrendered = TestNavigationCoordinator()

        unrendered.root(\.alternativeRoot)

        XCTAssertTrue(unrendered.hasRoot(\.alternativeRoot),
            "the switch took effect, rather than being lost or trapping")
    }

    // MARK: - Closing a coordinator closes what it was showing

    /// A tab coordinator shown as a screen, with a flow open inside one of its tabs.
    ///
    /// Closing the screen that holds a coordinator has to tell that coordinator, because
    /// UIKit removed its screens from a hierarchy it was not watching — that is what the
    /// teardown cascade is for, and it is the only thing that runs the per-screen
    /// `onDismiss` closures in this case.
    ///
    /// The cascade knew about navigation coordinators and about wrappers, and stopped dead
    /// at a tab coordinator: its tabs are coordinators with hosts and records of their own,
    /// and nothing reached them. Their screens stayed on the books for good — no
    /// `onDismiss`, and nothing left alive to ever reconcile them away.
    func testDismissingATabCoordinatorTearsDownTheFlowsInsideItsTabs() {
        var fired = 0
        let tabs = ImperativeTabCoordinator()
        tabs.setupAllTabs()
        let insideTab = TestChildCoordinator()
        tabs.addTab(insideTab, tabItem: { _ in Text("tab") })

        insideTab.route(.push, to: Text("deep"), onDismiss: { fired += 1 })
        XCTAssertEqual(insideTab.stack.value.count, 1)

        coordinator.route(.modal, to: tabs)
        coordinator.popLast()

        XCTAssertEqual(fired, 1, "the flow inside the tab was closed with the tab coordinator")
        XCTAssertEqual(insideTab.stack.value.count, 0)
    }

    // MARK: - Dismissing twice

    /// Asking a coordinator to dismiss itself twice.
    ///
    /// 두 번 탭은 오류가 아니다. 닫힘은 그대로 두고 호출한 쪽 작업은 다시 하지 않는다.
    func testDismissCoordinator_twice_reportsWithoutAssertionOrAction() {
        let child = coordinator.route(to: \.childCoordinator)
        let concrete = child.unwrap(TestChildCoordinator.self)
        XCTAssertNotNil(concrete)
        XCTAssertEqual(coordinator.stack.value.count, 1)

        concrete?.dismissCoordinator()
        XCTAssertEqual(coordinator.stack.value.count, 0)

        let originalHandler = PresentationMisuse.assertHandler
        let originalObserver = PresentationMisuse.observer
        var asserted: [String] = []
        var observed: [String] = []
        PresentationMisuse.assertHandler = { asserted.append($0) }
        PresentationMisuse.observer = { observed.append($0) }
        defer {
            PresentationMisuse.assertHandler = originalHandler
            PresentationMisuse.observer = originalObserver
        }

        var secondActionRan = false
        concrete?.dismissCoordinator { secondActionRan = true }

        XCTAssertEqual(coordinator.stack.value.count, 0,
            "dismissing an already-dismissed coordinator must stay a no-op")
        XCTAssertFalse(secondActionRan, "a closed coordinator must not repeat the caller's work")
        XCTAssertEqual(observed.count, 1, "a repeated close is logged and observed once")
        XCTAssertTrue(asserted.isEmpty, "a double tap must not cause a DEBUG assertion")
    }

    // MARK: - Memory Management Tests

    func testWeakParentReference() {
        // Given
        var parent: TestNavigationCoordinator? = TestNavigationCoordinator()
        weak var weakParent = parent
        let child = parent!.route(to: \.childCoordinator)

        // When
        parent = nil

        // Then
        XCTAssertNil(weakParent)
        XCTAssertNil(child.parent)
    }

    func testCoordinatorDeallocation() {
        // Given
        weak var weakChild: AnyCoordinator?

        autoreleasepool {
            let parent = TestNavigationCoordinator()
            let child = parent.route(to: \.childCoordinator)
            weakChild = child
            XCTAssertNotNil(weakChild)

            // When
            parent.dismissChild(coordinator: child)
        }

        // Then - child should be deallocated
        XCTAssertNil(weakChild)
    }
}

// MARK: - Back-to-back navigation

/// Two navigation calls in the same run loop tick.
///
/// This is what an app does when a completion handler routes straight after another
/// navigation, and UIKit discards the second one: `pushViewController` issued while a
/// push is still animating simply does nothing. It used to survive by accident — each
/// stack level had its own presentation controller that could not act until its view
/// controller had been introspected, which happened to be after the transition — and
/// that accident is gone, so the host has to serialise them deliberately.
@MainActor
final class BackToBackNavigationTests: XCTestCase {

    var coordinator: TestNavigationCoordinator!
    var fixture: HostFixture!

    override func setUp() {
        super.setUp()
        coordinator = TestNavigationCoordinator()
        coordinator.setupRoot()
        fixture = HostFixture(coordinator: coordinator)
    }

    override func tearDown() {
        fixture = nil
        coordinator = nil
        super.tearDown()
    }

    func testPushThenPush_bothScreensArrive() {
        coordinator.route(.push, to: Text("first"))
        coordinator.route(.push, to: Text("second"))

        if let second = coordinator.stack.value.last {
            fixture.awaitArrival(of: second.id, on: coordinator.host, "the second push arrives after the first is over", timeout: 3)
        } else {
            XCTFail("the second push was not recorded")
        }

        XCTAssertEqual(coordinator.stack.value.count, 2)
        XCTAssertEqual(coordinator.stack.value.compactMap(\.viewController).count, 2,
            "both screens must have reached UIKit")
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3,
            "root plus two pushed screens")
    }

    // Presentations are not covered here, deliberately. In a bare XCTest host the
    // presentation animation never completes — the presented screen stays
    // `isBeingPresented` forever and never receives `viewDidAppear` — so a modal test
    // would be measuring the fixture rather than the coordinator. `PushThenPresent`,
    // `PresentThenPush` and `PresentThenPresent` are covered by the UI tests, which run
    // against a real app and a real run loop.
}

// MARK: - Test Helpers

/// Records what it could see of its surroundings at `viewDidLoad`.
@MainActor
private final class NavigationAwareScreen: UIViewController {
    var didLoad = false
    private(set) var navigationControllerAtLoad: UINavigationController?

    override func viewDidLoad() {
        super.viewDidLoad()
        didLoad = true
        navigationControllerAtLoad = navigationController
    }
}

/// A container that decides for itself which of its children is appearing — which means
/// none of them hear anything from UIKit, including a lifecycle probe.
///
/// Every UIKit container behaves this way (`UITabBarController`,
/// `UINavigationController`), so a custom presentation that builds containment of its own
/// is a realistic thing to be silent about.
@MainActor
private final class NonForwardingContainer: UIViewController {
    override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }
}

private final class ImmediateExitFlag {
    var set = false
}

/// A containment presentation that declares itself a `.push`.
@MainActor
private struct ContainmentClaimingPush: PresentationType {
    let onDismiss: () -> Void

    var kind: PresentationKind { .push }

    func makeViewController<Content: View>(content: Content) -> UIViewController {
        UIHostingController(rootView: content)
    }

    func presented(parent: UIViewController, content: UIViewController, onAppeared: @escaping () -> Void, onDismissed: @escaping () -> Void) {
        parent.addChild(content)
        parent.view.addSubview(content.view)
        content.didMove(toParent: parent)
    }

    func dismissed(viewController: UIViewController) {
        onDismiss()
        viewController.willMove(toParent: nil)
        viewController.view.removeFromSuperview()
        viewController.removeFromParent()
    }
}
