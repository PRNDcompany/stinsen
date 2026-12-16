//
//  ExternalNavigationOrderTests.swift
//  StinsenTests
//
//  Which screen `popLast`, `popTo` and `popToRoot` close first is decided by the order
//  UIKit holds the screens in, not by the order the coordinator recorded them.
//
//  The two only agree while the coordinator is the only thing navigating. These close
//  and open screens behind its back — `popViewController` and `pushViewController` on the
//  real navigation controller — and then ask the coordinator to rewind, which is what an
//  app's own back button, a `NavigationLink` or a library's push does to a coordinator in
//  practice.
//
//  Waits end on their event (`awaitHostIdle`, `awaitObserved`), never on a duration: a fixed wait is
//  a bet on how busy the machine is, and it loses when the whole suite runs.
//

import XCTest
import UIKit
@testable import Stinsen

@MainActor
final class ExternalNavigationOrderTests: XCTestCase {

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

    private func screen(_ title: String) -> UIViewController {
        let controller = UIViewController()
        controller.title = title
        return controller
    }

    /// Waits until `controller` is what the user is looking at and nothing is moving.
    private func awaitOnTop(_ controller: UIViewController) {
        fixture.awaitHostIdle(of: [coordinator.host], "\(controller.title ?? "screen") is on top and UIKit has finished moving", until: {
            self.navigation.topViewController === controller
                && self.navigation.transitionCoordinator == nil
                && controller.viewIfLoaded?.window != nil
        }, timeout: 3)
        XCTAssertTrue(navigation.topViewController === controller,
            "\(controller.title ?? "screen") never reached the top: \(titles)")
    }

    /// Waits until the navigation controller holds exactly `expected` and nothing is moving.
    private func awaitHolding(_ expected: [UIViewController]) {
        fixture.awaitHostIdle(of: [coordinator.host], "the navigation controller holds the expected screens and UIKit has finished moving", until: {
            self.navigation.viewControllers.elementsEqual(expected, by: ===)
                && self.navigation.transitionCoordinator == nil
        }, timeout: 3)
    }

    private var titles: String {
        navigation.viewControllers.map { $0.title ?? "?" }.joined(separator: ", ")
    }

    /// Routes a screen through the coordinator and waits for it to arrive.
    @discardableResult
    private func push(_ title: String, onDismiss: (() -> Void)? = nil) -> UIViewController {
        let controller = screen(title)
        coordinator.route(.push, to: controller, id: title, onDismiss: onDismiss)
        awaitOnTop(controller)
        return controller
    }

    /// A screen the coordinator knows nothing about, pushed straight onto the navigation
    /// controller.
    @discardableResult
    private func pushStranger(_ title: String = "stranger") -> UIViewController {
        let stranger = screen(title)
        navigation.pushViewController(stranger, animated: false)
        fixture.window.layoutIfNeeded()
        awaitOnTop(stranger)
        return stranger
    }

    /// Another coordinator's screen, put up by the app itself — which is a Stinsen screen, and
    /// not one this coordinator opened.
    @discardableResult
    private func pushOtherCoordinator(_ title: String = "other coordinator") -> UIViewController {
        let other = TestNavigationCoordinator()
        other.setupRoot()
        let controller = other.viewController()
        controller.title = title
        navigation.pushViewController(controller, animated: false)
        fixture.window.layoutIfNeeded()
        awaitOnTop(controller)
        return controller
    }

    /// Pops the top screen on the navigation controller itself, and waits until UIKit has
    /// let go of it — the coordinator judges "still alive" by whether a screen is attached
    /// to anything, so asking before then would find it alive.
    private func popOutsideTheCoordinator() {
        guard let popped = navigation.popViewController(animated: false) else {
            return XCTFail("nothing to pop")
        }
        fixture.window.layoutIfNeeded()
        fixture.awaitObserved("the popped screen is no longer attached", timeout: 3, until: { !popped.isAttachedToHierarchy })
        XCTAssertFalse(popped.isAttachedToHierarchy, "\(popped.title ?? "screen") is still attached after the pop")
    }

    /// Waits for a screen the coordinator was asked to open to reach the top, when the
    /// test was not the one holding its view controller.
    @discardableResult
    private func awaitNewTop(depth: Int) -> UIViewController? {
        fixture.awaitHostIdle(of: [coordinator.host], "the stack holds \(depth) screens", until: { self.navigation.viewControllers.count == depth }, timeout: 3)
        guard let top = navigation.topViewController, navigation.viewControllers.count == depth else {
            XCTFail("the stack never reached \(depth) screens: \(titles)")
            return nil
        }
        awaitOnTop(top)
        return top
    }

    private func assertNavigation(
        holds expected: [UIViewController],
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        awaitHolding(expected)
        XCTAssertTrue(
            navigation.viewControllers.elementsEqual(expected, by: ===),
            "\(message) — expected [\(expected.map { $0.title ?? "?" }.joined(separator: ", "))], got [\(titles)]",
            file: file, line: line
        )
    }

    // MARK: - A pop the coordinator did not make

    func testExternalPop_thenPopToRoot_closesEverythingThatRemains() {
        push("a")
        push("b")
        push("c")

        popOutsideTheCoordinator()
        coordinator.popToRoot()

        assertNavigation(holds: [fixture.base], "popToRoot goes all the way back")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    func testExternalPop_thenPopToId_keepsTheNamedScreen() {
        let a = push("a")
        push("b")
        push("c")

        popOutsideTheCoordinator()
        XCTAssertTrue(coordinator.popTo(id: "a"))

        assertNavigation(holds: [fixture.base, a], "popTo(a) closes b and keeps a")
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    func testExternalPop_thenPopLast_closesOnlyTheNextScreen() {
        let a = push("a")
        push("b")
        push("c")

        popOutsideTheCoordinator()
        coordinator.popLast()

        assertNavigation(holds: [fixture.base, a], "c was already gone, so popLast closes b and stops")
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertEqual(coordinator.stack.value.first?.route.name, "a")
    }

    // MARK: - A screen the coordinator did not open

    func testNothingPushed_hasNoPositionsToPop() {
        XCTAssertTrue(coordinator.stack.value.isEmpty,
            "an anchor alone is not a screen the coordinator has opened or been handed")

        coordinator.popLast()

        assertNavigation(holds: [fixture.base], "nothing to close")
    }

    func testStranger_takesAPositionWithoutARoute() {
        let a = push("a")
        let stranger = pushStranger()

        XCTAssertEqual(coordinator.stack.value.count, 2, "a and the stranger")
        XCTAssertEqual(coordinator.stack.value.first?.route.name, "a")
        XCTAssertTrue(coordinator.stack.value.last?.viewController === stranger)
        XCTAssertNil(coordinator.stack.value.last?.route.name, "a screen nobody named has no name to go back to")
        XCTAssertTrue(coordinator.stack.value.first?.viewController === a)
    }

    /// The core of it: the stranger sits above `a`, `b` goes on top of that, and rewinding
    /// to `a` has to take both — the stranger is in the way, not outside the order.
    func testStrangerAboveARoute_thenPushAndPopToId_closesTheStrangerToo() {
        var aDismissed = 0, bDismissed = 0
        let a = push("a", onDismiss: { aDismissed += 1 })
        pushStranger()
        push("b", onDismiss: { bDismissed += 1 })

        XCTAssertTrue(coordinator.popTo(id: "a"))

        assertNavigation(holds: [fixture.base, a], "popTo(a) closes the stranger as well as b")
        XCTAssertEqual(bDismissed, 1, "b was recorded, so its onDismiss runs")
        XCTAssertEqual(aDismissed, 0)
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    func testStrangerAboveARoute_thenPushAndFocusFirst_closesTheStrangerToo() throws {
        coordinator.route(to: \.detailView)
        let detail = try XCTUnwrap(awaitNewTop(depth: 2))
        pushStranger()
        coordinator.route(to: \.secondDetailView)
        _ = try XCTUnwrap(awaitNewTop(depth: 4))

        try coordinator.focusFirst(\.detailView)

        assertNavigation(holds: [fixture.base, detail], "rewinding to a declared route closes the stranger too")
    }

    /// Order is what makes `popLast` right here. Counting the coordinator's own records
    /// would say "the last one is `b`, keep `a`" and rewind to `a`, taking the stranger
    /// with `b`.
    func testStrangerBetweenRoutes_popLast_closesOnlyTheTopRoute() {
        let a = push("a")
        let stranger = pushStranger()
        push("b")

        coordinator.popLast()

        assertNavigation(holds: [fixture.base, a, stranger], "only b is the top screen")
        XCTAssertEqual(coordinator.stack.value.count, 2, "a and the stranger")
    }

    func testStrangerOnTop_popLast_closesTheStranger() {
        let a = push("a")
        pushStranger()

        coordinator.popLast()

        assertNavigation(holds: [fixture.base, a], "the top screen is the stranger, whatever recorded it")
        XCTAssertEqual(coordinator.stack.value.count, 1)
        XCTAssertEqual(coordinator.stack.value.first?.route.name, "a")
    }

    func testStrangerAboveARoute_popToRoot_closesTheStranger() {
        push("a")
        pushStranger()
        push("b")

        coordinator.popToRoot()

        assertNavigation(holds: [fixture.base], "popToRoot closes the routes and the stranger")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    // MARK: - A Stinsen screen nobody here opened

    /// The screen on top is another coordinator's, which the app put up itself. It is a
    /// place like any other stranger: `popLast` closes it, and not the route beneath it.
    /// (It used to count as part of a flow, so the route went and the user saw nothing close.)
    func testAnotherCoordinatorsScreenOnTop_popLast_closesItAndNotTheRouteBeneath() {
        var aDismissed = 0
        let a = push("a", onDismiss: { aDismissed += 1 })
        pushOtherCoordinator()

        XCTAssertEqual(coordinator.stack.value.count, 2, "a, and the other coordinator's screen")
        XCTAssertNil(coordinator.stack.currentRouteKey, "a stranger is on top, so the route beneath is not the answer")

        coordinator.popLast()

        assertNavigation(holds: [fixture.base, a], "the top screen is the other coordinator's")
        XCTAssertEqual(aDismissed, 0, "a is still open")
        XCTAssertEqual(coordinator.stack.value.count, 1)
    }

    func testAnotherCoordinatorsScreenOnTop_popToRoot_closesItAndTheRoute() {
        var aDismissed = 0
        push("a", onDismiss: { aDismissed += 1 })
        pushOtherCoordinator()

        coordinator.popToRoot()

        assertNavigation(holds: [fixture.base], "popToRoot closes the route and the other coordinator's screen")
        XCTAssertEqual(aDismissed, 1)
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    /// The counterpart: a flow this coordinator opened is still one place, however many
    /// screens the child coordinator has pushed inside it.
    func testAChildCoordinatorsScreens_areStillOnePlace() throws {
        let child = try XCTUnwrap(coordinator.route(to: \.childCoordinator).unwrap(TestChildCoordinator.self))
        _ = try XCTUnwrap(awaitNewTop(depth: 2))
        child.route(.push, to: UIViewController())
        _ = try XCTUnwrap(awaitNewTop(depth: 3))

        XCTAssertEqual(coordinator.stack.value.count, 1, "the flow is one place, however deep it is")

        coordinator.popLast()

        assertNavigation(holds: [fixture.base], "closing the route closes the whole flow")
        XCTAssertEqual(coordinator.stack.value.count, 0)
    }

    // MARK: - Closing screens nothing here is told about

    /// Two strangers and no route: closing the top one is not announced to the coordinator by
    /// anything — no probe on it, no proxy on a navigation controller somebody else made — and
    /// the screen the next route goes onto has just been popped back to. The route recorded in
    /// the completion has to go up on its own.
    func testPopLastOverStrangers_thenARouteInTheCompletion_goesUpWithoutAnotherEvent() {
        let first = pushStranger("first")
        pushStranger("second")
        let next = screen("next")

        coordinator.popLast { [coordinator] in
            coordinator?.route(.push, to: next, id: "next")
        }

        assertNavigation(holds: [fixture.base, first, next], "the route behind the pop went up")
    }
}
