//
//  MixedNavigationTests.swift
//  StinsenHostedTests
//
//  U1-D-hosted. The tests of `Tests/StinsenTests/MixedNavigationTests.swift` that put a real
//  sheet or modal up over a coordinator's screens and wait for UIKit to finish it. A bare XCTest
//  host never finishes a present transition, so they could not stand there; the example app
//  (TEST_HOST) can.
//
//  Moved, not rewritten: each test has its original name and body, and so do the helpers it
//  calls. What differs from the original is the fixture: `Rig` takes its window from
//  `AppHostWindow` (a window on the app's scene) where the original builds a `UIWindow(frame:)`
//  with no scene. The two kinds of navigation container, and why `SilentScreen` exists, are in
//  the original's header.
//
//  `TestNavigationCoordinator` is `Tests/StinsenTests/TestCoordinators.swift`, referenced.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

// MARK: - Fixtures

/// Carries `@Environment(\.dismiss)` out of the view it belongs to.
@MainActor
private final class DismissHandoff {
    var dismiss: (() -> Void)? {
        didSet { if dismiss != nil { onSet?() } }
    }
    /// Called once the view has handed its dismiss action over.
    var onSet: (() -> Void)?
}
private struct DismissingScreen: View {
    @Environment(\.dismiss) private var dismiss
    let handoff: DismissHandoff

    var body: some View {
        Text("modal").onAppear { handoff.dismiss = { dismiss() } }
    }
}
/// A window, a navigation controller and a coordinator inside it.
@MainActor
private final class Rig {

    enum Container {
        /// `coordinator.navigationController()`.
        case stinsen
        /// What an app or a library builds: a plain controller around `viewController()`.
        case plain
    }

    let coordinator = TestNavigationCoordinator()
    let window: UIWindow
    let navigation: UINavigationController

    var base: UIViewController { navigation.viewControllers[0] }

    init(_ container: Container) {
        switch container {
        case .stinsen:
            navigation = coordinator.navigationController()
        case .plain:
            navigation = UINavigationController(rootViewController: coordinator.viewController())
        }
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
// MARK: - Tests

@MainActor
final class MixedNavigationTests: XCTestCase {

    private var rig: Rig!

    private var coordinator: TestNavigationCoordinator { rig.coordinator }
    private var navigation: UINavigationController { rig.navigation }

    override func tearDown() {
        rig = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeRig(_ container: Rig.Container) {
        rig = Rig(container)
        // The coordinator can present from `base` once it is in a window, and not before.
        Await.awaitObserved("the rig reaches a window", timeout: 3) { self.rig.base.viewIfLoaded?.window != nil }
        XCTAssertNotNil(rig.base.viewIfLoaded?.window, "the rig never reached a window")
    }

    private func screen(_ title: String) -> UIViewController {
        let controller = UIViewController()
        controller.title = title
        return controller
    }

    private var titles: String {
        navigation.viewControllers.map { $0.title ?? "?" }.joined(separator: ", ")
    }

    /// Routes `controller` through the coordinator and waits until it is what the user sees.
    @discardableResult
    private func push(_ controller: UIViewController, id: String, onDismiss: (() -> Void)? = nil) -> UIViewController {
        coordinator.route(.push, to: controller, id: id, onDismiss: onDismiss)
        Await.awaitHostIdle(of: [coordinator.host], "\(id) reaches the top and UIKit is settled", until: {
            self.navigation.topViewController === controller
                && self.navigation.transitionCoordinator == nil
                && controller.viewIfLoaded?.window != nil
        }, timeout: 3)
        XCTAssertTrue(navigation.topViewController === controller, "\(id) never reached the top: \(titles)")
        return controller
    }

    private func presentSheet(from presenter: UIViewController) -> UIViewController {
        let sheet = screen("sheet")
        sheet.modalPresentationStyle = .pageSheet
        Await.awaitCallback("the sheet is presented", timeout: 3) { fulfill in
            presenter.present(sheet, animated: false) { fulfill() }
        }
        rig.window.layoutIfNeeded()
        XCTAssertNotNil(sheet.presentingViewController, "the sheet never came up")
        return sheet
    }

    private func routeModalAndWaitForIt(onDismiss: @escaping () -> Void, content: some View) -> UIViewController? {
        coordinator.route(.modal, to: content, id: "modal", onDismiss: onDismiss)
        Await.awaitHostIdle(of: [coordinator.host], "the modal is up", until: {
            guard let modal = self.coordinator.stack.value.last?.viewController else { return false }
            return modal.presentingViewController != nil && modal.viewIfLoaded?.window != nil && !modal.isBeingPresented
        }, timeout: 3)
        let modal = coordinator.stack.value.last?.viewController
        XCTAssertNotNil(modal?.presentingViewController, "the modal never came up")
        return modal
    }

    /// A modal screen closed from the inside is a sheet-style closure: it is reported at
    /// the latest on the next navigation call (`values.md` §4, promise 7c), and sooner when
    /// the screen's own lifecycle signal lands after UIKit has let go of it. Which of the
    /// two happened is printed; what is asserted is that by the next call it was reported,
    /// and only once.
    private func assertClosedExactlyOnce(fired: () -> Int, after what: String, file: StaticString = #filePath, line: UInt = #line) {
        // Not a sentinel: this observes what happens before any further call, and a sentinel route is one.
        // The report may legitimately wait for the next call (see above), so this only lets the host
        // finish what it has in flight before sampling `fired`; the popToRoot below is the next call.
        Await.awaitHostIdle(of: [coordinator.host], "the host has finished what it had in flight after the dismissal", timeout: 1.5)
        let immediately = fired()
        print("DISMISS_OBSERVATION \(what): onDismiss runs before any further call = \(immediately == 1)")

        coordinator.popToRoot()
        coordinator.host.reconcile()

        XCTAssertEqual(fired(), 1, "reported once, by the next call at the latest", file: file, line: line)
        XCTAssertTrue(coordinator.stack.value.isEmpty, file: file, line: line)
    }

    // MARK: - Moved tests

    func testSheetOverARoute_popLast_closesOnlyTheSheet() {
        makeRig(.stinsen)
        var aFired = 0, bFired = 0
        let a = push(screen("a"), id: "a", onDismiss: { aFired += 1 })
        let b = push(screen("b"), id: "b", onDismiss: { bFired += 1 })
        let sheet = presentSheet(from: b)

        coordinator.popLast()
        Await.awaitHostIdle(of: [coordinator.host], "the sheet is closed", until: { sheet.presentingViewController == nil && !sheet.isBeingDismissed }, timeout: 3)

        XCTAssertNil(sheet.presentingViewController, "the sheet was the top screen, so it is what popLast closed")
        XCTAssertTrue(navigation.viewControllers.elementsEqual([rig.base, a, b], by: ===), "[\(titles)]")
        XCTAssertEqual(aFired, 0)
        XCTAssertEqual(bFired, 0, "b was never asked to close")
        XCTAssertEqual(coordinator.stack.value.map(\.route.name), ["a", "b"])
    }

    func testSheetOverARoute_popToRoot_closesTheSheetAndEveryRoute() {
        makeRig(.stinsen)
        var aFired = 0, bFired = 0
        push(screen("a"), id: "a", onDismiss: { aFired += 1 })
        let b = push(screen("b"), id: "b", onDismiss: { bFired += 1 })
        let sheet = presentSheet(from: b)

        coordinator.popToRoot()
        Await.awaitHostIdle(of: [coordinator.host], "the sheet and every route are closed", until: {
            sheet.presentingViewController == nil
                && self.navigation.viewControllers.count == 1
                && self.navigation.transitionCoordinator == nil
        }, timeout: 3)

        XCTAssertNil(sheet.presentingViewController)
        XCTAssertTrue(navigation.viewControllers.elementsEqual([rig.base], by: ===), "[\(titles)]")
        XCTAssertEqual(aFired, 1)
        XCTAssertEqual(bFired, 1)
        XCTAssertTrue(coordinator.stack.value.isEmpty)
    }

    /// The same path as `@Environment(\.dismiss)` — the screen closes itself and nothing
    /// asks the coordinator — driven through UIKit.
    func testModalScreen_dismissedThroughUIKit_firesOnDismissOnce() {
        makeRig(.stinsen)
        var fired = 0
        guard let modal = routeModalAndWaitForIt(onDismiss: { fired += 1 }, content: Text("modal")) else { return }

        modal.presentingViewController?.dismiss(animated: false)
        assertClosedExactlyOnce(fired: { fired }, after: "UIKit dismiss")
    }

    /// The real thing. It differs from the UIKit test only in who calls `dismiss`: SwiftUI
    /// asks the hosting controller's presenter on the screen's behalf.
    func testModalScreen_dismissedThroughEnvironmentDismiss_firesOnDismissOnce() {
        makeRig(.stinsen)
        var fired = 0
        let handoff = DismissHandoff()
        guard let modal = routeModalAndWaitForIt(onDismiss: { fired += 1 }, content: DismissingScreen(handoff: handoff)) else { return }
        Await.awaitCallback("the view hands over its dismiss action", timeout: 3) { fulfill in
            if handoff.dismiss != nil { fulfill() } else { handoff.onSet = fulfill }
        }
        XCTAssertNotNil(handoff.dismiss, "the view never appeared, so there is no dismiss action to call")

        handoff.dismiss?()
        Await.awaitHostIdle(of: [coordinator.host], "SwiftUI has closed the modal", until: { modal.presentingViewController == nil }, timeout: 3)
        XCTAssertNil(modal.presentingViewController, "SwiftUI closed the modal")
        assertClosedExactlyOnce(fired: { fired }, after: "environment dismiss")
    }
}
