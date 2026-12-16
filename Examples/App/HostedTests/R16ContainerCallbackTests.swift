//
//  R16ContainerCallbackTests.swift
//  StinsenHostedTests
//
//  CONTRACT of a documented limit. If the host ever synthesises will/did callbacks for a route that
//  is an app-made container (option B), THESE TESTS CHANGE.
//
//  A route that is a container the app built (`UINavigationController`, `UITabBarController`) gets none
//  of `screenWillAppear` / `screenDidAppear` / `screenWillDisappear` / `screenDidDisappear` for the
//  container itself. It does get `onDismiss`, and `screenDidFailToAppear` when it never gets on screen.
//  The screens inside the container are the app's to watch and are not counted here. The way round is to
//  route the inner screen.
//
//  Needs `.local/r1/r1.6b/sources2.diff` (no probe on an app-made container). On HEAD without it the
//  navigation container reports four callbacks and the tab bar container one, so (a) is red there.
//
//  Waits are `settle(until:)` and `drainTurns()`.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

@MainActor
private final class R16cCoordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = NavigationStack<R16cCoordinator>(initial: \.main)
    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    /// Every app-facing callback whose view controller is the container route itself, in order.
    private(set) var containerEvents: [String] = []
    var container: UIViewController?

    private func record(_ event: String, _ viewController: UIViewController) {
        if viewController === container { containerEvents.append(event) }
    }

    func screenWillAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        record("willAppear", viewController)
    }

    func screenDidAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        record("didAppear", viewController)
    }

    func screenWillDisappear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        record("willDisappear", viewController)
    }

    func screenDidDisappear(_ route: RouteKey, viewController: UIViewController, reason: ScreenDisappearReason) {
        record("didDisappear.\(reason)", viewController)
    }

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View { Text("r16c") }
}

@MainActor
final class R16ContainerRouteCallbackLimitContractTests: XCTestCase {

    private var window: UIWindow?
    private var hosts: [NavigationHost] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var misuse: [String] = []

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        misuse = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        PresentationMisuse.assertHandler = { [unowned self] message in self.misuse.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        hosts.forEach { $0.teardown() }
        hosts = []
        window?.rootViewController = nil
        window?.isHidden = true
        window = nil
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    // MARK: - Tests (documented limit: a container route gets no will/did of its own)

    func testNavigationContainerRoute_getsNoWillDidCallbacks_animatedTrue() {
        assertNoWillDidButOnDismiss(animated: true) { UINavigationController(rootViewController: UIViewController()) }
    }

    func testNavigationContainerRoute_getsNoWillDidCallbacks_animatedFalse() {
        assertNoWillDidButOnDismiss(animated: false) { UINavigationController(rootViewController: UIViewController()) }
    }

    func testTabBarContainerRoute_getsNoWillDidCallbacks_animatedTrue() {
        assertNoWillDidButOnDismiss(animated: true, make: Self.makeTabBar)
    }

    func testTabBarContainerRoute_getsNoWillDidCallbacks_animatedFalse() {
        assertNoWillDidButOnDismiss(animated: false, make: Self.makeTabBar)
    }

    /// A container route that never gets on screen: pushed where there is no navigation container to
    /// push onto. It still gets `screenDidFailToAppear` and its `onDismiss`, and the route after it goes up.
    func testNavigationContainerRoute_thatFailsToAppear_getsDidFailToAppearAndOnDismiss() {
        assertFailureAndOnDismiss { UINavigationController(rootViewController: UIViewController()) }
    }

    func testTabBarContainerRoute_thatFailsToAppear_getsDidFailToAppearAndOnDismiss() {
        assertFailureAndOnDismiss(make: Self.makeTabBar)
    }

    private static func makeTabBar() -> UIViewController {
        let tabs = UITabBarController()
        tabs.viewControllers = [UIViewController(), UIViewController()]
        return tabs
    }

    // MARK: - Contract

    private func makeHost(_ coordinator: R16cCoordinator) -> NavigationHost {
        let base = UIViewController()
        show(base)
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        host.bind(base: base)
        return host
    }

    private func assertNoWillDidButOnDismiss(animated: Bool, make: () -> UIViewController, file: StaticString = #filePath, line: UInt = #line) {
        let coordinator = R16cCoordinator()
        let host = makeHost(coordinator)
        let container = make()
        let next = UIViewController()
        coordinator.container = container
        var containerDismissed = 0

        host.restorationContext = PresentationContext(animated: animated)
        coordinator.route(.modal, to: container, onDismiss: { containerDismissed += 1 })
        host.restorationContext = nil
        settle(until: { container.presentingViewController != nil && container.viewIfLoaded?.window != nil })
        XCTAssertNotNil(container.presentingViewController, "precondition: the container route went up", file: file, line: line)

        host.restorationContext = PresentationContext(animated: animated)
        coordinator.route(.modal, to: next)
        host.restorationContext = nil
        settle(until: { next.presentingViewController != nil })
        XCTAssertNotNil(next.presentingViewController, "the next route went up", file: file, line: line)

        settle(until: { !host.hasActiveTransition }, timeout: 5)
        drainTurns()
        // (a) on the way up
        XCTAssertEqual(coordinator.containerEvents, [], "(a) no will/did for the container route on the way up", file: file, line: line)
        XCTAssertEqual(containerDismissed, 0, file: file, line: line)

        coordinator.popToRoot()
        settle(until: { container.presentingViewController == nil && container.view.window == nil && !host.hasActiveTransition })
        drainTurns()

        // (a) on the way out, (b)
        XCTAssertEqual(coordinator.containerEvents, [], "(a) no will/did for the container route on the way out", file: file, line: line)
        XCTAssertEqual(containerDismissed, 1, "(b) onDismiss ran once", file: file, line: line)
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)", file: file, line: line)
    }

    private func assertFailureAndOnDismiss(make: () -> UIViewController, file: StaticString = #filePath, line: UInt = #line) {
        let coordinator = R16cCoordinator()
        let host = makeHost(coordinator)
        let container = make()
        let next = UIViewController()
        coordinator.container = container
        var containerDismissed = 0

        // The base screen is not in a navigation controller, so a push has nowhere to go.
        host.restorationContext = PresentationContext(animated: false)
        coordinator.route(.push, to: container, onDismiss: { containerDismissed += 1 })
        host.restorationContext = nil
        settle(until: { containerDismissed == 1 && !coordinator.failures.isEmpty })
        drainTurns()

        // (c)
        XCTAssertEqual(coordinator.failures.map { $0.reason }, [.noNavigationContainer], "(c) screenDidFailToAppear is delivered", file: file, line: line)
        // (b) for a route that never arrived
        XCTAssertEqual(containerDismissed, 1, "onDismiss ran once", file: file, line: line)
        // (a)
        XCTAssertEqual(coordinator.containerEvents, [], "no will/did for a container route that never arrived", file: file, line: line)

        host.restorationContext = PresentationContext(animated: false)
        coordinator.route(.modal, to: next)
        host.restorationContext = nil
        settle(until: { next.presentingViewController != nil })
        XCTAssertNotNil(next.presentingViewController, "the next route went up", file: file, line: line)
        XCTAssertEqual(coordinator.failures.count, 1, "no further failure", file: file, line: line)
    }

    // MARK: - Helpers

    private func show(_ root: UIViewController) {
        let window = AppHostWindow.make()
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.loadViewIfNeeded()
        window.layoutIfNeeded()
        self.window = window
    }

    private func settle(until condition: () -> Bool, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func drainTurns() {
        for _ in 0..<5 { RunLoop.current.run(until: Date()) }
    }
}

// MARK: - A navigation controller the library made (R1.6c, decision B)

/// The other side of the limit above: `navigationController()` is the library's own container, so it
/// reports itself (`ScreenLifecycleReporting`) and gets all four callbacks plus `onDismiss`, once each.
///
/// Needs `.local/r1/r1.6c/sources.diff`. On HEAD without it the nav is a plain `UINavigationController`,
/// an app-made container as far as the host can tell, and gets no callback at all (red).
@MainActor
final class R16LibraryNavigationControllerCallbackTests: XCTestCase {

    private var window: UIWindow?
    private var hosts: [NavigationHost] = []
    private var inners: [R16cCoordinator] = []
    private var originalHandler: ((String) -> Void)!
    private var originalObserver: ((String) -> Void)?
    private var misuse: [String] = []

    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        misuse = []
        originalHandler = PresentationMisuse.assertHandler
        originalObserver = PresentationMisuse.observer
        PresentationMisuse.assertHandler = { [unowned self] message in self.misuse.append(message) }
        PresentationMisuse.observer = { [unowned self] message in self.misuse.append(message) }
    }

    override func tearDown() {
        hosts.forEach { $0.teardown() }
        hosts = []
        inners = []
        window?.rootViewController = nil
        window?.isHidden = true
        window = nil
        DeferredMisuseReportLifetime.end()
        PresentationMisuse.assertHandler = originalHandler
        PresentationMisuse.observer = originalObserver
        originalHandler = nil
        originalObserver = nil
        super.tearDown()
    }

    func testLibraryNavigationController_getsEachCallbackOnceAndOnDismiss_animatedTrue() {
        assertEachCallbackOnce(animated: true)
    }

    func testLibraryNavigationController_getsEachCallbackOnceAndOnDismiss_animatedFalse() {
        assertEachCallbackOnce(animated: false)
    }

    private func assertEachCallbackOnce(animated: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let coordinator = R16cCoordinator()
        let base = UIViewController()
        show(base)
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        host.bind(base: base)

        let inner = R16cCoordinator()
        inners.append(inner)
        let navigation = inner.navigationController()
        coordinator.container = navigation
        var dismissed = 0

        XCTAssertFalse(ScreenLifecycleAttachment.isAppContainer(navigation), "the library's navigation controller is not an app container", file: file, line: line)

        host.restorationContext = PresentationContext(animated: animated)
        coordinator.route(.modal, to: navigation, onDismiss: { dismissed += 1 })
        host.restorationContext = nil
        settle(until: { navigation.presentingViewController != nil && navigation.viewIfLoaded?.window != nil && !host.hasActiveTransition })
        drainTurns()
        XCTAssertNotNil(navigation.presentingViewController, "precondition: the route went up", file: file, line: line)
        XCTAssertEqual(coordinator.containerEvents, ["willAppear", "didAppear"], "on the way up", file: file, line: line)
        XCTAssertEqual(navigation.viewControllers.count, 1, "no probe among the navigation controller's screens", file: file, line: line)
        XCTAssertEqual(dismissed, 0, file: file, line: line)

        coordinator.popToRoot()
        settle(until: { navigation.presentingViewController == nil && navigation.viewIfLoaded?.window == nil && !host.hasActiveTransition })
        drainTurns()

        let names = coordinator.containerEvents.map { $0.hasPrefix("didDisappear") ? "didDisappear" : $0 }
        XCTAssertEqual(names, ["willAppear", "didAppear", "willDisappear", "didDisappear"], "each callback once, in order", file: file, line: line)
        XCTAssertEqual(dismissed, 1, "onDismiss ran once", file: file, line: line)
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)", file: file, line: line)
    }

    private func show(_ root: UIViewController) {
        let window = AppHostWindow.make()
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.loadViewIfNeeded()
        window.layoutIfNeeded()
        self.window = window
    }

    private func settle(until condition: () -> Bool, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func drainTurns() {
        for _ in 0..<5 { RunLoop.current.run(until: Date()) }
    }
}
