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
/// R1.7. A route line waits for its base once and for the arrival once per step. Waiting is
/// not looking again every 20ms: the base is already on screen, and the animated push says
/// when it has arrived.
@MainActor
final class RouteLineWaitTests: XCTestCase {
    func testAnimatedStepWaitsWithoutSleepingAndLookingAgain() async throws {
        let coordinator = WaitCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        let result = await coordinator.openRouteLine([
            .init(identifier: "first", input: try JSONEncoder().encode("one"))
        ], mode: .show)

        XCTAssertEqual(result.opened, 1)
        XCTAssertTrue(result.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertEqual(coordinator.host.waitTicks, 0)
    }
}
#endif
