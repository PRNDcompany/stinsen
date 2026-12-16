import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
private final class WaitCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<WaitCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var first = makeFirst
    var routeLineEntries: [RouteLineEntry] { [RouteLineEntry(\WaitCoordinator.first)] }

    func makeRoot() -> some View { Text("root") }
    func makeFirst(_ input: String) -> some View { Text(input) }
}

#if DEBUG
/// R1.7. A route line waits for the arrival of each step on the signal that says it arrived, not
/// on a deadline: with the deadline put far out, the animated push still ends the wait.
@MainActor
final class RouteLineWaitTests: XCTestCase {
    /// The helpers in `AppHostFixture` end on their event, not on their ceiling: with the event one run loop
    /// turn away and a 5 s ceiling, each returns in a fraction of a second, and the three together stay
    /// under half of one.
    func testAwaitHelpersReturnOnTheEventNotOnTheCeiling() {
        let coordinator = WaitCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        let ceiling: TimeInterval = 5
        let started = Date()

        XCTAssertTrue(fixture.awaitCallback("a callback one turn away", timeout: ceiling) { fulfill in
            DispatchQueue.main.async { fulfill() }
        })

        let idleFlag = ImmediateExitFlag()
        DispatchQueue.main.async { idleFlag.set = true }
        XCTAssertTrue(fixture.awaitHostIdle(of: [coordinator.host], "an idle host with a flag set one turn away",
                                            until: { idleFlag.set }, timeout: ceiling))

        let observedFlag = ImmediateExitFlag()
        DispatchQueue.main.async { observedFlag.set = true }
        XCTAssertTrue(fixture.awaitObserved("a flag set one turn away", timeout: ceiling) { observedFlag.set })

        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "a wait that ends on its event does not pay for the ceiling")
    }

    func testAnimatedStepEndsOnItsSignalNotOnTheDeadline() async throws {
        let coordinator = WaitCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        NavigationHost.resetWaitStats()
        coordinator.host.transitionTimeoutForTesting = 30
        let started = Date()
        let result = await coordinator.openRouteLine([
            .init(identifier: "first", input: try JSONEncoder().encode("one"))
        ], mode: .show)

        XCTAssertEqual(result.opened, 1)
        XCTAssertTrue(result.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        // The base was on screen when asked; the arrival came with a signal, never a deadline.
        let stats = NavigationHost.waitStats
        XCTAssertEqual(stats["immediate"], 1)
        XCTAssertEqual(stats.filter { $0.key.hasPrefix("wake.") || $0.key == "state" }.values.reduce(0, +), 1)
        XCTAssertEqual(stats.filter { $0.key.hasPrefix("deadline") }.count, 0)
        XCTAssertNil(stats["cancelled"])
    }
}
#endif

private final class ImmediateExitFlag {
    var set = false
}
