import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

/// While a restore waits for a screen to arrive, the restoration context is still set on the
/// host. A route that another caller sends to the same host in that window must not inherit
/// `animated: false` / `isRestoring: true`.
@MainActor
final class RouteLineRestoreContextLeakTests: XCTestCase {
    func testRouteArrivingDuringRestoreWaitDoesNotInheritRestoreContext() async throws {
        let source = LeakCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.route(to: \.saved, "saved")
        await waitForQuiet(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 2)
        let data = try JSONEncoder().encode(source.captureRouteLineSnapshot())

        LeakLog.events = []
        let restored = LeakCoordinator()
        let fixture = HostFixture(coordinator: restored)
        var restoreFinished = false
        let task = Task { () -> RouteLineOpenOutcome in
            let count = await restored.restoreRouteLineSnapshot(from: data)
            restoreFinished = true
            return count
        }

        // Wait until the restore has opened its screen, then send another route to the same
        // host while the restore is still waiting for that screen's arrival. The host's own books are what
        // say the screen is opened, and nothing announces a write to them: asked at the end of every turn.
        // Not failing on the ceiling: `restoreWasInFlight` below says what was missing.
        await awaitObservedAsync("the restore has opened its screen", timeout: 3, failsOnTimeout: false, until: {
            !restored.host.storedRecordIDs.isEmpty
        })
        let restoreWasInFlight = !restoreFinished
        let otherPushed = LeakLog.expectEvent(withPrefix: "other:")
        restored.route(to: \.other, "other")

        let restoredCount = await task.value
        await waitForQuiet(restored)
        await fulfillment(of: [otherPushed], timeout: 3)

        XCTAssertTrue(restoreWasInFlight, "the other route must be sent while the restore is waiting")
        XCTAssertEqual(restoredCount.opened, 1)
        XCTAssertTrue(restoredCount.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        // The restored screen keeps the restore context; the other route gets the normal one.
        XCTAssertTrue(LeakLog.events.contains("saved:animated=false:restoring=true"), "\(LeakLog.events)")
        XCTAssertTrue(LeakLog.events.contains("other:animated=true:restoring=false"), "\(LeakLog.events)")
    }

    private func waitForQuiet<T: NavigationCoordinatable>(_ coordinator: T) async {
        await awaitHostIdleAsync(of: [coordinator.host], "the host has nothing in flight", timeout: 3, failsOnTimeout: false)
    }
}

@MainActor
private enum LeakLog {
    static var events: [String] = []
    private static var awaited: [(prefix: String, expectation: XCTestExpectation)] = []

    /// Fulfilled by the first event that starts with `prefix`, so a test waits on the push itself.
    static func expectEvent(withPrefix prefix: String) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "an event starting with \(prefix)")
        if events.contains(where: { $0.hasPrefix(prefix) }) {
            expectation.fulfill()
        } else {
            awaited.append((prefix, expectation))
        }
        return expectation
    }

    private static func record(_ event: String) {
        events.append(event)
        for waiting in awaited where event.hasPrefix(waiting.prefix) { waiting.expectation.fulfill() }
        awaited.removeAll { event.hasPrefix($0.prefix) }
    }

    static func presentation(_ name: String) -> AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen, context in
                record("\(name):animated=\(context.animated):restoring=\(context.isRestoring)")
                navigation.pushViewController(screen, animated: context.animated)
            },
            dismiss: { _ in }
        )
    }
}

@MainActor
private final class LeakCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<LeakCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(LeakLog.presentation("saved")) var saved = makeSaved
    @Route(LeakLog.presentation("other")) var other = makeOther
    var routeLineEntries: [RouteLineEntry] { [RouteLineEntry(\LeakCoordinator.saved)] }
    func makeRoot() -> some View { Text("root") }
    func makeSaved(_ input: String) -> some View { Text(input) }
    func makeOther(_ input: String) -> some View { Text(input) }
}
