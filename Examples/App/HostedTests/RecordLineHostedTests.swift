import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
private enum LinePresentation {
    static var contexts: [(animated: Bool, isRestoring: Bool)] = []

    static var push: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen, context in
                contexts.append((context.animated, context.isRestoring))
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
         RouteLineEntry(\LineCoordinator.child),
         RouteLineEntry(call: "openRecordedChild(_:)") { (coordinator: LineCoordinator, input: String) in
             coordinator.openRecordedChild(input, openLeaf: true)
         }]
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

    func openRecordedChild(_ input: String, openLeaf: Bool) {
        captureRouteCall("openRecordedChild(_:)", input) {
            route(to: \.child, input)
        }
        if openLeaf {
            (stack.value.last?.childObject as? LineChildCoordinator)?.route(to: \.leaf, "early")
        }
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
        XCTAssertEqual(count.opened, 3)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 4)
        XCTAssertEqual(coordinator.received, ["one", "flow"])
        let child = try XCTUnwrap(coordinator.stack.value.last?.childObject as? LineChildCoordinator)
        XCTAssertEqual(child.received, ["detail"])
        XCTAssertEqual(coordinator.factoryFlags, [false, false])
        XCTAssertEqual(child.factoryFlags, [false])
        XCTAssertEqual(LinePresentation.contexts.map { $0.animated }, [false, false, true])
        XCTAssertEqual(LinePresentation.contexts.map { $0.isRestoring }, [false, false, false])
        XCTAssertTrue(fixture.navigation.topViewController === child.stack.value.first?.viewController)
        XCTAssertTrue(fixture.navigation.topViewController?.viewIfLoaded?.window != nil)
    }

    func testOpenModeStartsAboveExistingTwoScreenStackAndStopsAtUnknownName() async throws {
        let coordinator = LineCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        // Seed the existing two-screen stack without an animated transition still in
        // flight when the observation list is cleared for the one .show step below.
        let seeded = await coordinator.openRouteLine([
            .init(identifier: "first", input: try JSONEncoder().encode("existing one")),
            .init(identifier: "second", input: try JSONEncoder().encode("existing two"))
        ], mode: .restore)
        XCTAssertEqual(seeded.opened, 2)
        XCTAssertTrue(seeded.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(LinePresentation.contexts.map { $0.animated }, [false, false])
        XCTAssertEqual(LinePresentation.contexts.map { $0.isRestoring }, [true, true])
        LinePresentation.contexts = []
        coordinator.factoryFlags = []

        let count = await coordinator.openRouteLine([
            .init(identifier: "first", input: try JSONEncoder().encode("added")),
            .init(identifier: "unknown", input: try JSONEncoder().encode("stop")),
            .init(identifier: "second", input: try JSONEncoder().encode("unreached"))
        ], mode: .show)
        XCTAssertEqual(count.opened, 1)
        XCTAssertFalse(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 4)
        XCTAssertEqual(coordinator.received, ["existing one", "existing two", "added"])
        XCTAssertEqual(coordinator.factoryFlags, [false])
        XCTAssertEqual(LinePresentation.contexts.map { $0.animated }, [false])
        XCTAssertEqual(LinePresentation.contexts.map { $0.isRestoring }, [false])
    }

    func testOverlappingLinesOnSameHostFinishInCallOrder() async throws {
        let coordinator = LineCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        var firstFinished = false
        let first = Task {
            let result = await coordinator.openRouteLine([
                .init(identifier: "first", input: try JSONEncoder().encode("one")),
                .init(identifier: "second", input: try JSONEncoder().encode("two"))
            ], mode: .show)
            firstFinished = true
            return result
        }
        let deadline = Date().addingTimeInterval(3)
        while coordinator.received.isEmpty && Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(coordinator.received, ["one"])
        XCTAssertFalse(firstFinished)
        let second = Task {
            await coordinator.openRouteLine([
                .init(identifier: "first", input: try JSONEncoder().encode("three"))
            ], mode: .show)
        }

        let firstResult = try await first.value
        let secondResult = try await second.value
        XCTAssertEqual(firstResult.opened, 2)
        XCTAssertTrue(firstResult.completed)
        XCTAssertEqual(secondResult.opened, 1)
        XCTAssertTrue(secondResult.completed)
        XCTAssertEqual(coordinator.received, ["one", "two", "three"])
        XCTAssertEqual(fixture.navigation.viewControllers.count, 4)
        XCTAssertEqual(LinePresentation.contexts.map { $0.animated }, [false, true, true])
    }

    func testRecordedCallThatOpenedChildDoesNotOpenSavedChildAgain() async throws {
        let coordinator = LineCoordinator()
        let fixture = AppHostFixture(coordinator: coordinator)
        let result = await coordinator.openRouteLine([
            .init(identifier: "openRecordedChild(_:)", input: try JSONEncoder().encode("flow"),
                  children: [.init(identifier: "leaf", input: try JSONEncoder().encode("saved"))])
        ], mode: .show)

        XCTAssertEqual(result.opened, 1)
        XCTAssertFalse(result.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        let child = try XCTUnwrap(coordinator.stack.value.last?.childObject as? LineChildCoordinator)
        XCTAssertEqual(child.received, ["early"])
        XCTAssertEqual(LinePresentation.contexts.map { $0.animated }, [false, true])
        XCTAssertEqual(LinePresentation.contexts.map { $0.isRestoring }, [false, false])
    }
}
