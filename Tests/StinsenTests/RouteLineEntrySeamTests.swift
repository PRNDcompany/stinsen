import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

extension TestNavigationCoordinator: RouteLineProviding {
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\TestNavigationCoordinator.detailWithInput)]
    }
}

@MainActor
final class RouteLineEntrySeamTests: XCTestCase {
    func testAppNameOpensKeyPathRoute() async throws {
        let coordinator = StableRouteCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let input = try JSONEncoder().encode("saved")
        let count = await coordinator.openRouteLine([
            RouteLineStep(identifier: "app.detail", input: input)
        ], mode: .show)

        XCTAssertEqual(count.opened, 1)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertEqual(coordinator.received, ["saved"])
        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier), ["app.detail"])
    }

    func testCoordinatorRegistrationUsesPropertyNameAndKeepsDeclaredRoute() throws {
        let coordinator = TestNavigationCoordinator()
        let entry = try XCTUnwrap(coordinator.resolvedRouteLineEntries().only)
        XCTAssertEqual(entry.identifier, "detailWithInput")
        XCTAssertEqual(entry.route, .declared(\TestNavigationCoordinator.detailWithInput))

        let input = try XCTUnwrap(entry.entry.encodeInput("saved"))
        let restored = TestNavigationCoordinator()
        let restoredEntry = try XCTUnwrap(restored.resolvedRouteLineEntries().only)
        restoredEntry.entry.reopen(restored, input)

        XCTAssertEqual(restored.stack.currentRouteKey,
                       .declared(\TestNavigationCoordinator.detailWithInput))
        XCTAssertTrue(restored.stack.isInStack(\TestNavigationCoordinator.detailWithInput))
        XCTAssertNoThrow(try restored.focusFirst(\.detailWithInput, "saved", comparator: ==))
    }

    func testDuplicateRegistrationIsReportedAndSkipped() {
        let coordinator = DuplicateRouteLineCoordinator()
        var messages: [String] = []
        let oldAssert = RouteLineEntryMisuse.assertHandler
        let oldObserver = RouteLineEntryMisuse.observer
        RouteLineEntryMisuse.assertHandler = { _ in }
        RouteLineEntryMisuse.observer = { messages.append($0) }
        defer {
            RouteLineEntryMisuse.assertHandler = oldAssert
            RouteLineEntryMisuse.observer = oldObserver
        }
        XCTAssertEqual(coordinator.resolvedRouteLineEntries().count, 0)
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages[0].contains("duplicate"))
    }

    func testUnmatchedRegistrationIsReportedAndSkipped() {
        let coordinator = UnmatchedRouteLineCoordinator()
        var messages: [String] = []
        let oldAssert = RouteLineEntryMisuse.assertHandler
        let oldObserver = RouteLineEntryMisuse.observer
        RouteLineEntryMisuse.assertHandler = { _ in }
        RouteLineEntryMisuse.observer = { messages.append($0) }
        defer {
            RouteLineEntryMisuse.assertHandler = oldAssert
            RouteLineEntryMisuse.observer = oldObserver
        }
        XCTAssertTrue(coordinator.resolvedRouteLineEntries().isEmpty)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0], "Stinsen: a route-line entry identifier could not be found")
    }

    func testContextualPresentAndPushReceiveRestoreContext() {
        var presented: [PresentationContext] = []
        let modal = AnyPresentationType(
            make: { _, _ in UIViewController() },
            present: { _, _, context in presented.append(context) }
        )
        modal.presented(parent: UIViewController(), content: UIViewController(),
                        context: PresentationContext(),
                        onAppeared: {}, onDismissed: {})
        modal.presented(parent: UIViewController(), content: UIViewController(),
                        context: PresentationContext(animated: false, isRestoring: true),
                        onAppeared: {}, onDismissed: {})
        XCTAssertEqual(presented.map(\.animated), [true, false])
        XCTAssertEqual(presented.map(\.isRestoring), [false, true])

        var pushed: [PresentationContext] = []
        let push = AnyPresentationType(
            make: { _, _ in UIViewController() },
            push: { _, _, context in pushed.append(context) },
            dismiss: { _ in }
        )
        if case .navigationContainer = push.target {
            XCTAssertTrue(push.contextualPush?(UINavigationController(), UIViewController(),
                                               PresentationContext()) == true)
            XCTAssertTrue(push.contextualPush?(UINavigationController(), UIViewController(),
                                               PresentationContext(animated: false, isRestoring: true)) == true)
        } else {
            XCTFail("expected navigation container")
        }
        XCTAssertEqual(pushed.map(\.animated), [true, false])
        XCTAssertEqual(pushed.map(\.isRestoring), [false, true])
    }

    func testLegacyPresentKeepsItsExistingCall() {
        var calls = 0
        let legacy = AnyPresentationType(
            make: { _, _ in UIViewController() },
            present: { _, _ in calls += 1 }
        )
        legacy.presented(parent: UIViewController(), content: UIViewController(),
                         context: PresentationContext(animated: false, isRestoring: true),
                         onAppeared: {}, onDismissed: {})
        XCTAssertEqual(calls, 1)
    }

    func testBuiltInPushUsesContextAnimation() {
        let navigationController = AnimationSpyNavigationController()
        let push = AnyPresentationType.push
        XCTAssertTrue(push.contextualPush?(navigationController, UIViewController(),
                                           PresentationContext(animated: false, isRestoring: true)) == true)
        XCTAssertEqual(navigationController.lastAnimated, false)
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}

@MainActor
private final class DuplicateRouteLineCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<DuplicateRouteLineCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var detail = makeDetail
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\DuplicateRouteLineCoordinator.detail),
         RouteLineEntry(\DuplicateRouteLineCoordinator.detail)]
    }
    func makeRoot() -> some View { Text("Root") }
    func makeDetail(_ value: String) -> some View { Text(value) }
}

@MainActor
private final class UnmatchedRouteLineCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<UnmatchedRouteLineCoordinator>(initial: \.root)
    @Root var root = makeRoot
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\TestNavigationCoordinator.detailWithInput)]
    }
    func makeRoot() -> some View { Text("Root") }
}

@MainActor
private final class StableRouteCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<StableRouteCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var detail = makeDetail
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\StableRouteCoordinator.detail, name: "app.detail")]
    }
    func makeRoot() -> some View { Text("Root") }
    func makeDetail(_ value: String) -> some View {
        received.append(value)
        return Text(value)
    }
}

@MainActor
private final class AnimationSpyNavigationController: UINavigationController {
    var lastAnimated: Bool?

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        lastAnimated = animated
    }
}
