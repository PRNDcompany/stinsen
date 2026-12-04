import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
private enum LinePresentation {
    static var contexts: [(animated: Bool, isRestoring: Bool, screen: ObjectIdentifier, depth: Int)] = []

    static var push: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen, context in
                contexts.append((context.animated, context.isRestoring,
                                 ObjectIdentifier(screen), navigation.viewControllers.count))
                navigation.pushViewController(screen, animated: context.animated)
            },
            dismiss: { _ in }
        )
    }
}

@MainActor
private final class LineCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<LineCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(LinePresentation.push) var first = makeFirst
    @Route(LinePresentation.push) var second = makeSecond
    @Route(LinePresentation.push) var child = makeChild
    var factoryFlags: [Bool] = []
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\LineCoordinator.first), RouteLineEntry(\LineCoordinator.second),
         RouteLineEntry(\LineCoordinator.child)]
    }

    func makeRoot() -> some View { Text("root") }
    func makeFirst(_ input: String) -> some View {
        factoryFlags.append(isRestoring)
        received.append(input)
        return Text(input)
    }
    func makeSecond(_ input: String) -> some View {
        factoryFlags.append(isRestoring)
        received.append(input)
        return Text(input)
    }
    func makeChild(_ input: String) -> LineChildCoordinator {
        factoryFlags.append(isRestoring)
        received.append(input)
        return LineChildCoordinator()
    }
}

@MainActor
private final class LineChildCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<LineChildCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(LinePresentation.push) var leaf = makeLeaf
    var factoryFlags: [Bool] = []
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] { [RouteLineEntry(\LineChildCoordinator.leaf)] }

    func makeRoot() -> some View { Text("child root") }
    func makeLeaf(_ input: String) -> some View {
        factoryFlags.append(isRestoring)
        received.append(input)
        return Text(input)
    }
}

@MainActor
final class RecordLineHostedTests: XCTestCase {
    override func setUp() {
        super.setUp()
        DeferredMisuseReportLifetime.begin()
        LinePresentation.contexts = []
    }

    override func tearDown() {
        DeferredMisuseReportLifetime.end()
        super.tearDown()
    }

    func testOpenModeAddsTwoScreensAndChildOnCurrentStack() async throws {
        let coordinator = LineCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        let steps: [RouteLineStep] = [
            .init(identifier: "first", input: try JSONEncoder().encode("one")),
            .init(identifier: "child", input: try JSONEncoder().encode("flow"), children: [
                .init(identifier: "leaf", input: try JSONEncoder().encode("detail"))
            ])
        ]

        let count = await coordinator.openRouteLine(steps, mode: .show)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 4)
        XCTAssertEqual(coordinator.received, ["one", "flow"])
        let child = try XCTUnwrap(coordinator.stack.value.last?.childObject as? LineChildCoordinator)
        XCTAssertEqual(child.received, ["detail"])
        XCTAssertEqual(coordinator.factoryFlags, [false, false])
        XCTAssertEqual(child.factoryFlags, [false])
        XCTAssertEqual(LinePresentation.contexts.map { $0.animated }, [true, true, true])
        XCTAssertEqual(LinePresentation.contexts.map { $0.isRestoring }, [false, false, false])
        XCTAssertTrue(fixture.navigation.topViewController === child.stack.value.first?.viewController)
        XCTAssertTrue(fixture.navigation.topViewController?.viewIfLoaded?.window != nil)
    }

    func testOpenModeStartsAboveExistingTwoScreenStackAndStopsAtUnknownName() async throws {
        let coordinator = LineCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        coordinator.route(to: \.first, "existing one")
        fixture.settle(until: { fixture.navigation.viewControllers.count == 2 &&
            !coordinator.host.hasActiveTransition })
        coordinator.route(to: \.second, "existing two")
        fixture.settle(until: { fixture.navigation.viewControllers.count == 3 &&
            !coordinator.host.hasActiveTransition })
        print("P6_LINE_SETUP depth=\(fixture.navigation.viewControllers.count) active=\(coordinator.host.hasActiveTransition) hooks=\(LinePresentation.contexts.count)")
        LinePresentation.contexts = []
        coordinator.factoryFlags = []

        let count = await coordinator.openRouteLine([
            .init(identifier: "first", input: try JSONEncoder().encode("added")),
            .init(identifier: "unknown", input: try JSONEncoder().encode("stop")),
            .init(identifier: "second", input: try JSONEncoder().encode("unreached"))
        ], mode: .show)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 4)
        XCTAssertEqual(coordinator.received, ["existing one", "existing two", "added"])
        XCTAssertEqual(coordinator.factoryFlags, [false])
        for event in LinePresentation.contexts {
            let record = coordinator.stack.value.first { record in
                record.viewController.map(ObjectIdentifier.init) == event.screen
            }
            print("P6_LINE_PUSH screen=\(event.screen) route=\(record.map { String(describing: $0.route) } ?? "missing") input=\(record?.input as? String ?? "missing") depthBefore=\(event.depth) animated=\(event.animated) restoring=\(event.isRestoring)")
        }
        XCTAssertFalse(LinePresentation.contexts.isEmpty)
        XCTAssertTrue(LinePresentation.contexts.allSatisfy { $0.animated && !$0.isRestoring })
    }
}
