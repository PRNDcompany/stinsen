//
//  R18CloseSignalTests.swift
//  StinsenHostedTests
//
//  R1.8. `NavigationHost.closeWhenIdle`, the part after the wait: a close asked for while this host's own
//  transition is in flight takes its screens off UIKit once that transition is over, runs the completion,
//  and then looks once more at the queue when the departing screen was not one this host hears about
//  (`wakeWhenClosedScreensSettle`, `wake(.closeSettled)`). Before R1.8 that look was a 50 ms timer
//  (`pollingStats[.closeWhenIdleUnobserved]`, measured 0 across the suites).
//
//  Combination: books [foreign, A] with A's push (the host's own transition) still running; `unwind(keepingFirst: 0)`
//  is asked then, so it waits (`closeWhenIdle`); the departing screen is `foreign` (nobody here is told when it
//  leaves); the completion routes B, which is recorded while the close's hold is still on the host.
//
//  Contract: B goes up exactly once on top of the root, no failure is reported, and the look the close made
//  was the transition's signal: `wakeStats[.closeSettled].wakes >= 1`.
//

import XCTest
import SwiftUI
import UIKit
@testable import Stinsen

/// A route that has not been presented yet (`.pending`, waiting behind a transition) has no `viewController` on its
/// record; the screen it will present is the one it was given.
private extension RouteRecord {
    func carries(_ screen: UIViewController) -> Bool {
        if viewController === screen { return true }
        if case .viewController(let given) = content { return given === screen }
        return false
    }
}

@MainActor
private final class R18Coordinator: NavigationCoordinatable, CoordinatorLifecycleAware {
    let stack = NavigationStack<R18Coordinator>(initial: \.main)
    @Root var main = makeMain

    private(set) var failures: [(route: RouteKey, reason: ScreenPresentationFailure)] = []

    func screenDidFailToAppear(_ route: RouteKey, reason: ScreenPresentationFailure) {
        failures.append((route, reason))
    }

    func makeMain() -> some View { Text("r18") }
}

@MainActor
final class R18CloseSignalTests: XCTestCase {

    private var window: UIWindow?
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

    func testCloseWhileOwnTransitionRuns_foreignScreenDeparting_routeFromCompletionGoesUpOnTheCloseSignal() {
        let coordinator = R18Coordinator()
        let nav = coordinator.navigationController()
        let hostWindow = AppHostWindow.make()
        hostWindow.rootViewController = nav
        hostWindow.makeKeyAndVisible()
        hostWindow.layoutIfNeeded()
        window = hostWindow
        nav.loadViewIfNeeded()
        let base = nav.viewControllers[0]
        let host = coordinator.host
        awaitHostIdle(of: [host], "the base is on screen and its container has no transition",
                      until: { base.viewIfLoaded?.window != nil && nav.transitionCoordinator == nil })
        DeferredMisuseReportLifetime.register(host)

        let foreign = UIViewController()
        nav.pushViewController(foreign, animated: false)
        awaitHostIdle(of: [host], "the foreign screen is on screen and its push is over",
                      until: { foreign.viewIfLoaded?.window != nil && nav.transitionCoordinator == nil })
        host.reconcile()
        XCTAssertNil(ScreenLifecycleAttachment.attached(to: foreign, receiver: host), "precondition: nobody here is told when it leaves")

        let screenA = UIViewController()
        let screenB = UIViewController()
        coordinator.route(.push, to: screenA, id: "a")
        XCTAssertTrue(host.hasActiveTransition, "precondition: the host's own push of A is in flight")

        NavigationHost.resetWakeStats()
        var completions = 0
        host.unwind(keepingFirst: 0, animated: true) {
            completions += 1
            coordinator.route(.push, to: screenB, id: "b")
        }

        awaitHostIdle(of: [host], "B is on screen and the host has nothing in flight",
                      until: { screenB.viewIfLoaded?.window != nil && nav.transitionCoordinator == nil && !host.hasActiveTransition })

        XCTAssertEqual(completions, 1, "the completion ran once")
        XCTAssertEqual(nav.viewControllers.filter { $0 === screenB }.count, 1, "B is up exactly once")
        XCTAssertEqual(nav.viewControllers.first, base, "on top of the root")
        XCTAssertEqual(host.debugPendingRecordCount, 0, "nothing is left waiting")
        XCTAssertGreaterThanOrEqual(
            NavigationHost.wakeStats[.closeSettled]?.wakes ?? 0, 1,
            "the close looked at the queue once its transition was over"
        )

        // The stack is asserted above; a route sent after it and awaited is the proof that nothing the
        // close had queued is still to come, so the counts below are read after everything ahead of it ran.
        let sentinel = UIViewController()
        coordinator.route(.push, to: sentinel, id: "sentinel")
        guard let sentinelID = host.records.first(where: { $0.carries(sentinel) })?.id else {
            XCTFail("the sentinel is not on the host's books")
            return
        }
        XCTAssertTrue(awaitArrival(of: sentinelID, on: host, "sentinel after the close"))
        XCTAssertEqual(completions, 1, "the completion ran once")
        XCTAssertTrue(coordinator.failures.isEmpty, "no failure reported: \(coordinator.failures)")
        XCTAssertTrue(misuse.isEmpty, "nothing was misused: \(misuse)")
    }
}
