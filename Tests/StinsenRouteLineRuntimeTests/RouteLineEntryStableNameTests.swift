import SwiftUI
import UIKit
import XCTest
@testable import Stinsen
import StinsenRouteLine

@MainActor
final class RouteLineEntryStableNameRuntimeTests: XCTestCase {
    func testMacroNameSurvivesFunctionRenameAndOpensTheScreen() async throws {
        let source = StableNameCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.routeToDetailV2(id: 7)
        awaitHostIdle(of: [source.host], "the screen has been pushed", until: {
            sourceFixture.navigation.viewControllers.count == 2
        }, timeout: 3, failsOnTimeout: false)
        let steps = source.captureRouteLineSnapshot().steps
        XCTAssertEqual(steps.map(\.identifier), ["app.detail"])

        let target = StableNameCoordinator()
        let targetFixture = HostFixture(coordinator: target)
        let opened = await target.openRouteLine(steps, mode: .show)
        XCTAssertEqual(opened.opened, 1)
        XCTAssertTrue(opened.completed)
        XCTAssertEqual(target.openedIDs, [7])
        XCTAssertEqual(targetFixture.navigation.viewControllers.count, 2)
    }
}

@MainActor
private final class StableNameCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<StableNameCoordinator>(initial: \.root)
    @Root var root = makeRoot
    var openedIDs: [Int] = []
    var routeLineEntries: [RouteLineEntry] { [Self.routeLineEntry_routeToDetailV2_id] }

    func makeRoot() -> some View { Text("root") }

    @RouteLineEntry(name: "app.detail")
    func routeToDetailV2(id: Int) {
        openedIDs.append(id)
        route(.push, to: Text("detail \(id)"))
    }
}
