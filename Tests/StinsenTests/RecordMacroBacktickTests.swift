import SwiftUI
import UIKit
import XCTest
@testable import Stinsen
import StinsenRecord

/// A function with a backticked name saves the same text Swift's `#function` gives inside it.
@MainActor
final class RecordMacroBacktickTests: XCTestCase {
    func testSavedIdentifiersEqualFunctionTextOfBacktickedFunctions() {
        let coordinator = BacktickCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.`default`()
        settle(fixture, coordinator, count: 2)
        coordinator.`in`(x: 7)
        settle(fixture, coordinator, count: 3)

        XCTAssertEqual(coordinator.seenFunctionTexts, ["default()", "in(x:)"])
        XCTAssertEqual(coordinator.recordSnapshot().steps.map(\.identifier), coordinator.seenFunctionTexts)
    }

    private func settle<T: NavigationCoordinatable>(_ fixture: HostFixture, _ coordinator: T, count: Int) {
        fixture.settle(until: { fixture.navigation.viewControllers.count == count &&
            !coordinator.host.hasActiveTransition &&
            fixture.navigation.transitionCoordinator == nil &&
            fixture.navigation.topViewController?.viewIfLoaded?.window != nil })
        XCTAssertEqual(fixture.navigation.viewControllers.count, count)
    }
}

@MainActor
private final class BacktickCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<BacktickCoordinator>(initial: \.root)
    @Root var root = makeRoot
    var seenFunctionTexts: [String] = []

    var recordRoutes: [RecordRoute] {
        [Self.recordRoute_default, Self.recordRoute_in_x]
    }

    func makeRoot() -> some View { Text("root") }

    @Record
    func `default`() {
        seenFunctionTexts.append(#function)
        route(.push, to: Text("default"))
    }

    @Record
    func `in`(x: Int) {
        seenFunctionTexts.append(#function)
        route(.push, to: Text("in \(x)"))
    }
}
