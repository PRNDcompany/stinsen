//
//  ExternalNavigationCurrentReadsTests.swift
//  StinsenTests
//
//  `currentRouteKey`, `currentRoute` and `isInStack` answer for what the user is looking
//  at: the order UIKit holds the screens in, not the order they were routed to — and when
//  the top screen is one the coordinator did not open, "I don't know", not the route
//  underneath it.
//
//  `ExternalNavigationOrderTests` is the same rule for the calls that close screens.
//
//  Waits end on their event (`awaitHostIdle`), never on a duration.
//

import XCTest
import UIKit
@testable import Stinsen

@MainActor
final class ExternalNavigationCurrentReadsTests: XCTestCase {

    private var coordinator: TestNavigationCoordinator!
    private var fixture: HostFixture!

    private var navigation: UINavigationController { fixture.navigation }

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

    // MARK: - Helpers

    /// Waits until the navigation controller holds `depth` screens and nothing is moving.
    @discardableResult
    private func awaitDepth(_ depth: Int) -> UIViewController? {
        fixture.awaitHostIdle(of: [coordinator.host], "the navigation controller holds \(depth) screens and UIKit has finished moving", until: {
            self.navigation.viewControllers.count == depth
                && self.navigation.transitionCoordinator == nil
                && self.navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3)
        XCTAssertEqual(navigation.viewControllers.count, depth, "the stack never reached \(depth) screens")
        return navigation.topViewController
    }

    private func pushStranger() {
        let stranger = UIViewController()
        stranger.title = "stranger"
        navigation.pushViewController(stranger, animated: false)
        fixture.window.layoutIfNeeded()
        awaitDepth(navigation.viewControllers.count)
    }

    private let detail = RouteKey.declared(\TestNavigationCoordinator.detailView)
    private let second = RouteKey.declared(\TestNavigationCoordinator.secondDetailView)

    // MARK: - A stranger on top

    func testStrangerOnTop_currentRouteKeyIsUnknown() {
        coordinator.route(to: \.detailView)
        awaitDepth(2)
        XCTAssertEqual(coordinator.stack.currentRouteKey, detail, "before the stranger arrives")

        pushStranger()

        XCTAssertNil(coordinator.stack.currentRouteKey,
            "the top screen has no route, and the one beneath it is not what the user is looking at")
    }

    func testStrangerOnTop_deprecatedCurrentRouteIsUnknownToo() {
        coordinator.route(to: \.detailView)
        awaitDepth(2)

        pushStranger()

        XCTAssertEqual(coordinator.stack.currentRoute, -1, "the same 'no route' value the Int API always used")
    }

    func testStrangerOnTop_aRouteBeneathItIsStillInTheStack() {
        coordinator.route(to: \.detailView)
        awaitDepth(2)

        pushStranger()

        XCTAssertTrue(coordinator.stack.isInStack(\TestNavigationCoordinator.detailView))
        XCTAssertTrue(coordinator.stack.isInStack((\TestNavigationCoordinator.detailView).hashValue))
        XCTAssertFalse(coordinator.stack.isInStack(\TestNavigationCoordinator.secondDetailView))
    }

    func testStrangerBeneathARoute_currentRouteKeyIsTheRoute() {
        pushStranger()
        coordinator.route(to: \.secondDetailView)
        awaitDepth(3)

        XCTAssertEqual(coordinator.stack.currentRouteKey, second)
    }

    // MARK: - Order

    /// Two routes asked for as detail, then second; something outside swaps them. What is
    /// on top is what UIKit says, not what was asked for last.
    func testExternalReorder_currentRouteKeyFollowsUIKit() throws {
        coordinator.route(to: \.detailView)
        awaitDepth(2)
        coordinator.route(to: \.secondDetailView)
        awaitDepth(3)
        XCTAssertEqual(coordinator.stack.currentRouteKey, second)

        let base = navigation.viewControllers[0]
        let detailScreen = navigation.viewControllers[1]
        let secondScreen = navigation.viewControllers[2]
        navigation.setViewControllers([base, secondScreen, detailScreen], animated: false)
        fixture.window.layoutIfNeeded()
        awaitDepth(3)

        XCTAssertEqual(coordinator.stack.currentRouteKey, detail,
            "detail is on top now, although second was the last one routed to")
        XCTAssertTrue(coordinator.stack.isInStack(\TestNavigationCoordinator.detailView))
        XCTAssertTrue(coordinator.stack.isInStack(\TestNavigationCoordinator.secondDetailView))
    }

    func testExternalPop_currentRouteKeyIsTheScreenBeneath() {
        coordinator.route(to: \.detailView)
        awaitDepth(2)
        coordinator.route(to: \.secondDetailView)
        awaitDepth(3)

        navigation.popViewController(animated: false)
        fixture.window.layoutIfNeeded()
        awaitDepth(2)

        XCTAssertEqual(coordinator.stack.currentRouteKey, detail)
        XCTAssertFalse(coordinator.stack.isInStack(\TestNavigationCoordinator.secondDetailView))
    }
}
