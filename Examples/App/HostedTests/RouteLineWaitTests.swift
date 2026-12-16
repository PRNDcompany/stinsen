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
