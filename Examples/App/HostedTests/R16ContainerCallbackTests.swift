//
//  R16ContainerCallbackTests.swift
//  StinsenHostedTests
//
//  R1.6b measurement. NOT a contract test: it records, it does not pin.
//
//  Two questions for the diff `.local/r1/r1.6b/sources.diff` (no probe on a route that is an app-made
//  container), asked on HEAD and again with the diff:
//   1. Which public `CoordinatorLifecycleAware` callbacks does a modal route that is an app-made
//      `UINavigationController` / `UITabBarController` get, how many of each, in what order, on the way
//      up and on the way out?
//   2. With `animated: false`, how long after the container arrived does the next modal route go up?
//      (the give-up check is `transitionTimeout`, 3s)
//
//  Only two things are asserted: no failure was reported, and the next route went up within `settle`'s 5s.
//  Callback counts and times are only printed, one line each: `R16CONTAINER {json}`.
//
//  Waits are `settle(until:)` and `drainTurns()`. The elapsed time is a `Date` difference, for the record.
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

    /// Every app-facing callback, in order: its name, the class of its view controller, whether that is
    /// the container route itself, and the seconds since the test started recording.
    private(set) var seen: [(event: String, type: String, isContainer: Bool, at: TimeInterval)] = []
    var container: UIViewController?
    var origin = Date()

    private func record(_ event: String, _ viewController: UIViewController) {
        seen.append((event, String(describing: type(of: viewController)), viewController === container, Date().timeIntervalSince(origin)))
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
final class R16ContainerCallbackTests: XCTestCase {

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

    // MARK: - Tests

    func testNavigationContainerModal_animatedTrue() {
        measure(kind: "nav", animated: true) { UINavigationController(rootViewController: UIViewController()) }
    }

    func testNavigationContainerModal_animatedFalse() {
        measure(kind: "nav", animated: false) { UINavigationController(rootViewController: UIViewController()) }
    }

    func testTabBarContainerModal_animatedTrue() {
        measure(kind: "tab", animated: true, make: Self.makeTabBar)
    }

    func testTabBarContainerModal_animatedFalse() {
        measure(kind: "tab", animated: false, make: Self.makeTabBar)
    }

    private static func makeTabBar() -> UIViewController {
        let tabs = UITabBarController()
        tabs.viewControllers = [UIViewController(), UIViewController()]
        return tabs
    }

    // MARK: - Measurement

    private func measure(kind: String, animated: Bool, make: () -> UIViewController, file: StaticString = #filePath, line: UInt = #line) {
        let coordinator = R16cCoordinator()
        let base = UIViewController()
        show(base)
        let host = coordinator.host
        DeferredMisuseReportLifetime.register(host)
        hosts.append(host)
        host.bind(base: base)

        let container = make()
        let next = UIViewController()
        coordinator.container = container
        coordinator.origin = Date()

        host.restorationContext = PresentationContext(animated: animated)
        coordinator.route(.modal, to: container)
        host.restorationContext = nil

        // The container is on screen: presented and in a window. Not asserted; a miss shows as null.
        settle(until: { container.presentingViewController != nil && container.viewIfLoaded?.window != nil })
        let containerUpAt: Double? = container.presentingViewController != nil ? Date().timeIntervalSince(coordinator.origin) : nil

        // Straight away, the next route, from the turn the container is seen up.
        let askedAt = Date()
        host.restorationContext = PresentationContext(animated: animated)
        coordinator.route(.modal, to: next)
        host.restorationContext = nil
        settle(until: { next.presentingViewController != nil })
        let nextUp = next.presentingViewController != nil
        let nextAfter: Double? = nextUp ? Date().timeIntervalSince(askedAt) : nil
        XCTAssertTrue(nextUp, "the next route went up within 5s (give-up check is 3s)", file: file, line: line)

        settle(until: { !host.hasActiveTransition }, timeout: 5)
        drainTurns()
        let arrivalEvents = coordinator.seen.map { $0.event }.count

        // Close the container route (and the one over it) the way the app does.
        let closeAt = Date()
        coordinator.popToRoot()
        settle(until: { container.presentingViewController == nil && container.view.window == nil && !host.hasActiveTransition })
        drainTurns()
        let closedAfter: Double? = container.presentingViewController == nil ? Date().timeIntervalSince(closeAt) : nil

        func round3(_ value: Double?) -> Any { value.map { (($0 * 1000).rounded()) / 1000 } ?? NSNull() }
        let events: [[String: Any]] = coordinator.seen.map {
            ["e": $0.event, "vc": $0.type, "container": $0.isContainer, "at": round3($0.at)]
        }
        let containerEvents = coordinator.seen.filter { $0.isContainer }.map { $0.event }
        var counts: [String: Int] = [:]
        containerEvents.forEach { counts[$0, default: 0] += 1 }
        let record: [String: Any] = [
            "kind": kind,
            "animated": animated,
            "containerUpAt": round3(containerUpAt),
            "nextUp": nextUp,
            "nextAfterSeconds": round3(nextAfter),
            "closedAfterSeconds": round3(closedAfter),
            "containerCounts": counts,
            "containerOrder": containerEvents,
            "eventsBeforeClose": arrivalEvents,
            "events": events,
            "failures": coordinator.failures.count,
            "misuse": misuse.count,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            print("R16CONTAINER \(text)")
        }

        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)", file: file, line: line)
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
