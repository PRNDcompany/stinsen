//
//  RevoltUISystemContractTests.swift
//  StinsenTests
//
//  U1-C-b. Promise 2 (`values.md` §4), asked of the shape RevoltUISystem's push is meant to
//  move to in U2: the same `make` and `dismiss` as its `push()`, built with the new
//  constructor `AnyPresentationType(make:push:dismiss:)` and handed the navigation
//  controller by the core instead of searching for one.
//
//  `RevoltUISystemCopy/AnyPresentationType+Push+NewContract.swift` is that shape
//  (`pushNewContract`); it is **not** a RevoltUISystem file. Its neighbour
//  `AnyPresentationType+Push.swift` is the app's own `push()`, unchanged, and is what the one
//  CurrentBehavior test below asks about.
//
//  ### What is asked
//
//   - The closure is handed the coordinator's navigation controller, and the app's search
//     (`getNearestNavigationController`, a counted double) is never run.
//   - Frontmost screen is a popup with no navigation controller: the closure is not called,
//     `onDismiss` runs once, `screenDidFailToAppear` is told once, the next route goes up.
//   - The same situation with the old `push()` is pinned as it is today (CurrentBehavior).
//     That is the evidence for what moving to the new constructor buys.
//   - Erased twice (the route overloads erase again) it is still push-shaped.
//   - Promise 3 on a screen pushed this way: closed from outside or by the coordinator,
//     `onDismiss` once.
//
//  ### Counting these tests
//
//  Every test ends in `_revoltCopy`. Bodies take the new-contract shape from the copy's
//  factory (`.pushNewContract(...)`); the erasure test also writes `AnyPresentationType(...)`
//  itself, which is what erasing twice is.
//
//  Waits end on their event (`awaitArrival`, `awaitHostIdle`, `awaitObserved`). The fixed waits are in tests that assert
//  nothing further happens, and say so.
//
//  The `...overAPopupWithoutNavigation_*` tests do not put a popup up. A bare XCTest host
//  never finishes a present transition, so a popup over `HostFixture` stays `isBeingPresented`
//  and the host waits for it instead of reaching the push. They run on `NavlessHostFixture`,
//  an anchor that is the window's root with no navigation controller anywhere, so the
//  frontmost screen is, as a popup would be, one that neither sits in nor holds one. The names
//  are the original ones. That a popup covers a navigation controller underneath is
//  `ScreenChainTests`' to say (`testNavigationContainer_*`).
//
//  Written without being built or run (the measurement queue). A test that fails when first
//  run is to be read for what it asserts. The CurrentBehavior test's expected values are
//  read from the code, not observed, and are the first thing to correct from a real run.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

// MARK: - Fixtures

/// A coordinator that is told when a screen fails to appear, and nothing else.
@MainActor
private final class ContractCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<ContractCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View {
        Text("Main")
    }
}

/// A window, and inside it the navigation controller the coordinator made for itself — the
/// one that carries Stinsen's delegate proxy.
@MainActor
private final class StinsenContainerRig {
    let coordinator = ContractCoordinator()
    let window: UIWindow
    let navigation: UINavigationController

    var base: UIViewController { navigation.viewControllers[0] }

    init() {
        navigation = coordinator.navigationController()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
    }

    deinit {
        window.isHidden = true
    }
}

// MARK: - Tests

@MainActor
final class RevoltUISystemContractTests: XCTestCase {

    private var coordinator: ContractCoordinator!
    private var fixture: HostFixture!
    /// Set by the tests that need a frontmost screen with no navigation container.
    private var bare: NavlessHostFixture?
    /// Set by the tests that need the navigation controller Stinsen makes, with its proxy.
    private var stinsen: StinsenContainerRig?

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
        NearestNavigationSearchCount.calls = 0

        coordinator = ContractCoordinator()
        fixture = HostFixture(coordinator: coordinator)
    }

    override func tearDown() {
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        bare = nil
        stinsen = nil
        fixture = nil
        coordinator = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private var navigation: UINavigationController { stinsen?.navigation ?? fixture.navigation }
    private var window: UIWindow { stinsen?.window ?? fixture.window }

    /// A route behind everything already queued. Once it has arrived, whatever the calls before it set off
    /// has been handled, so a count read after it is final: this is "nothing more happens" without a window.
    private func awaitSentinel(file: StaticString = #filePath, line: UInt = #line) {
        coordinator.route(.pushNewContract(), to: Text("sentinel"), id: "sentinel")
        guard let sentinel = record("sentinel") else {
            return XCTFail("the sentinel route was not recorded", file: file, line: line)
        }
        awaitArrival(of: sentinel.id, on: coordinator.host, "the sentinel route arrives after everything queued before it",
                     timeout: 3, file: file, line: line)
    }

    private func record(_ id: String) -> RouteRecord? {
        coordinator.stack.value.last { $0.route.name == id }
    }

    private func isPushShaped(_ presentation: AnyPresentationType) -> Bool {
        if case .navigationContainer = presentation.target { return true }
        return false
    }

    /// Replaces the coordinator with one inside the navigation controller it made for itself,
    /// the container that has Stinsen's delegate proxy and so notices a pop from outside.
    private func useStinsenContainer() {
        let rig = StinsenContainerRig()
        stinsen = rig
        coordinator = rig.coordinator
        awaitObserved("rig.base.viewIfLoaded?.window != nil", timeout: 3, until: { rig.base.viewIfLoaded?.window != nil })
        XCTAssertNotNil(rig.base.viewIfLoaded?.window, "the rig never reached a window")
    }

    /// Replaces the coordinator with one bound to an anchor that has no navigation controller
    /// anywhere, and returns that anchor. The frontmost screen then has no navigation
    /// container, which is where a push cannot go, and nothing is presented to wait for.
    @discardableResult
    private func useAnchorWithoutNavigation() -> UIViewController {
        let fresh = ContractCoordinator()
        let anchor = NavlessHostFixture(coordinator: fresh)
        coordinator = fresh
        bare = anchor
        XCTAssertNil(anchor.base.navigationController, "precondition: the anchor sits in no navigation controller")
        XCTAssertTrue(fresh.host.presentationContext() === anchor.base,
                      "precondition: the core sees the anchor as the frontmost screen, ready to present from")
        return anchor.base
    }

    /// Routes `content` through `presentation` as a push and waits until it is the top of
    /// the navigation controller and still.
    @discardableResult
    private func pushScreen(
        _ presentation: AnyPresentationType,
        id: String,
        content: AnyView? = nil,
        onDismiss: (() -> Void)? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> UIViewController? {
        coordinator.route(presentation, to: content ?? AnyView(Text(id)), id: id, onDismiss: onDismiss)
        awaitObserved("self.record(id)?.viewController != nil", timeout: 3, until: { self.record(id)?.viewController != nil })
        guard let screen = record(id)?.viewController else {
            XCTFail("\(id) was never handed to UIKit. Reported: \(observed)", file: file, line: line)
            return nil
        }
        awaitHostIdle(of: [coordinator.host], "self.navigation.topViewController === screen && self.navigation. ...", until: {
            self.navigation.topViewController === screen
                && self.navigation.transitionCoordinator == nil
                && screen.viewIfLoaded?.window != nil
        }, timeout: 3)
        XCTAssertTrue(navigation.topViewController === screen, "\(id) never came up", file: file, line: line)
        return screen
    }

    // MARK: - The closure is handed the navigation controller, and nothing is searched for

    func testNewContractPush_closureReceivesTheCoordinatorsNavigation_andNothingSearchesForIt_revoltCopy() {
        var received: [UINavigationController] = []
        let presentation: AnyPresentationType = AnyPresentationType.pushNewContract(onPush: { received.append($0) })
        XCTAssertTrue(isPushShaped(presentation), "precondition: the new constructor made it push-shaped")
        XCTAssertFalse(presentation.isBuiltIn, "and it is still the app's own presentation, not the library's")

        let screen = pushScreen(presentation, id: "pushed")

        XCTAssertEqual(received.count, 1, "the closure ran once")
        XCTAssertTrue(received.first === navigation,
                      "and was handed the navigation controller the coordinator is bound to")
        XCTAssertTrue(screen?.navigationController === navigation, "the screen went onto it")
        XCTAssertEqual(navigation.viewControllers.count, 2)
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0,
                       "getNearestNavigationController was never called: nothing in the closure looks for a navigation controller")
        XCTAssertTrue(asserted.isEmpty, "nothing was misused: \(asserted)")
        XCTAssertTrue(coordinator.failures.isEmpty)
    }

    // MARK: - No navigation container: the closure is not called, and it is seen

    func testNewContractPush_overAPopupWithoutNavigation_isNotCalled_andFailsOnce_revoltCopy() {
        let anchor = useAnchorWithoutNavigation()
        var pushCalls = 0
        var dismissed = 0
        let dismissedRan = expectation(description: "dismissed: the route's onDismiss ran")
        let presentation: AnyPresentationType = AnyPresentationType.pushNewContract(onPush: { _ in pushCalls += 1 })

        coordinator.route(presentation, to: Text("nowhere"), id: "nowhere", onDismiss: { dismissed += 1; if dismissed == 1 { dismissedRan.fulfill() } })
        // The failure is carried out a turn after the call returns, so it is waited for.
        wait(for: [dismissedRan], timeout: 3)

        XCTAssertEqual(pushCalls, 0, "the closure was never called")
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0, "and nothing searched either")
        XCTAssertEqual(dismissed, 1, "onDismiss ran")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer],
                       "screenDidFailToAppear was told once")
        XCTAssertEqual(asserted.count, 1, "reported once")
        XCTAssertEqual(observed.count, 1)
        XCTAssertTrue(asserted.first?.contains("UINavigationController") == true,
                      "and says what is missing: \(asserted.first ?? "")")
        XCTAssertNil(anchor.presentedViewController, "nothing was put up instead")
        XCTAssertEqual(coordinator.stack.value.count, 0, "the failed route is off the books")

        // Not a second time, whichever path comes along next.
        // There is no navigation container to arrive on, so the route behind it is a sheet, and what shows it
        // went up is the anchor presenting it (a bare host never reports the present as over).
        coordinator.route(.sheet(), to: Text("sentinel"), id: "sentinel")
        awaitObserved("the sentinel sheet is put up behind the failed route", timeout: 3, until: { anchor.presentedViewController != nil })
        coordinator.host.reconcile()
        XCTAssertEqual(dismissed, 1, "exactly once")
        XCTAssertEqual(coordinator.failures.count, 1)
        XCTAssertEqual(pushCalls, 0)
    }

    func testNewContractPush_overAPopupWithoutNavigation_letsTheNextRouteGoUp_revoltCopy() {
        let anchor = useAnchorWithoutNavigation()
        var dismissed = 0

        coordinator.route(.pushNewContract(), to: Text("nowhere"), id: "nowhere", onDismiss: { dismissed += 1 })
        coordinator.route(.sheet(), to: Text("next"), id: "next")
        // `presentedViewController` is set when `present` is called, not when the transition
        // ends, which a bare host never reports.
        awaitObserved("anchor.presentedViewController != nil", timeout: 3, until: { anchor.presentedViewController != nil })

        XCTAssertEqual(dismissed, 1)
        XCTAssertNotNil(anchor.presentedViewController,
                        "the route behind the failed one went up")
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer])
        XCTAssertNotNil(record("next")?.viewController)
        XCTAssertNil(record("nowhere"), "the failed route is off the books")
    }

    // MARK: - The old constructor, in the same situation (CurrentBehavior)

    /// Pins what the app's own `push()` does today when the frontmost screen has no navigation
    /// controller (a popup, in the app; here an anchor with none, see the file header). It is the other half of the test above, and the answer to
    /// "what gets better when RevoltUISystem moves": the closure **is** called, runs its own
    /// search (once), finds nothing and returns without a word. The core does not hear that
    /// it failed; it finds out only because the screen never arrives, and so reports a
    /// failure after the fact, with a reason about the screen rather than about the missing
    /// navigation controller.
    ///
    /// The expected values are read from the code, not observed (the measurement queue):
    /// `present(at:)` calls the closure; `judgeArrival` finds the screen unattached; the
    /// presentation is not built-in, so it waits one run loop turn (`releasedScreenCheck`) and
    /// fails because nothing holds the hosting controller. The call is wrapped in its own
    /// autorelease pool for the reason `TransitionArrivalTests` gives. If a run shows the
    /// reason is `.timedOut` instead, something held the screen until the watchdog: change the
    /// value, and say so in the report.
    func testOldPush_overAPopupWithoutNavigation_CurrentBehavior_revoltCopy() {
        let anchor = useAnchorWithoutNavigation()
        coordinator.host.transitionTimeoutForTesting = 0.5
        NearestNavigationSearchCount.calls = 0
        var dismissed = 0

        autoreleasepool {
            coordinator.route(.push(), to: Text("nowhere"), id: "nowhere", onDismiss: { dismissed += 1 })
        }
        // Read before anything is pumped: arrival is judged a run loop turn later at the
        // earliest, so on this call stack the core cannot have been told yet.
        XCTAssertTrue(coordinator.failures.isEmpty && dismissed == 0,
                      "the core is not told when the closure returns: from the outside a closure that did nothing looks late")
        awaitObserved("NearestNavigationSearchCount.calls > 0", timeout: 3, until: { NearestNavigationSearchCount.calls > 0 })

        XCTAssertEqual(NearestNavigationSearchCount.calls, 1,
                       "the closure was called and searched for its navigation controller itself")

        awaitObserved("!self.coordinator.failures.isEmpty", timeout: 3, until: { !self.coordinator.failures.isEmpty })

        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.notOnScreenAfterPresent],
                       "it ends as a failure that the screen never arrived, found after the fact")
        XCTAssertEqual(dismissed, 1, "onDismiss ran once")
        XCTAssertEqual(asserted.count, 1, "reported once")
        XCTAssertTrue(asserted.first?.contains("failed to appear") == true, "\(asserted.first ?? "")")
        XCTAssertFalse(asserted.first?.contains("is not inside a UINavigationController") == true,
                       "but not for the reason: nothing says a navigation controller was missing")
        XCTAssertEqual(NearestNavigationSearchCount.calls, 1, "searched once, not again")
        XCTAssertNil(anchor.presentedViewController, "nothing was put up anywhere")
        XCTAssertEqual(coordinator.stack.value.count, 0, "the failed route is off the books")
    }

    // MARK: - Erased twice

    /// `route(_:to:)` takes an `AnyPresentationType` and hands it on as a `PresentationType`,
    /// which is erased again on the way into the record. A push-shaped value that came out of
    /// the second erasure as "the frontmost screen" would never be handed a navigation
    /// controller. Erased once more here by hand, and then through two of the route overloads
    /// (a view, a coordinator), each of which erases on its own.
    func testNewContractPush_staysPushShapedThroughErasureAndTheRouteOverloads_revoltCopy() {
        var received: [UINavigationController] = []
        let once: AnyPresentationType = AnyPresentationType.pushNewContract(onPush: { received.append($0) })
        let twice = AnyPresentationType(once)

        XCTAssertTrue(isPushShaped(once))
        XCTAssertTrue(isPushShaped(twice), "erasing an erased value kept the target")
        XCTAssertFalse(twice.isBuiltIn)
        XCTAssertEqual(twice.kind, .push)

        coordinator.route(twice, to: Text("view"), id: "view")
        coordinator.route(twice, to: TestChildCoordinator(), id: "child")
        if let child = record("child") {
            awaitArrival(of: child.id, on: coordinator.host, "the second route arrives after the first", timeout: 5)
        } else {
            XCTFail("the second route was not recorded")
        }

        XCTAssertEqual(received.count, 2, "one call per overload")
        XCTAssertTrue(received.allSatisfy { $0 === navigation }, "both were handed the coordinator's navigation controller")
        XCTAssertEqual(navigation.viewControllers.count, 3)
        XCTAssertEqual(NearestNavigationSearchCount.calls, 0)
        XCTAssertTrue(coordinator.failures.isEmpty)
        XCTAssertTrue(asserted.isEmpty, "\(asserted)")
    }

    // MARK: - Promise 3: onDismiss exactly once

    /// Closed from outside in the container Stinsen made, where its delegate proxy notices the
    /// pop at once; `inPlainContainer` closes it in one Stinsen did not make, where nothing
    /// notices until the coordinator is next called.
    private func assertClosedFromOutside(inPlainContainer: Bool, file: StaticString = #filePath, line: UInt = #line) {
        if !inPlainContainer { useStinsenContainer() }
        var fired = 0
        let firedRan = expectation(description: "fired: the route's onDismiss ran")
        guard let screen = pushScreen(.pushNewContract(), id: "outside", onDismiss: { fired += 1; if fired == 1 { firedRan.fulfill() } }) else { return }

        navigation.popViewController(animated: false)
        window.layoutIfNeeded()
        awaitObserved("!screen.isAttachedToHierarchy", timeout: 3, until: { !screen.isAttachedToHierarchy })
        XCTAssertFalse(screen.isAttachedToHierarchy, "the popped screen is still attached", file: file, line: line)
        if inPlainContainer {
            // Nothing told the coordinator. The next navigation call brings it up to date.
            coordinator.popToRoot()
        }
        wait(for: [firedRan], timeout: 3)
        XCTAssertEqual(fired, 1, "popped from outside: onDismiss once", file: file, line: line)

        // Whichever path comes along next does not report it again.
        coordinator.host.reconcile()
        coordinator.host.reconcile()
        coordinator.popToRoot()
        XCTAssertEqual(coordinator.stack.value.count, 0, file: file, line: line)
        awaitSentinel(file: file, line: line)
        XCTAssertEqual(fired, 1, "later calls did not run onDismiss again", file: file, line: line)
        XCTAssertTrue(observed.isEmpty, "closing from outside was reported as a failure: \(observed)", file: file, line: line)
    }

    func testNewContractPush_closedFromOutside_firesOnDismissOnce_revoltCopy() {
        assertClosedFromOutside(inPlainContainer: false)
    }

    func testNewContractPush_closedFromOutside_inAPlainContainer_firesOnDismissOnceAfterTheNextCall_revoltCopy() {
        assertClosedFromOutside(inPlainContainer: true)
    }

    func testNewContractPush_closedByTheCoordinator_firesOnDismissOnce_revoltCopy() {
        var fired = 0
        let firedRan = expectation(description: "fired: the route's onDismiss ran")
        let child = coordinator.route(.pushNewContract(), to: TestChildCoordinator(), id: "child", onDismiss: { fired += 1; if fired == 1 { firedRan.fulfill() } })
        awaitObserved("self.record(\"child\")?.viewController != nil", timeout: 3, until: { self.record("child")?.viewController != nil })
        guard let screen = record("child")?.viewController else {
            return XCTFail("the coordinator was never shown. Reported: \(observed)")
        }
        awaitHostIdle(of: [coordinator.host], "self.navigation.topViewController === screen && self.navigation. ...", until: { self.navigation.topViewController === screen && self.navigation.transitionCoordinator == nil }, timeout: 3)
        XCTAssertTrue(navigation.topViewController === screen, "precondition: the child is up")

        child.dismissCoordinator()
        awaitHostIdle(of: [coordinator.host], "!screen.isAttachedToHierarchy && self.navigation.transitionCoord ...", until: { !screen.isAttachedToHierarchy && self.navigation.transitionCoordinator == nil }, timeout: 3)
        wait(for: [firedRan], timeout: 3)
        XCTAssertEqual(fired, 1, "closed from the coordinator: onDismiss once")
        XCTAssertEqual(coordinator.stack.value.count, 0)

        // A second tap on the same "Done" button, and a `popLast` with nothing of its own left.
        child.dismissCoordinator()
        coordinator.popLast()
        coordinator.host.reconcile()
        coordinator.host.reconcile()
        awaitSentinel()
        XCTAssertEqual(fired, 1, "closing twice did not run onDismiss again")
        XCTAssertTrue(asserted.isEmpty, "closing twice asserted: \(asserted)")
    }
}
