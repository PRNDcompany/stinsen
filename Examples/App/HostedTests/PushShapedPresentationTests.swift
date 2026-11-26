//
//  PushShapedPresentationTests.swift
//  StinsenHostedTests
//
//  U1-D-hosted. The four tests of `Tests/StinsenTests/PushShapedPresentationTests.swift` that put
//  a modal up and wait for UIKit to finish it: a push goes into the navigation container the
//  frontmost screen holds, whether that is a modal's own or a child coordinator's shown modally.
//  A bare XCTest host never finishes a present transition, so they could not stand there; the
//  example app (TEST_HOST) can.
//
//  Moved, not rewritten: the original names and bodies, and the helpers they call. What differs
//  is the fixture: `HostFixture` here is `AppHostFixture`, a window on the app's scene. The
//  promise asked is in the original's header; `ScreenChainTests` asks the same rule without a window.
//
//  `TestChildCoordinator` is `Tests/StinsenTests/TestCoordinators.swift`, referenced.
//

import XCTest
@testable import Stinsen
import SwiftUI
import UIKit

/// The one swap: the original's `HostFixture` builds a window with no scene.
private typealias HostFixture = AppHostFixture

@MainActor
final class PushShapedPresentationTests: XCTestCase {

    private var asserted: [String] = []
    private var originalHandler: ((String) -> Void)!

    override func setUp() {
        super.setUp()
        asserted = []
        originalHandler = PresentationMisuse.assertHandler
        // `assertionFailure` ends the process, so DEBUG's half of a report goes to a recorder.
        PresentationMisuse.assertHandler = { [unowned self] message in self.asserted.append(message) }
    }

    override func tearDown() {
        PresentationMisuse.assertHandler = originalHandler
        originalHandler = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A plain screen that *holds* `navigation` — the shape a SwiftUI `NavigationView`
    /// takes from UIKit, and what a coordinator wrapped in one is when it is presented.
    ///
    /// Not the navigation controller presented as itself: a container turns appearance
    /// forwarding off, so the lifecycle probe on it is silent and the queue would wait for
    /// the watchdog instead of the screen's arrival.
    private func holder(of navigation: UINavigationController) -> UIViewController {
        let holder = UIViewController()
        holder.loadViewIfNeeded()
        holder.addChild(navigation)
        navigation.view.frame = holder.view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.view.addSubview(navigation.view)
        navigation.didMove(toParent: holder)
        return holder
    }

    /// Puts a screen inside a navigation controller of its own over the anchor, and waits
    /// until it is up and still.
    private func presentModalInsideNavigation(
        _ coordinator: PushCoordinator,
        _ fixture: HostFixture
    ) -> UINavigationController {
        let modalNavigation = UINavigationController(rootViewController: UIViewController())
        let modal = holder(of: modalNavigation)
        coordinator.route(.modal, to: modal)
        waitUntilStill(modal, fixture)
        return modalNavigation
    }

    private func waitUntilStill(_ modal: UIViewController, _ fixture: HostFixture) {
        fixture.settle(until: {
            fixture.base.presentedViewController === modal
                && !modal.isBeingPresented
                && modal.transitionCoordinator == nil
        })
        XCTAssertTrue(fixture.base.presentedViewController === modal, "precondition: the modal is up")
    }

    // MARK: - Moved tests

    /// A modal wrapped in a navigation controller of its own: the push goes there. This is
    /// the behaviour of the core before the target existed (the walk descends into the
    /// navigation controller a presented screen holds), pinned so the move to "the core
    /// decides" does not quietly change it.
    func testCustomPush_insideAModalWithItsOwnNavigation_goesToThatNavigation() {
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let modalNavigation = presentModalInsideNavigation(coordinator, fixture)
        var received: UINavigationController?

        coordinator.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    received = navigation
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: Text("inside the modal")
        )
        fixture.settle(until: { modalNavigation.viewControllers.count == 2 })

        XCTAssertTrue(received === modalNavigation, "the modal's own navigation controller")
        XCTAssertEqual(modalNavigation.viewControllers.count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1,
                       "and not the one underneath it, which the modal covers")
    }

    func testBuiltInPush_insideAModalWithItsOwnNavigation_goesToThatNavigation() {
        let coordinator = PushCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let modalNavigation = presentModalInsideNavigation(coordinator, fixture)

        coordinator.route(.push, to: Text("inside the modal"))
        fixture.settle(until: { modalNavigation.viewControllers.count == 2 })

        XCTAssertEqual(modalNavigation.viewControllers.count, 2)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
    }

    /// Pins what happens today, not a promise. A child coordinator in a navigation
    /// controller of its own is shown modally, and then the *parent* pushes. The frontmost
    /// screen is the child's, so its navigation controller is the one the core picks: the
    /// parent's screen lands inside the child's flow, not on the parent's stack.
    ///
    /// Whether that is right is a policy question for later ("one anchor per coordinator"
    /// pulls the other way). What it is today is written down here so a change to the rule
    /// has to say so.
    func testParentPush_whileAChildCoordinatorIsShownModally_CurrentBehavior_goesIntoTheChildsNavigation() {
        let parent = PushCoordinator()
        let fixture = HostFixture(coordinator: parent)
        let child = TestChildCoordinator()
        let childNavigation = child.navigationController()
        let modal = holder(of: childNavigation)
        parent.route(.modal, to: modal)
        waitUntilStill(modal, fixture)
        var received: UINavigationController?
        let pushed = UIViewController()

        parent.route(
            AnyPresentationType(
                make: { content, _ -> UIViewController in UIHostingController(rootView: content) },
                push: { navigation, viewController in
                    received = navigation
                    navigation.pushViewController(viewController, animated: false)
                },
                dismiss: { _ in }
            ),
            to: pushed
        )
        fixture.settle(until: { childNavigation.viewControllers.count == 2 })

        XCTAssertTrue(received === childNavigation, "the child's navigation controller")
        XCTAssertTrue(childNavigation.viewControllers.last === pushed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1,
                       "the parent's own navigation controller got nothing")
    }

    /// Same pin as the custom one, for the push people actually write.
    func testParentBuiltInPush_whileAChildCoordinatorIsShownModally_CurrentBehavior_goesIntoTheChildsNavigation() {
        let parent = PushCoordinator()
        let fixture = HostFixture(coordinator: parent)
        let child = TestChildCoordinator()
        let childNavigation = child.navigationController()
        let modal = holder(of: childNavigation)
        parent.route(.modal, to: modal)
        waitUntilStill(modal, fixture)
        let pushed = UIViewController()

        parent.route(.push, to: pushed)
        fixture.settle(until: { childNavigation.viewControllers.count == 2 })

        XCTAssertTrue(childNavigation.viewControllers.last === pushed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1,
                       "the parent's own navigation controller got nothing")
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
