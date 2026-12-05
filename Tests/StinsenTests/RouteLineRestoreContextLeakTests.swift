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
        // host while the restore is still waiting for that screen's arrival.
        let deadline = Date().addingTimeInterval(3)
        while restored.host.storedRecordIDs.isEmpty && Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        let restoreWasInFlight = !restoreFinished
        restored.route(to: \.other, "other")

        let restoredCount = await task.value
        await waitForQuiet(restored)
        let otherDeadline = Date().addingTimeInterval(3)
        while !LeakLog.events.contains(where: { $0.hasPrefix("other:") }) && Date() < otherDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertTrue(restoreWasInFlight, "the other route must be sent while the restore is waiting")
        XCTAssertEqual(restoredCount.opened, 1)
        XCTAssertTrue(restoredCount.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        // The restored screen keeps the restore context; the other route gets the normal one.
        XCTAssertTrue(LeakLog.events.contains("saved:animated=false:restoring=true"), "\(LeakLog.events)")
        XCTAssertTrue(LeakLog.events.contains("other:animated=true:restoring=false"), "\(LeakLog.events)")
    }

    private func waitForQuiet<T: NavigationCoordinatable>(_ coordinator: T) async {
        let deadline = Date().addingTimeInterval(3)
        while coordinator.host.hasActiveTransition && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

@MainActor
private enum LeakLog {
    static var events: [String] = []

    static func presentation(_ name: String) -> AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen, context in
                events.append("\(name):animated=\(context.animated):restoring=\(context.isRestoring)")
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
