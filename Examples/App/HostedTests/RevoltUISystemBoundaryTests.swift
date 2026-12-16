//
//  RevoltUISystemBoundaryTests.swift
//  StinsenHostedTests
//
//  U1-D-hosted. The tests of `Tests/StinsenTests/RevoltUISystemBoundaryTests.swift` that put a
//  real presented screen up and wait for UIKit to finish it: the presented shapes of the
//  copied presentations (sheet, popup, full screen, bottom sheet) and the sheet over a push.
//  A bare XCTest host never finishes a present transition, so they could not stand there; the
//  example app (TEST_HOST) can.
//
//  Moved, not rewritten: each test below has its original name and body, and so do the
//  helpers they call. What differs from the original is the fixture: `HostFixture` here is
//  `AppHostFixture` (a window on the app's scene) where the original's is a `UIWindow(frame:)`
//  with no scene, and `StinsenRig` takes its window from `AppHostWindow`. The promises asked,
//  and what they cannot say, are in the original's header.
//
//  The copies of RevoltUISystem's presentations are the same files the original reads
//  (`Tests/StinsenTests/RevoltUISystemCopy/`), referenced by this target, not copied.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

// MARK: - Fixtures

/// The one swap: the original's `HostFixture` builds a window with no scene.
private typealias HostFixture = AppHostFixture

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
        window = AppHostWindow.make()
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        window.layoutIfNeeded()
    }

    deinit {
        window.isHidden = true
    }
}
/// Carries `@Environment(\.dismissMode)` out of the view it belongs to: what a button on the
/// screen calls to close it.
@MainActor
private final class DismissHandoff {
    var dismiss: (() -> Void)? {
        didSet { onHandedOut?() }
    }
    /// Called when `dismiss` is set, so a test can end its wait on the hand-out itself.
    var onHandedOut: (() -> Void)?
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
        Await.awaitObserved("the rig reached a window", timeout: 3) { self.rig?.base.viewIfLoaded?.window != nil }
        XCTAssertNotNil(rig?.base.viewIfLoaded?.window, "the rig never reached a window")
    }

    /// Returns once the coordinator's host has nothing in flight and `condition` holds.
    private func awaitIdle(_ what: String, timeout: TimeInterval = 3, until condition: @escaping () -> Bool) {
        Await.awaitHostIdle(of: [coordinator.host], what, until: condition, timeout: timeout)
    }

    /// A sentinel for "nothing further happens": one more route on the same host. Once it is live, everything
    /// queued before it has been handled, so what the test counts afterwards is what those calls did.
    private func awaitSentinel(_ presentation: AnyPresentationType) {
        coordinator.route(presentation, to: Text("sentinel"), id: "sentinel")
        awaitIdle("the sentinel route after the close is live") { self.record("sentinel")?.state == .live }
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
        awaitIdle("the screen is up") { self.isUp(screen, as: shape) }
        if shape == .presented {
            // Asked, not asserted: a presentation in a bare test host may be slow to report
            // that it is over, and what is under test is what happens next.
            Await.awaitHostIdle(of: [coordinator.host], "the presentation reports that it is over",
                                until: { !screen.isBeingPresented }, timeout: 2, failsOnTimeout: false)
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
        awaitIdle("the screen is gone") { self.isGone(screen, as: shape) }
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
        awaitIdle("\(id) was handed to UIKit") { self.record(id)?.viewController != nil }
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
        awaitIdle("UIKit let go of the popped screen") { !popped.isAttachedToHierarchy }
        XCTAssertFalse(popped.isAttachedToHierarchy, "the popped screen is still attached", file: file, line: line)
        return popped
    }

    private func assertNavigation(
        holds expected: [UIViewController],
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        awaitIdle("the navigation holds the expected screens") {
            self.navigation.viewControllers.elementsEqual(expected, by: ===)
                && self.navigation.transitionCoordinator == nil
        }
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

    /// The presentation returned and its screen is on screen: arrived, with nothing reported.
    private func assertArrives(
        _ presentation: AnyPresentationType,
        as shape: Shape,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        makePlain()
        guard showScreen(presentation, as: shape, id: "arrive", file: file, line: line) != nil else { return }

        awaitIdle("the arrived screen is live") { self.record("arrive")?.state == .live }
        XCTAssertTrue(record("arrive")?.state == .live, "the screen is on screen, so it is live", file: file, line: line)
        assertNothingReported(file: file, line: line)
    }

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
        awaitIdle("the child was handed to UIKit") { self.record("child")?.viewController != nil }
        guard let screen = record("child")?.viewController else {
            return XCTFail("the coordinator was never shown. Reported: \(observed)", file: file, line: line)
        }
        waitUntilUp(screen, as: shape)

        child.dismissCoordinator()
        waitUntilGone(screen, as: shape)
        awaitIdle("onDismiss ran") { fired > 0 }
        XCTAssertEqual(fired, 1, "closed from the coordinator: onDismiss once", file: file, line: line)
        XCTAssertEqual(coordinator.stack.value.count, 0, file: file, line: line)

        // A second tap on the same "Done" button, and a `popLast` with nothing of its own left.
        child.dismissCoordinator()
        coordinator.popLast()
        coordinator.host.reconcile()
        coordinator.host.reconcile()
        awaitSentinel(presentation)
        XCTAssertEqual(fired, 1, "closing twice did not run onDismiss again", file: file, line: line)
        XCTAssertTrue(asserted.isEmpty, "closing twice asserted: \(asserted)", file: file, line: line)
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
        awaitIdle("onDismiss ran") { fired > 0 }
        XCTAssertEqual(fired, 1, "closed from outside: onDismiss once", file: file, line: line)

        // Whichever path comes along next does not report it again.
        coordinator.host.reconcile()
        coordinator.host.reconcile()
        coordinator.popToRoot()
        XCTAssertEqual(coordinator.stack.value.count, 0, file: file, line: line)
        awaitSentinel(presentation)
        XCTAssertEqual(fired, 1, "later calls did not run onDismiss again", file: file, line: line)
        XCTAssertTrue(observed.isEmpty, "closing from outside was reported as a failure: \(observed)", file: file, line: line)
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
        Await.awaitCallback("the screen handed out its dismissMode", timeout: 3) { fulfill in
            if handoff.dismiss != nil { fulfill(); return }
            handoff.onHandedOut = {
                handoff.onHandedOut = nil
                fulfill()
            }
        }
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
        awaitIdle("onDismiss ran") { fired > 0 }
        XCTAssertEqual(fired, 1, "closed twice through dismissMode: onDismiss once", file: file, line: line)

        coordinator.host.reconcile()
        XCTAssertEqual(coordinator.stack.value.count, 0, file: file, line: line)
        awaitSentinel(presentation)
        XCTAssertEqual(fired, 1, file: file, line: line)
    }

    // MARK: - Moved tests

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
        awaitIdle("onDismiss and onDidDismiss ran") { fired > 0 && didDismiss > 0 }

        XCTAssertEqual(fired, 1, "Stinsen's onDismiss")
        XCTAssertEqual(didDismiss, 1, "the sheet's own onDidDismiss")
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

    func testClosingThroughDismissMode_sheet_firesOnDismissOnce_revoltCopy() {
        assertClosingThroughDismissMode(.sheet(), as: .presented)
    }

    func testClosingThroughDismissMode_popupModal_firesOnDismissOnce_revoltCopy() {
        assertClosingThroughDismissMode(.popupModal(), as: .presented)
    }

    func testClosingThroughDismissMode_bottomSheet_firesOnDismissOnce_revoltCopy() {
        assertClosingThroughDismissMode(.bottomSheet(configure: .weak()), as: .presented)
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

        awaitIdle("the sheet and the pushed screen are closed") {
            self.presentedNow == nil && self.navigation.viewControllers.count == 1
        }
        XCTAssertNil(presentedNow, "the sheet is closed")
        assertNavigation(holds: [base], "and so is the pushed screen")
        XCTAssertEqual(sheetDismissed, 1)
        XCTAssertEqual(pushDismissed, 1)
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    func testTwoSheetRequests_goOneAtATime_revoltCopy() {
        makePlain()

        coordinator.route(.sheet(), to: Text("first"), id: "first")
        coordinator.route(.sheet(), to: Text("second"), id: "second")

        let first = presentedNow
        XCTAssertNotNil(first, "the first was presented")
        XCTAssertNil(first?.presentedViewController, "the second was not handed over on top of it")
        XCTAssertEqual(coordinator.stack.value.map(\.state), [.live, .pending])

        awaitIdle("the second follows once the first is over") { first?.presentedViewController != nil }

        XCTAssertNotNil(first?.presentedViewController, "and follows once the first is over")
        assertNothingReported()
    }
}
