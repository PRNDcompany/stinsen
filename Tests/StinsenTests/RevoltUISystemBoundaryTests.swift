//
//  RevoltUISystemBoundaryTests.swift
//  StinsenTests
//
//  U1-C-a. The promises of `values.md` §4, asked of the presentations the Revolt app really
//  uses. Not a model of them: `RevoltUISystemCopy/AnyPresentationType+*.swift` are
//  RevoltUISystem's own files (revolt-ios 0a915943f), with only their imports changed, and
//  the presentation closures in them are the app's. What they import is in
//  `RevoltUISystemCopy/Doubles.swift`, where each double says whether it is the original or
//  a stand-in, and what a stand-in cannot be evidence for.
//
//  ### Counting these tests
//
//  Every test here ends in `_revoltCopy`, and a test body calls the copy by its factory name
//  — `.push()`, `.sheet()`, `.popupModal()` and so on — so that a rule that counts custom
//  presentations can count them by name. They are custom presentations by construction: the
//  guard test below pins that none of them is the library's own (`isBuiltIn == false`), which
//  is what makes the difference between `.push()` here and `.push` in the built-in tests.
//
//  ### What is asked, by promise
//
//   1. UIKit is the truth — an outside pop or push, then `popTo` / `popToRoot`.
//   3. `onDismiss` runs exactly once — through the coordinator, through UIKit from outside,
//      and through the screen's own `dismissMode`. Closing twice is safe.
//   4. One at a time, and the presentation is judged arrived — nothing reported as a failure.
//   7. Mixing with what Stinsen does not own — a push onto the container Stinsen made, an
//      outside pop noticed at once, and `animator(...)` borrowing the navigation delegate and
//      giving it back.
//
//  Promise 2 is not asked here. Its subject is the new constructor, and these copies use the
//  old one; the one test that touches it only pins that the copied `push()` still searches
//  for its navigation controller (`..._CurrentBehavior_revoltCopy`).
//
//  ### What these tests cannot say
//
//  - The popup and the bottom sheet are closed here by `dismiss`, by the coordinator, and by
//    the screen's `dismissMode`. A drag or a tap on the backdrop is a gesture a unit test
//    cannot drive, and a programmatic dismiss never asks `presentationControllerShouldDismiss`,
//    so the interactive close is not covered.
//  - `PrndHostingController` forwards appearance callbacks, so Stinsen's probe hears every
//    screen here as well as the navigation delegate proxy. The tests of an outside pop in a
//    container Stinsen made therefore show that the pop is noticed at once, and do not by
//    themselves show that the proxy is what noticed it; `MixedNavigationTests` does that with
//    a screen whose probe is silent.
//  - A screen pushed in a container Stinsen did not make has no delegate proxy, so an outside
//    pop of it is picked up by the next call the coordinator gets, not at once (the contract in
//    `NavigationCoordinatable.navigationController()`). The pushed shape of the two outside-close
//    tests below therefore runs in the container Stinsen made (`makeStinsen()`), and the plain
//    container has its own `..._inAPlainContainer_...` test that asks for "once, after the next
//    call".
//  - `heroPush` runs on a Hero stand-in. Nothing here says anything about the Hero library
//    and the delegate slot.
//
//  Waits are conditions (`settle(until:)`), never durations, except where a test asserts that
//  nothing further happens; that can only be "nothing happened for a while", and says so.
//
//  These were written without being built or run (the measurement queue). A test that fails
//  when it is first run is to be read for what it asserts, not bent to the implementation.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

// MARK: - Fixtures

/// A coordinator that is told when a screen fails to appear, and nothing else.
@MainActor
private final class RevoltCopyCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = CoordinatorStack<RevoltCopyCoordinator>(initial: \.main)

    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View {
        Text("Main")
    }
}

/// A window, and inside it the navigation controller the coordinator made for itself —
/// the one that carries Stinsen's delegate proxy.
@MainActor
private final class StinsenRig {
    let coordinator = RevoltCopyCoordinator()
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

/// What an app's own navigation delegate looks like, as far as these tests ask: it counts
/// what it is told. It supplies no transition.
@MainActor
private final class AppNavigationDelegate: NSObject, UINavigationControllerDelegate {
    private(set) var willShowCount = 0
    private(set) var didShowCount = 0
    private(set) var animationQueries = 0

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
        return nil
    }
}

/// A `Transitionable` that finishes at once and counts how often it was asked to run, so a
/// test can tell that the animator really was the delegate that picked the transition.
private final class ImmediateTransition: Transitionable {
    var duration: Double { 0.01 }
    private(set) var animateCount = 0

    func animate(from source: UIViewController, to target: UIViewController, completion: @escaping (Bool) -> Void) {
        animateCount += 1
        completion(true)
    }
}

/// Carries `@Environment(\.dismissMode)` out of the view it belongs to: what a button on the
/// screen calls to close it.
@MainActor
private final class DismissHandoff {
    var dismiss: (() -> Void)?
}

private struct DismissModeScreen: View {
    @Environment(\.dismissMode) private var dismissMode
    let handoff: DismissHandoff

    var body: some View {
        Text("screen").onAppear { handoff.dismiss = { dismissMode() } }
    }
}

// MARK: - Tests

@MainActor
final class RevoltUISystemBoundaryTests: XCTestCase {

    /// How a presentation puts its screen up, and so where "up" is read.
    private enum Shape {
        /// Onto a navigation controller.
        case pushed
        /// As a presented view controller.
        case presented
    }

    private var fixture: HostFixture?
    private var rig: StinsenRig?
    private var plainCoordinator: RevoltCopyCoordinator?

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
        fixture = nil
        rig = nil
        plainCoordinator = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private var coordinator: RevoltCopyCoordinator { rig?.coordinator ?? plainCoordinator! }
    private var navigation: UINavigationController { rig?.navigation ?? fixture!.navigation }
    private var base: UIViewController { rig?.base ?? fixture!.base }
    private var window: UIWindow { rig?.window ?? fixture!.window }

    /// The top presented screen, whichever of the anchor and the navigation controller UIKit
    /// reports it through.
    private var presentedNow: UIViewController? {
        base.presentedViewController ?? navigation.presentedViewController
    }

    /// A coordinator bound to an anchor inside a plain navigation controller.
    private func makePlain() {
        let coordinator = RevoltCopyCoordinator()
        fixture = HostFixture(coordinator: coordinator)
        plainCoordinator = coordinator
    }

    /// A coordinator inside the navigation controller it made itself.
    private func makeStinsen() {
        rig = StinsenRig()
        settle(until: { self.rig?.base.viewIfLoaded?.window != nil })
        XCTAssertNotNil(rig?.base.viewIfLoaded?.window, "the rig never reached a window")
    }

    /// Pumps the run loop until `condition` holds, then stops.
    private func settle(until condition: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// Pumps for `duration` regardless. Only for asserting that something does *not*
    /// happen, which can never be waited for as a condition.
    private func settle(for duration: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(duration))
    }

    private func record(_ id: String) -> RouteRecord? {
        coordinator.stack.value.last { $0.route.name == id }
    }

    private var titles: String {
        navigation.viewControllers.map { $0.title ?? String(describing: type(of: $0)) }.joined(separator: ", ")
    }

    private func isUp(_ screen: UIViewController, as shape: Shape) -> Bool {
        switch shape {
        case .pushed:
            return navigation.topViewController === screen
                && navigation.transitionCoordinator == nil
                && screen.viewIfLoaded?.window != nil
        case .presented:
            return presentedNow === screen && screen.viewIfLoaded?.window != nil
        }
    }

    private func waitUntilUp(_ screen: UIViewController, as shape: Shape) {
        settle(until: { self.isUp(screen, as: shape) })
        if shape == .presented {
            // Asked, not asserted: a presentation in a bare test host may be slow to report
            // that it is over, and what is under test is what happens next.
            settle(until: { !screen.isBeingPresented }, timeout: 2)
        }
    }

    private func isGone(_ screen: UIViewController, as shape: Shape) -> Bool {
        switch shape {
        case .pushed:
            return !screen.isAttachedToHierarchy && navigation.transitionCoordinator == nil
        case .presented:
            return presentedNow == nil
        }
    }

    private func waitUntilGone(_ screen: UIViewController, as shape: Shape) {
        settle(until: { self.isGone(screen, as: shape) })
    }

    /// Routes `content` through the copied presentation and waits until it is what the user
    /// sees. SwiftUI content only: the copies are typed to the hosting controllers their
    /// `make` closures return, and a view controller of another type would fail Stinsen's
    /// own cast.
    @discardableResult
    private func showScreen(
        _ presentation: AnyPresentationType,
        as shape: Shape,
        id: String,
        content: AnyView? = nil,
        onDismiss: (() -> Void)? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> UIViewController? {
        coordinator.route(presentation, to: content ?? AnyView(Text(id)), id: id, onDismiss: onDismiss)
        settle(until: { self.record(id)?.viewController != nil })
        guard let screen = record(id)?.viewController else {
            XCTFail("\(id) was never handed to UIKit. Reported: \(observed)", file: file, line: line)
            return nil
        }
        waitUntilUp(screen, as: shape)
        XCTAssertTrue(isUp(screen, as: shape),
                      "\(id) never came up (navigation holds: \(titles))", file: file, line: line)
        return screen
    }

    /// Pops on the navigation controller itself, and waits until UIKit has let go of the
    /// screen — the coordinator judges "still alive" by whether a screen is attached to
    /// anything.
    @discardableResult
    private func popOutsideTheCoordinator(file: StaticString = #filePath, line: UInt = #line) -> UIViewController? {
        guard let popped = navigation.popViewController(animated: false) else {
            XCTFail("nothing to pop", file: file, line: line)
            return nil
        }
        window.layoutIfNeeded()
        settle(until: { !popped.isAttachedToHierarchy })
        XCTAssertFalse(popped.isAttachedToHierarchy, "the popped screen is still attached", file: file, line: line)
        return popped
    }

    private func assertNavigation(
        holds expected: [UIViewController],
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        settle(until: {
            self.navigation.viewControllers.elementsEqual(expected, by: ===)
                && self.navigation.transitionCoordinator == nil
        })
        XCTAssertTrue(
            navigation.viewControllers.elementsEqual(expected, by: ===),
            "\(message): expected \(expected.count) screens, got [\(titles)]",
            file: file, line: line
        )
    }

    private func assertNothingReported(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(coordinator.failures.isEmpty,
                      "a screen was reported as failed to appear: \(coordinator.failures.map { $0.reason })",
                      file: file, line: line)
        XCTAssertTrue(observed.isEmpty, "something was reported: \(observed)", file: file, line: line)
        XCTAssertTrue(asserted.isEmpty, "something was asserted: \(asserted)", file: file, line: line)
    }

    private func isFrontmostScreen(_ presentation: AnyPresentationType) -> Bool {
        if case .frontmostScreen = presentation.target { return true }
        return false
    }

    // MARK: - Guard: these are the app's presentations, not the library's

    /// A copy called as `.push()` is a different value from the built-in `.push`, and a test
    /// that wrote the second by mistake would be measuring the library's own presentation
    /// and calling it Revolt's. The core tells the two apart by `isBuiltIn`, never by `kind`.
    func testCopiedPresentationsAreTheAppsOwn_notBuiltIn_revoltCopy() {
        let copies: [AnyPresentationType] = [
            .push(),
            .heroPush(),
            .sheet(),
            .fullScreen(),
            .popupModal(),
            .bottomSheet(configure: .strong()),
            .animator(transitions: []),
        ]

        for (index, copy) in copies.enumerated() {
            XCTAssertFalse(copy.isBuiltIn, "copy #\(index) reads as the library's own")
            XCTAssertEqual(copy.kind, .custom, "copy #\(index) declares a kind")
            XCTAssertTrue(isFrontmostScreen(copy), "copy #\(index) is handed the frontmost screen, as the old constructor does")
        }
    }

    // MARK: - Promise 1: UIKit is the truth, and rewinding follows it

    func testExternalPop_thenPopToRoot_closesEverythingThatRemains_revoltCopy() {
        makePlain()
        showScreen(.push(), as: .pushed, id: "a")
        showScreen(.push(), as: .pushed, id: "b")
        showScreen(.push(), as: .pushed, id: "c")

        popOutsideTheCoordinator()
        coordinator.popToRoot()

        assertNavigation(holds: [base], "popToRoot goes all the way back")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    func testExternalPop_thenPopToId_keepsTheNamedScreen_revoltCopy() {
        makePlain()
        let a = showScreen(.push(), as: .pushed, id: "a")
        showScreen(.push(), as: .pushed, id: "b")
        showScreen(.push(), as: .pushed, id: "c")

        popOutsideTheCoordinator()
        XCTAssertTrue(coordinator.popTo(id: "a"))

        guard let a else { return XCTFail("a never came up") }
        assertNavigation(holds: [base, a], "popTo(a) closes b and keeps a")
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    /// The stranger sits above `a`, and `b` goes on top of that. Rewinding to `a` has to take
    /// both: the stranger is in the way, not outside the order.
    func testExternalPush_thenPopToId_closesTheStrangerToo_revoltCopy() {
        makePlain()
        var aDismissed = 0, bDismissed = 0
        let a = showScreen(.push(), as: .pushed, id: "a", onDismiss: { aDismissed += 1 })
        let stranger = UIViewController()
        stranger.title = "stranger"
        navigation.pushViewController(stranger, animated: false)
        window.layoutIfNeeded()
        settle(until: { self.navigation.topViewController === stranger && self.navigation.transitionCoordinator == nil })
        showScreen(.push(), as: .pushed, id: "b", onDismiss: { bDismissed += 1 })

        XCTAssertTrue(coordinator.popTo(id: "a"))

        guard let a else { return XCTFail("a never came up") }
        assertNavigation(holds: [base, a], "popTo(a) closes the stranger as well as b")
        XCTAssertEqual(bDismissed, 1, "b was recorded, so its onDismiss runs")
        XCTAssertEqual(aDismissed, 0)
    }

    func testExternalPush_thenPopToRoot_closesTheStrangerToo_revoltCopy() {
        makePlain()
        showScreen(.push(), as: .pushed, id: "a")
        let stranger = UIViewController()
        navigation.pushViewController(stranger, animated: false)
        window.layoutIfNeeded()
        settle(until: { self.navigation.topViewController === stranger && self.navigation.transitionCoordinator == nil })
        showScreen(.push(), as: .pushed, id: "b")

        coordinator.popToRoot()

        assertNavigation(holds: [base], "popToRoot closes the routes and the stranger")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    /// A sheet over a pushed screen, then everything is closed in one call. The sheet has to
    /// go before the screen it was presented from, and each closes through its own copy of
    /// the app's `dismiss` closure.
    func testSheetOverAPush_popToRoot_closesBothOnce_revoltCopy() {
        makePlain()
        var pushDismissed = 0, sheetDismissed = 0
        showScreen(.push(), as: .pushed, id: "a", onDismiss: { pushDismissed += 1 })
        showScreen(.sheet(), as: .presented, id: "s", onDismiss: { sheetDismissed += 1 })

        coordinator.popToRoot()

        settle(until: { self.presentedNow == nil && self.navigation.viewControllers.count == 1 })
        XCTAssertNil(presentedNow, "the sheet is closed")
        assertNavigation(holds: [base], "and so is the pushed screen")
        XCTAssertEqual(sheetDismissed, 1)
        XCTAssertEqual(pushDismissed, 1)
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    // MARK: - Promise 3: onDismiss runs exactly once

    /// A child coordinator closed from inside, twice, and `popLast` on what is left.
    private func assertClosingTheCoordinator(
        _ presentation: AnyPresentationType,
        as shape: Shape,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        makePlain()
        var fired = 0
        let child = coordinator.route(presentation, to: TestChildCoordinator(), id: "child", onDismiss: { fired += 1 })
        settle(until: { self.record("child")?.viewController != nil })
        guard let screen = record("child")?.viewController else {
            return XCTFail("the coordinator was never shown. Reported: \(observed)", file: file, line: line)
        }
        waitUntilUp(screen, as: shape)

        child.dismissCoordinator()
        waitUntilGone(screen, as: shape)
        settle(until: { fired > 0 })
        XCTAssertEqual(fired, 1, "closed from the coordinator: onDismiss once", file: file, line: line)
        XCTAssertEqual(coordinator.stack.value.count, 0, file: file, line: line)

        // A second tap on the same "Done" button, and a `popLast` with nothing of its own left.
        child.dismissCoordinator()
        coordinator.popLast()
        coordinator.host.reconcile()
        coordinator.host.reconcile()
        settle(for: 0.3)   // asserting that nothing further happens
        XCTAssertEqual(fired, 1, "closing twice did not run onDismiss again", file: file, line: line)
        XCTAssertTrue(asserted.isEmpty, "closing twice asserted: \(asserted)", file: file, line: line)
    }

    func testClosingTheCoordinator_push_firesOnDismissOnce_revoltCopy() {
        assertClosingTheCoordinator(.push(), as: .pushed)
    }

    func testClosingTheCoordinator_sheet_firesOnDismissOnce_revoltCopy() {
        assertClosingTheCoordinator(.sheet(), as: .presented)
    }

    func testClosingTheCoordinator_popupModal_firesOnDismissOnce_revoltCopy() {
        assertClosingTheCoordinator(.popupModal(), as: .presented)
    }

    func testClosingTheCoordinator_fullScreen_firesOnDismissOnce_revoltCopy() {
        assertClosingTheCoordinator(.fullScreen(), as: .presented)
    }

    func testClosingTheCoordinator_bottomSheet_firesOnDismissOnce_revoltCopy() {
        assertClosingTheCoordinator(.bottomSheet(configure: .strong()), as: .presented)
    }

    /// Closed through UIKit by something that is not the coordinator — an outside pop, or a
    /// `dismiss` on the presenter — with no coordinator call to catch it up afterwards.
    ///
    /// A pushed screen is closed in the container Stinsen made, which has the delegate proxy that
    /// notices an outside pop; `inPlainContainer` runs it in one Stinsen did not make instead,
    /// where nothing notices until the coordinator is next called.
    private func assertClosingFromOutside(
        _ presentation: AnyPresentationType,
        as shape: Shape,
        inPlainContainer: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if shape == .pushed && !inPlainContainer { makeStinsen() } else { makePlain() }
        var fired = 0
        guard let screen = showScreen(presentation, as: shape, id: "outside", onDismiss: { fired += 1 }) else { return }

        switch shape {
        case .pushed:
            popOutsideTheCoordinator(file: file, line: line)
        case .presented:
            screen.presentingViewController?.dismiss(animated: false)
            waitUntilGone(screen, as: shape)
        }
        if inPlainContainer {
            // Nothing told the coordinator. The next navigation call brings it up to date.
            coordinator.popToRoot()
        }
        settle(until: { fired > 0 })
        XCTAssertEqual(fired, 1, "closed from outside: onDismiss once", file: file, line: line)

        // Whichever path comes along next does not report it again.
        coordinator.host.reconcile()
        coordinator.host.reconcile()
        coordinator.popToRoot()
        settle(for: 0.3)   // asserting that nothing further happens
        XCTAssertEqual(fired, 1, "later calls did not run onDismiss again", file: file, line: line)
        XCTAssertEqual(coordinator.stack.value.count, 0, file: file, line: line)
        XCTAssertTrue(observed.isEmpty, "closing from outside was reported as a failure: \(observed)", file: file, line: line)
    }

    func testClosingFromOutside_push_firesOnDismissOnce_revoltCopy() {
        assertClosingFromOutside(.push(), as: .pushed)
    }

    func testClosingFromOutside_push_inAPlainContainer_firesOnDismissOnceAfterTheNextCall_revoltCopy() {
        assertClosingFromOutside(.push(), as: .pushed, inPlainContainer: true)
    }

    func testClosingFromOutside_sheet_firesOnDismissOnce_revoltCopy() {
        assertClosingFromOutside(.sheet(), as: .presented)
    }

    func testClosingFromOutside_popupModal_firesOnDismissOnce_revoltCopy() {
        assertClosingFromOutside(.popupModal(), as: .presented)
    }

    func testClosingFromOutside_fullScreen_firesOnDismissOnce_revoltCopy() {
        assertClosingFromOutside(.fullScreen(), as: .presented)
    }

    func testClosingFromOutside_bottomSheet_firesOnDismissOnce_revoltCopy() {
        assertClosingFromOutside(.bottomSheet(configure: .weak()), as: .presented)
    }

    /// Closed by the screen itself, through `@Environment(\.dismissMode)`: the path a close
    /// button takes, which runs Stinsen's `make` handler, then the app's `dismiss` closure,
    /// then UIKit — and is called twice.
    ///
    /// Run in the container Stinsen made, as `assertClosingFromOutside` is, unless
    /// `inPlainContainer`: there the screen is closed from the inside but the container tells
    /// nobody, and the coordinator catches up on its next call.
    private func assertClosingThroughDismissMode(
        _ presentation: AnyPresentationType,
        as shape: Shape,
        inPlainContainer: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if shape == .pushed && !inPlainContainer { makeStinsen() } else { makePlain() }
        var fired = 0
        let handoff = DismissHandoff()
        guard let screen = showScreen(
            presentation,
            as: shape,
            id: "button",
            content: AnyView(DismissModeScreen(handoff: handoff)),
            onDismiss: { fired += 1 }
        ) else { return }
        settle(until: { handoff.dismiss != nil })
        guard let dismiss = handoff.dismiss else {
            return XCTFail("the screen never handed out its dismissMode", file: file, line: line)
        }

        dismiss()
        dismiss()
        waitUntilGone(screen, as: shape)
        if inPlainContainer {
            // Nothing told the coordinator. The next navigation call brings it up to date.
            coordinator.popToRoot()
        }
        settle(until: { fired > 0 })
        XCTAssertEqual(fired, 1, "closed twice through dismissMode: onDismiss once", file: file, line: line)

        coordinator.host.reconcile()
        settle(for: 0.3)   // asserting that nothing further happens
        XCTAssertEqual(fired, 1, file: file, line: line)
        XCTAssertEqual(coordinator.stack.value.count, 0, file: file, line: line)
    }

    func testClosingThroughDismissMode_push_firesOnDismissOnce_revoltCopy() {
        assertClosingThroughDismissMode(.push(), as: .pushed)
    }

    func testClosingThroughDismissMode_push_inAPlainContainer_firesOnDismissOnceAfterTheNextCall_revoltCopy() {
        assertClosingThroughDismissMode(.push(), as: .pushed, inPlainContainer: true)
    }

    func testClosingThroughDismissMode_sheet_firesOnDismissOnce_revoltCopy() {
        assertClosingThroughDismissMode(.sheet(), as: .presented)
    }

    func testClosingThroughDismissMode_popupModal_firesOnDismissOnce_revoltCopy() {
        assertClosingThroughDismissMode(.popupModal(), as: .presented)
    }

    func testClosingThroughDismissMode_bottomSheet_firesOnDismissOnce_revoltCopy() {
        assertClosingThroughDismissMode(.bottomSheet(configure: .weak()), as: .presented)
    }

    /// The bottom sheet's own `onDidDismiss` is the app's, run from `viewDidDisappear`. It
    /// is not Stinsen's `onDismiss`, and closing the screen has to run each once.
    func testBottomSheet_onDidDismissAndOnDismiss_eachRunOnce_revoltCopy() {
        makePlain()
        var didDismiss = 0
        var fired = 0
        guard let screen = showScreen(
            .bottomSheet(configure: .weak(), onDidDismiss: { didDismiss += 1 }),
            as: .presented,
            id: "sheet",
            onDismiss: { fired += 1 }
        ) else { return }

        coordinator.popLast()
        waitUntilGone(screen, as: .presented)
        settle(until: { fired > 0 && didDismiss > 0 })

        XCTAssertEqual(fired, 1, "Stinsen's onDismiss")
        XCTAssertEqual(didDismiss, 1, "the sheet's own onDidDismiss")
    }

    // MARK: - Promise 4: one at a time, and arrival is judged

    /// The presentation returned and its screen is on screen: arrived, with nothing reported.
    private func assertArrives(
        _ presentation: AnyPresentationType,
        as shape: Shape,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        makePlain()
        guard showScreen(presentation, as: shape, id: "arrive", file: file, line: line) != nil else { return }

        settle(until: { self.record("arrive")?.state == .live })
        XCTAssertTrue(record("arrive")?.state == .live, "the screen is on screen, so it is live", file: file, line: line)
        assertNothingReported(file: file, line: line)
    }

    func testArrival_push_isJudgedArrived_revoltCopy() {
        assertArrives(.push(), as: .pushed)
    }

    func testArrival_heroPush_isJudgedArrived_revoltCopy() {
        assertArrives(.heroPush(), as: .pushed)
    }

    /// `animated: false` has no transition coordinator to wait for, which is the other way a
    /// push can arrive.
    func testArrival_unanimatedHeroPush_isJudgedArrived_revoltCopy() {
        assertArrives(.heroPush(navigation: HeroNavigation(insertion: .none, removal: .none)), as: .pushed)
    }

    func testArrival_sheet_isJudgedArrived_revoltCopy() {
        assertArrives(.sheet(), as: .presented)
    }

    func testArrival_popupModal_isJudgedArrived_revoltCopy() {
        assertArrives(.popupModal(), as: .presented)
    }

    func testArrival_fullScreen_isJudgedArrived_revoltCopy() {
        assertArrives(.fullScreen(), as: .presented)
    }

    func testArrival_bottomSheet_isJudgedArrived_revoltCopy() {
        assertArrives(.bottomSheet(configure: .strong()), as: .presented)
    }

    /// With a transition, so `setupAnimator` runs and the animator takes the delegate slot. Called the
    /// way the app calls it: `.animator(transition)`, the variadic overload.
    func testArrival_animator_isJudgedArrived_revoltCopy() {
        assertArrives(.animator(AnimatorTransition(transition: ImmediateTransition())), as: .pushed)
    }

    /// Two copied pushes requested in the same turn. UIKit discards a push issued while
    /// another is starting, so the second must not be handed over until the first is over.
    func testTwoPushRequests_goOneAtATime_revoltCopy() {
        makePlain()

        coordinator.route(.push(), to: Text("first"), id: "first")
        coordinator.route(.push(), to: Text("second"), id: "second")

        XCTAssertEqual(navigation.viewControllers.count, 2, "only the first was handed to UIKit")
        XCTAssertEqual(coordinator.stack.value.map(\.state), [.live, .pending],
                       "the first arrived on return; the second is waiting its turn")

        settle(until: { self.navigation.viewControllers.count == 3 })

        XCTAssertEqual(navigation.viewControllers.count, 3, "and the second follows")
        settle(until: { self.coordinator.stack.value.map(\.state) == [.live, .live] })
        XCTAssertEqual(coordinator.stack.value.map(\.state), [.live, .live])
        assertNothingReported()
    }

    func testTwoSheetRequests_goOneAtATime_revoltCopy() {
        makePlain()

        coordinator.route(.sheet(), to: Text("first"), id: "first")
        coordinator.route(.sheet(), to: Text("second"), id: "second")

        let first = presentedNow
        XCTAssertNotNil(first, "the first was presented")
        XCTAssertNil(first?.presentedViewController, "the second was not handed over on top of it")
        XCTAssertEqual(coordinator.stack.value.map(\.state), [.live, .pending])

        settle(until: { first?.presentedViewController != nil })

        XCTAssertNotNil(first?.presentedViewController, "and follows once the first is over")
        assertNothingReported()
    }

    /// A push and then a sheet from the pushed screen: the sheet waits for the push to end,
    /// because the screen it presents from is the one still arriving.
    func testPushThenSheetRequests_goOneAtATime_revoltCopy() {
        makePlain()

        coordinator.route(.push(), to: Text("first"), id: "first")
        coordinator.route(.sheet(), to: Text("second"), id: "second")

        XCTAssertEqual(navigation.viewControllers.count, 2, "the push was handed to UIKit")
        XCTAssertNil(presentedNow, "the sheet was not handed over while the push was starting")

        settle(until: { self.presentedNow != nil })

        XCTAssertNotNil(presentedNow, "and follows once the push is over")
        XCTAssertEqual(navigation.viewControllers.count, 2)
        assertNothingReported()
    }

    // MARK: - Promise 7: mixing with what Stinsen does not own

    /// The copied push resolves a navigation controller for itself, and in a container
    /// Stinsen made the one it finds is that one.
    func testStinsenContainer_copyPush_pushesOntoIt_revoltCopy() {
        makeStinsen()

        let screen = showScreen(.push(), as: .pushed, id: "a")

        XCTAssertEqual(navigation.viewControllers.count, 2, "base and the pushed screen")
        XCTAssertTrue(screen?.navigationController === navigation)
        XCTAssertTrue(navigation.delegate is NavigationDelegateProxy, "the proxy is still in the slot")
        assertNothingReported()
    }

    /// An outside pop of a copied push, in a container Stinsen made: `onDismiss` runs once and
    /// the stack is right, with no navigation call and no lifecycle signal from the test.
    ///
    /// The screen forwards appearance callbacks, so its probe hears the pop as well; see the
    /// file header on what this does and does not show about the proxy.
    func testStinsenContainer_externalPop_ofACopyPush_isNoticedAtOnce_revoltCopy() {
        makeStinsen()
        var fired = 0
        showScreen(.push(), as: .pushed, id: "a", onDismiss: { fired += 1 })

        popOutsideTheCoordinator()
        settle(until: { fired > 0 })

        XCTAssertEqual(fired, 1, "noticed at the pop, with no coordinator call in between")
        XCTAssertTrue(coordinator.stack.value.isEmpty, "the stack is already right")
        XCTAssertNil(coordinator.stack.currentRouteKey)

        coordinator.host.reconcile()
        coordinator.host.reconcile()
        coordinator.popToRoot()
        settle(for: 0.3)   // asserting that nothing further happens
        XCTAssertEqual(fired, 1, "and not reported again")
    }

    /// `animator(transitions:)` takes the navigation delegate slot with `setupAnimator` and
    /// gives it back from the animator's `deinit`, which runs when the screen it hangs on is
    /// released. Through both, Stinsen goes on noticing a pop, and the app's own delegate is
    /// served again once the slot is handed back.
    ///
    /// The animator here is the original delegate handling on a stand-in transition driver
    /// (see Doubles.swift). The case of two animators stacked on one container
    /// (`setupAnimator`, then `setupInteraction`) is not asked: it is handed to U2.
    func testAnimator_borrowsTheDelegateSlot_andStinsenKeepsNoticing_revoltCopy() {
        makeStinsen()
        let app = AppNavigationDelegate()
        navigation.delegate = app
        XCTAssertTrue(navigation.delegate is NavigationDelegateProxy, "the app's delegate is behind the proxy")

        let transition = ImmediateTransition()
        var animatedDismissed = 0
        weak var weakScreen: UIViewController?

        autoreleasepool {
            let screen = showScreen(
                .animator(AnimatorTransition(transition: transition)),
                as: .pushed,
                id: "animated",
                onDismiss: { animatedDismissed += 1 }
            )
            weakScreen = screen

            // While the animator has the slot.
            XCTAssertTrue(navigation.delegate is NavigationDelegateProxy,
                          "the animator took the slot and the proxy was put back in it")
            XCTAssertGreaterThanOrEqual(transition.animateCount, 1,
                                        "the animator is the delegate that picked the transition")

            popOutsideTheCoordinator()
            settle(until: { animatedDismissed > 0 })
            XCTAssertEqual(animatedDismissed, 1, "noticed while the animator held the slot")
        }

        // The animator is given back when the screen it hangs on is released.
        settle(until: { weakScreen == nil })
        XCTAssertNil(weakScreen, "the popped screen was never released, so the animator never gave the slot back")

        XCTAssertTrue(navigation.delegate is NavigationDelegateProxy, "the proxy is in the slot after the hand-back")

        // The app is served again: a navigation after the hand-back reaches its delegate.
        let didShowBefore = app.didShowCount
        let queriesBefore = app.animationQueries
        var nextDismissed = 0
        showScreen(.push(), as: .pushed, id: "next", onDismiss: { nextDismissed += 1 })
        settle(until: { app.didShowCount > didShowBefore })
        XCTAssertGreaterThan(app.didShowCount, didShowBefore, "the app's delegate hears didShow again")
        XCTAssertGreaterThan(app.animationQueries, queriesBefore, "and is asked for the transition again")

        // And Stinsen still notices.
        popOutsideTheCoordinator()
        settle(until: { nextDismissed > 0 })
        XCTAssertEqual(nextDismissed, 1, "noticed after the slot was handed back")
    }

    // MARK: - Promise 2, current behaviour only

    /// What the old constructor leaves to the closure: the copied `push()` is handed the
    /// frontmost screen and looks for a navigation controller itself, and when there is none
    /// it returns having done nothing. This pins that it still does, so that the day the core
    /// hands the navigation controller over, this test is the one that has to change and says
    /// what it used to be.
    ///
    /// Not a verdict on promise 2. Its subject is the new constructor, which the copy does not use.
    func testPushStillSearchesForItsNavigationController_CurrentBehavior_revoltCopy() {
        let presentation = AnyPresentationType.push()
        XCTAssertTrue(isFrontmostScreen(presentation),
                      "the core hands it the frontmost screen, not a navigation controller")

        // A parent that is not inside a navigation controller and is not one, but has one as
        // a child. A built-in push reads `parent.navigationController` and would find
        // nothing here; the copy's search goes down into the children.
        let outer = UIViewController()
        let inner = UINavigationController(rootViewController: UIViewController())
        outer.addChild(inner)
        outer.view.addSubview(inner.view)
        inner.didMove(toParent: outer)
        XCTAssertNil(outer.navigationController, "the premise: the parent has no navigation controller of its own")

        let found = presentation.makeViewController(content: Text("searched"))
        presentation.presented(parent: outer, content: found, onAppeared: {}, onDismissed: {})

        XCTAssertTrue(inner.viewControllers.contains { $0 === found },
                      "the copy searched the parent's children and pushed onto the one it found")

        // And with nothing to find, it does nothing and says nothing.
        let lonely = UIViewController()
        let unplaced = presentation.makeViewController(content: Text("nowhere"))
        presentation.presented(parent: lonely, content: unplaced, onAppeared: {}, onDismissed: {})

        XCTAssertNil(unplaced.parent, "nothing was pushed anywhere")
        XCTAssertTrue(observed.isEmpty && asserted.isEmpty,
                      "and nothing was reported: the silent no-op the old constructor allows")
    }
}
