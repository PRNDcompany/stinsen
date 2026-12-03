import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

extension TestNavigationCoordinator: RecordRouteProviding {
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\TestNavigationCoordinator.detailWithInput)]
    }
}

@MainActor
final class RecordRouteSeamTests: XCTestCase {
    func testCoordinatorRegistrationUsesPropertyNameAndKeepsDeclaredRoute() throws {
        let coordinator = TestNavigationCoordinator()
        let entry = try XCTUnwrap(coordinator.resolvedRecordRoutes().only)
        XCTAssertEqual(entry.identifier, "TestNavigationCoordinator.detailWithInput")
        XCTAssertEqual(entry.route, .declared(\TestNavigationCoordinator.detailWithInput))

        let input = try XCTUnwrap(entry.entry.encodeInput("saved"))
        let restored = TestNavigationCoordinator()
        let restoredEntry = try XCTUnwrap(restored.resolvedRecordRoutes().only)
        restoredEntry.entry.reopen(restored, input)

        XCTAssertEqual(restored.stack.currentRouteKey,
                       .declared(\TestNavigationCoordinator.detailWithInput))
        XCTAssertTrue(restored.stack.isInStack(\TestNavigationCoordinator.detailWithInput))
        XCTAssertNoThrow(try restored.focusFirst(\.detailWithInput, "saved", comparator: ==))
    }

    func testDuplicateRegistrationIsReportedAndSkipped() {
        let coordinator = DuplicateRecordCoordinator()
        var messages: [String] = []
        let oldAssert = RecordRouteMisuse.assertHandler
        let oldObserver = RecordRouteMisuse.observer
        RecordRouteMisuse.assertHandler = { _ in }
        RecordRouteMisuse.observer = { messages.append($0) }
        defer {
            RecordRouteMisuse.assertHandler = oldAssert
            RecordRouteMisuse.observer = oldObserver
        }
        XCTAssertEqual(coordinator.resolvedRecordRoutes().count, 0)
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages[0].contains("duplicate"))
    }

    func testUnmatchedRegistrationIsReportedAndSkipped() {
        let coordinator = UnmatchedRecordCoordinator()
        var messages: [String] = []
        let oldAssert = RecordRouteMisuse.assertHandler
        let oldObserver = RecordRouteMisuse.observer
        RecordRouteMisuse.assertHandler = { _ in }
        RecordRouteMisuse.observer = { messages.append($0) }
        defer {
            RecordRouteMisuse.assertHandler = oldAssert
            RecordRouteMisuse.observer = oldObserver
        }
        XCTAssertTrue(coordinator.resolvedRecordRoutes().isEmpty)
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages[0].contains("name could not be found"))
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
private final class DuplicateRecordCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<DuplicateRecordCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var detail = makeDetail
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\DuplicateRecordCoordinator.detail),
         RecordRoute(\DuplicateRecordCoordinator.detail)]
    }
    func makeRoot() -> some View { Text("Root") }
    func makeDetail(_ value: String) -> some View { Text(value) }
}

@MainActor
private final class UnmatchedRecordCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<UnmatchedRecordCoordinator>(initial: \.root)
    @Root var root = makeRoot
    var recordRoutes: [RecordRoute] {
        [RecordRoute(\TestNavigationCoordinator.detailWithInput)]
    }
    func makeRoot() -> some View { Text("Root") }
}

@MainActor
private final class AnimationSpyNavigationController: UINavigationController {
    var lastAnimated: Bool?

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        lastAnimated = animated
    }
}
