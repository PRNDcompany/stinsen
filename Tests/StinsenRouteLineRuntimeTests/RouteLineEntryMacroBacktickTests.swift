import SwiftUI
import UIKit
import XCTest
@testable import Stinsen
import StinsenRouteLine

/// A function with a backticked name saves the same text Swift's `#function` gives inside it.
@MainActor
final class RouteLineEntryMacroBacktickTests: XCTestCase {
    func testSavedIdentifiersEqualFunctionTextOfBacktickedFunctions() {
        let coordinator = BacktickCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.`default`()
        settle(fixture, coordinator, count: 2)
        coordinator.`in`(x: 7)
        settle(fixture, coordinator, count: 3)

        XCTAssertEqual(coordinator.seenFunctionTexts, ["default()", "in(x:)"])
        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier), coordinator.seenFunctionTexts)
    }

    /// The helpers in `HostFixture` end on their event, not on their ceiling: with the event one run loop
    /// turn away and a 5 s ceiling, each returns in a fraction of a second, and the three together stay
    /// under half of one.
    func testAwaitHelpersReturnOnTheEventNotOnTheCeiling() {
        let coordinator = BacktickCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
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

    private func settle<T: NavigationCoordinatable>(_ fixture: HostFixture, _ coordinator: T, count: Int) {
        awaitHostIdle(of: [coordinator.host], "the screen count is \(count) and the push is over", until: {
            fixture.navigation.viewControllers.count == count &&
                fixture.navigation.transitionCoordinator == nil &&
                fixture.navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3, failsOnTimeout: false)
        XCTAssertEqual(fixture.navigation.viewControllers.count, count)
    }
}

@MainActor
private final class BacktickCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<BacktickCoordinator>(initial: \.root)
    @Root var root = makeRoot
    var seenFunctionTexts: [String] = []

    var routeLineEntries: [RouteLineEntry] {
        [Self.routeLineEntry_default, Self.routeLineEntry_in_x]
    }

    func makeRoot() -> some View { Text("root") }

    @RouteLineEntry
    func `default`() {
        seenFunctionTexts.append(#function)
        route(.push, to: Text("default"))
    }

    @RouteLineEntry
    func `in`(x: Int) {
        seenFunctionTexts.append(#function)
        route(.push, to: Text("in \(x)"))
    }
}

private final class ImmediateExitFlag {
    var set = false
}
