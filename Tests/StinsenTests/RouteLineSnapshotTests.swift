import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class RouteLineSnapshotTests: XCTestCase {
    func testEncodableStepInitializerKeepsDataAndSavedJSONShape() throws {
        let data = try JSONEncoder().encode("value")
        let direct = RouteLineStep(identifier: "first", input: data)
        let encoded = try RouteLineStep(identifier: "first", input: "value")
        XCTAssertEqual(encoded.input, direct.input)
        let sorted = JSONEncoder()
        sorted.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try sorted.encode(encoded), try sorted.encode(direct))
    }

    func testEmptyLineCompletesWithoutOpeningScreen() async throws {
        let coordinator = SnapshotCoordinator()
        let opened = await coordinator.openRouteLine([], mode: .show)
        let restored = await coordinator.restoreRouteLineSnapshot(from:
            try JSONEncoder().encode(RouteLineSnapshot(steps: [])))
        XCTAssertEqual(opened.opened, 0)
        XCTAssertTrue(opened.completed)
        XCTAssertEqual(restored.opened, 0)
        XCTAssertTrue(restored.completed)
    }

    func testRouteAndTabSnapshotJSONMatchPreviousShape() throws {
        let input = try JSONEncoder().encode("value")
        let current = RouteLineSnapshot(steps: [
            RouteLineStep(identifier: "first", input: input, children: [
                RouteLineStep(identifier: "leaf", input: input)
            ])
        ])
        let previous = PreviousRecordSnapshot(steps: [
            .init(identifier: "first", input: input, children: [
                .init(identifier: "leaf", input: input, children: [])
            ])
        ])

        let currentData = try JSONEncoder().encode(current)
        let previousData = try JSONEncoder().encode(previous)
        print("ROUTE_JSON_CURRENT \(String(decoding: currentData, as: UTF8.self))")
        print("ROUTE_JSON_PREVIOUS \(String(decoding: previousData, as: UTF8.self))")
        let currentTree = try XCTUnwrap(JSONSerialization.jsonObject(with: currentData) as? NSDictionary)
        let previousTree = try XCTUnwrap(JSONSerialization.jsonObject(with: previousData) as? NSDictionary)
        guard currentTree.isEqual(previousTree) else {
            XCTFail("Route JSON trees differ")
            return
        }

        let sortedEncoder = JSONEncoder()
        sortedEncoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try sortedEncoder.encode(current), try sortedEncoder.encode(previous))

        let currentTab = TabbedRouteLineSnapshot(tabIdentifier: "market", line: current)
        let previousTab = PreviousRecordTabbedSnapshot(tabIdentifier: "market", line: previous)
        let currentTabData = try JSONEncoder().encode(currentTab)
        let previousTabData = try JSONEncoder().encode(previousTab)
        print("TAB_JSON_CURRENT \(String(decoding: currentTabData, as: UTF8.self))")
        print("TAB_JSON_PREVIOUS \(String(decoding: previousTabData, as: UTF8.self))")
        let currentTabTree = try XCTUnwrap(JSONSerialization.jsonObject(with: currentTabData) as? NSDictionary)
        let previousTabTree = try XCTUnwrap(JSONSerialization.jsonObject(with: previousTabData) as? NSDictionary)
        guard currentTabTree.isEqual(previousTabTree) else {
            XCTFail("Tab JSON trees differ")
            return
        }
        XCTAssertEqual(try sortedEncoder.encode(currentTab), try sortedEncoder.encode(previousTab))
    }

    func testPreviousRouteAndTabJSONDecodeIntoRouteLineSnapshots() throws {
        let routeJSON = #"{"steps":[{"children":[{"children":[],"identifier":"leaf","input":"InZhbHVlIg=="}],"identifier":"first","input":"InZhbHVlIg=="}],"version":1}"#
        let tabJSON = #"{"line":{"steps":[{"children":[{"children":[],"identifier":"leaf","input":"InZhbHVlIg=="}],"identifier":"first","input":"InZhbHVlIg=="}],"version":1},"tabIdentifier":"market"}"#
        let routeData = Data(routeJSON.utf8)
        let tabData = Data(tabJSON.utf8)
        let input = try JSONEncoder().encode("value")
        let previous = PreviousRecordSnapshot(steps: [
            .init(identifier: "first", input: input, children: [
                .init(identifier: "leaf", input: input, children: [])
            ])
        ])
        let previousTab = PreviousRecordTabbedSnapshot(tabIdentifier: "market", line: previous)
        let sortedEncoder = JSONEncoder()
        sortedEncoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try sortedEncoder.encode(previous), routeData)
        XCTAssertEqual(try sortedEncoder.encode(previousTab), tabData)

        let decodedRoute = try JSONDecoder().decode(RouteLineSnapshot.self, from: routeData)
        let decodedTab = try JSONDecoder().decode(TabbedRouteLineSnapshot.self, from: tabData)
        XCTAssertEqual(decodedRoute.version, previous.version)
        XCTAssertEqual(decodedRoute.steps.count, previous.steps.count)
        let first = try XCTUnwrap(decodedRoute.steps.first)
        let previousFirst = try XCTUnwrap(previous.steps.first)
        XCTAssertEqual(first.identifier, previousFirst.identifier)
        XCTAssertEqual(first.input, previousFirst.input)
        XCTAssertEqual(first.children.count, previousFirst.children.count)
        let leaf = try XCTUnwrap(first.children.first)
        let previousLeaf = try XCTUnwrap(previousFirst.children.first)
        XCTAssertEqual(leaf.identifier, previousLeaf.identifier)
        XCTAssertEqual(leaf.input, previousLeaf.input)
        XCTAssertEqual(leaf.children.count, previousLeaf.children.count)
        XCTAssertEqual(decodedTab.tabIdentifier, previousTab.tabIdentifier)
        XCTAssertEqual(try sortedEncoder.encode(decodedTab.line), routeData)
    }

    func testCoveredRootKeepsNavigationContainerWindow() {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.route(to: \.a, "A")
        settle(fixture, coordinator: coordinator, count: 2)
        print("RESTORE_GATE baseWindow=\(fixture.base.viewIfLoaded?.window != nil) navWindow=\(fixture.base.navigationController?.viewIfLoaded?.window != nil)")
        XCTAssertNil(fixture.base.viewIfLoaded?.window)
        XCTAssertNotNil(fixture.base.navigationController?.viewIfLoaded?.window)
    }

    func testAsyncSourcePushWaitsForArrival() async {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.route(to: \.a, "A")
        await waitForArrival(coordinator)
        XCTAssertFalse(coordinator.host.hasActiveTransition)
        coordinator.route(to: \.b, "B")
        await waitForArrival(coordinator)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier),
                       ["a", "b"])
    }

    func testCurrentUIKitLineAndUnrecordedBoundary() throws {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.route(to: \.a, "A")
        settle(fixture, coordinator: coordinator, count: 2)
        coordinator.route(to: \.b, "B")
        settle(fixture, coordinator: coordinator, count: 3)
        coordinator.route(to: \.unrecorded, "C")
        settle(fixture, coordinator: coordinator, count: 4)
        coordinator.route(to: \.d, "D")
        settle(fixture, coordinator: coordinator, count: 5)

        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier),
                       ["a", "b"])

        fixture.navigation.popViewController(animated: false)
        fixture.navigation.popViewController(animated: false)
        // Popped from outside the host, which has no transition to announce it: asked at the end of every turn.
        awaitObserved("the two screens have been popped", timeout: 3, failsOnTimeout: false, until: { fixture.navigation.viewControllers.count == 3 })
        coordinator.route(to: \.d, "D")
        settle(fixture, coordinator: coordinator, count: 4)
        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier),
                       ["a", "b", "d"])
    }

    func testGrandchildAppearsOnceInSnapshot() throws {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let childBox = coordinator.route(to: \.child, "child")
        settle(fixture, coordinator: coordinator, count: 2)
        let child = try XCTUnwrap(childBox.unwrap(SnapshotChildCoordinator.self))
        let grandchildBox = child.route(to: \.grandchild, "grandchild")
        settle(fixture, coordinator: child, count: 3)
        let grandchild = try XCTUnwrap(grandchildBox.unwrap(SnapshotGrandchildCoordinator.self))
        grandchild.route(to: \.leaf, "leaf")
        settle(fixture, coordinator: grandchild, count: 4)

        let snapshot = coordinator.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), ["child"])
        guard snapshot.steps.count == 1 else { return }
        XCTAssertEqual(snapshot.steps[0].children.map(\.identifier), ["grandchild"])
        guard snapshot.steps[0].children.count == 1 else { return }
        XCTAssertEqual(snapshot.steps[0].children[0].children.map(\.identifier),
                       ["leaf"])
    }

    func testVoidAndImperativeRoutesEndSnapshot() {
        let voidCoordinator = SnapshotCoordinator()
        let voidFixture = HostFixture(coordinator: voidCoordinator)
        voidCoordinator.route(to: \.a, "A")
        settle(voidFixture, coordinator: voidCoordinator, count: 2)
        voidCoordinator.route(to: \.withoutInput)
        settle(voidFixture, coordinator: voidCoordinator, count: 3)
        voidCoordinator.route(to: \.d, "D")
        settle(voidFixture, coordinator: voidCoordinator, count: 4)
        XCTAssertEqual(voidCoordinator.captureRouteLineSnapshot().steps.map(\.identifier), ["a"])

        let imperativeCoordinator = SnapshotCoordinator()
        let imperativeFixture = HostFixture(coordinator: imperativeCoordinator)
        imperativeCoordinator.route(to: \.a, "A")
        settle(imperativeFixture, coordinator: imperativeCoordinator, count: 2)
        imperativeCoordinator.route(.push, to: Text("imperative"), id: "imperative")
        settle(imperativeFixture, coordinator: imperativeCoordinator, count: 3)
        imperativeCoordinator.route(to: \.d, "D")
        settle(imperativeFixture, coordinator: imperativeCoordinator, count: 4)
        XCTAssertEqual(imperativeCoordinator.captureRouteLineSnapshot().steps.map(\.identifier),
                       ["a"])

        let externalCoordinator = SnapshotCoordinator()
        let externalFixture = HostFixture(coordinator: externalCoordinator)
        externalCoordinator.route(to: \.a, "A")
        settle(externalFixture, coordinator: externalCoordinator, count: 2)
        externalFixture.navigation.pushViewController(UIViewController(), animated: false)
        // Pushed from outside the host, which has no transition to announce it: asked at the end of every turn.
        awaitObserved("the outside push has arrived", timeout: 3, failsOnTimeout: false, until: { externalFixture.navigation.viewControllers.count == 3 })
        XCTAssertEqual(externalCoordinator.captureRouteLineSnapshot().steps.map(\.identifier),
                       ["a"])
    }

    func testUnrecordedChildEndsParentLine() throws {
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let childBox = coordinator.route(to: \.child, "child")
        settle(fixture, coordinator: coordinator, count: 2)
        let child = try XCTUnwrap(childBox.unwrap(SnapshotChildCoordinator.self))
        child.route(to: \.unrecorded, "unrecorded")
        settle(fixture, coordinator: child, count: 3)
        coordinator.route(to: \.d, "after child")
        settle(fixture, coordinator: coordinator, count: 4)

        let snapshot = coordinator.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), ["child"])
        XCTAssertEqual(snapshot.steps.first?.children.count, 0)
    }

    func testRestoresCodableInputAndStopsAtMissingIDOrBadInput() async throws {
        let source = SnapshotCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.route(to: \.a, "saved input")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 2)
        source.route(to: \.b, "second")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 3)
        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.count, 2)
        guard snapshot.steps.count == 2 else { return }

        let restored = SnapshotCoordinator()
        let restoredFixture = HostFixture(coordinator: restored)
        let restoredCount = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(restoredCount.opened, 2)
        XCTAssertTrue(restoredCount.completed)
        XCTAssertEqual(restoredFixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(restored.received, ["saved input", "second"])
        XCTAssertTrue(restored.stack.isInStack(\SnapshotCoordinator.b))
        XCTAssertEqual(restored.stack.currentRouteKey, .declared(\SnapshotCoordinator.b))

        let missing = RouteLineSnapshot(steps: [snapshot.steps[0],
            .init(identifier: "renamed", input: snapshot.steps[1].input)])
        let partial = SnapshotCoordinator()
        let partialFixture = HostFixture(coordinator: partial)
        let partialCount = await partial.restoreRouteLineSnapshot(from: try JSONEncoder().encode(missing))
        XCTAssertEqual(partialCount.opened, 1)
        XCTAssertFalse(partialCount.completed)
        XCTAssertEqual(partialFixture.navigation.viewControllers.count, 2)

        let bad = RouteLineSnapshot(steps: [snapshot.steps[0],
            .init(identifier: snapshot.steps[1].identifier, input: Data("wrong".utf8))])
        let decoded = SnapshotCoordinator()
        let decodedFixture = HostFixture(coordinator: decoded)
        let decodedCount = await decoded.restoreRouteLineSnapshot(from: try JSONEncoder().encode(bad))
        XCTAssertEqual(decodedCount.opened, 1)
        XCTAssertFalse(decodedCount.completed)
        XCTAssertEqual(decodedFixture.navigation.viewControllers.count, 2)
    }

    func testRejectsVersionAndMalformedPayloadBeforeOpening() async throws {
        let entry = RouteLineStep(identifier: "a",
                                        input: try JSONEncoder().encode("A"))
        let coordinator = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let wrongVersionCount = await coordinator.restoreRouteLineSnapshot(from: try JSONEncoder().encode(RouteLineSnapshot(version: 99, steps: [entry])))
        let malformedCount = await coordinator.restoreRouteLineSnapshot(from: Data("{".utf8))
        XCTAssertEqual(wrongVersionCount.opened, 0)
        XCTAssertFalse(wrongVersionCount.completed)
        XCTAssertEqual(malformedCount.opened, 0)
        XCTAssertFalse(malformedCount.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
    }

    func testUnboundRestoreEndsWithoutLeavingPendingScreen() async throws {
        let coordinator = SnapshotCoordinator()
        coordinator.host.transitionTimeoutForTesting = 0.05
        let entry = RouteLineStep(identifier: "a",
                                        input: try JSONEncoder().encode("A"))
        let count = await coordinator.restoreRouteLineSnapshot(from: try JSONEncoder().encode(RouteLineSnapshot(steps: [entry])))
        XCTAssertEqual(count.opened, 0)
        XCTAssertFalse(count.completed)
        XCTAssertTrue(coordinator.stack.value.isEmpty)
    }

    func testRestoreStartedBeforeWindowAttachResumesAfterAnchorAppears() async throws {
        let coordinator = SnapshotCoordinator()
        let snapshot = RouteLineSnapshot(steps: [
            .init(identifier: "a", input: try JSONEncoder().encode("A")),
            .init(identifier: "b", input: try JSONEncoder().encode("B"))
        ])
        let data = try JSONEncoder().encode(snapshot)
        let task = Task { await coordinator.restoreRouteLineSnapshot(from: data) }
        // The restore takes the host's route-line turn before it waits for the missing anchor, so the turn being
        // held is the sign that it has started; wait for that, not for a number of yields.
        await awaitObservedAsync("the restore has taken the host's route-line turn", timeout: 3, until: {
            coordinator.host.routeLineOpenInProgress
        })
        XCTAssertTrue(coordinator.stack.value.isEmpty)

        let fixture = HostFixture(coordinator: coordinator)
        let count = await task.value
        XCTAssertEqual(count.opened, 2)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(coordinator.received, ["A", "B"])
    }

    func testRestoresChildCoordinatorThroughErasure() async throws {
        let source = SnapshotCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        let erased = source.route(to: \.child, "flow")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 2)
        let child = try XCTUnwrap(erased.unwrap(SnapshotChildCoordinator.self))
        child.route(to: \.leaf, "leaf input")
        await waitForArrival(child)
        XCTAssertTrue(child.stack.value.first?.viewController?.isAttachedToHierarchy == true)
        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), ["child"])
        XCTAssertEqual(snapshot.steps.first?.children.map(\.identifier), ["leaf"])

        let restored = SnapshotCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 2)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        let restoredChild = try XCTUnwrap(restored.stack.value.first?.childObject as? SnapshotChildCoordinator)
        XCTAssertEqual(restoredChild.received, ["leaf input"])
    }

    func testContextualAndLegacyPushesReplayAfterPriorArrival() async throws {
        let source = SnapshotTransitionCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.route(to: \.contextual, "first")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 2)
        source.route(to: \.legacy, "second")
        await waitForArrival(source)
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 3)
        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.count, 2)

        SnapshotTransitionLog.events = []
        let restored = SnapshotTransitionCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 2)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(SnapshotTransitionLog.events, ["contextual:false:1", "legacy:2"])
        XCTAssertEqual(restored.factoryFlags, [true, true])
    }

    func testModalNavigationThenPushReplaysInOrder() async throws {
        let source = SnapshotModalCoordinator()
        let sourceFixture = SnapshotAppearingFixture(coordinator: source)
        await waitForAppearance(sourceFixture.base)
        XCTAssertTrue(sourceFixture.base.didArrive)
        source.route(to: \.modal, "sheet")
        await waitForArrivalInBareHost(source)
        let sourceModal = source.stack.value.first?.viewController as? SnapshotObservedNavigationController
        XCTAssertTrue(sourceModal?.didArrive == true)
        source.route(to: \.pushed, "detail")
        await awaitObservedAsync("the pushed screen is in the modal navigation", timeout: 3, failsOnTimeout: false, until: {
            sourceModal?.viewControllers.count == 2
        })
        await waitForArrivalInBareHost(source)
        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(sourceModal?.viewControllers.count, 2)
        XCTAssertEqual(snapshot.steps.map(\.identifier),
                       ["modal", "pushed"])
        XCTAssertEqual(sourceFixture.navigation.viewControllers.count, 1)

        let restored = SnapshotModalCoordinator()
        let fixture = SnapshotAppearingFixture(coordinator: restored)
        await waitForAppearance(fixture.base)
        XCTAssertTrue(fixture.base.didArrive)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 2)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 1)
        let modalNavigation = restored.stack.value.first?.viewController as? UINavigationController
        XCTAssertEqual(modalNavigation?.viewControllers.count, 2)
        XCTAssertEqual(restored.pushSawModalArrived, [true])
    }

    private func settle<T: NavigationCoordinatable>(_ fixture: HostFixture, coordinator: T, count: Int) {
        awaitHostIdle(of: [coordinator.host], "the screen count is \(count) and the push is over", until: {
            fixture.navigation.viewControllers.count == count &&
                fixture.navigation.transitionCoordinator == nil &&
                fixture.navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3, failsOnTimeout: false)
        XCTAssertEqual(fixture.navigation.viewControllers.count, count)
    }

    /// Suspends until the host has nothing in flight. Not failing on the ceiling: what the test asserts
    /// afterwards says what was missing.
    private func waitForArrival<T: NavigationCoordinatable>(_ coordinator: T) async {
        await awaitHostIdleAsync(of: [coordinator.host], "the host has nothing in flight", timeout: 3, failsOnTimeout: false)
    }

    /// For a modal over a bare XCTest host, whose present transition never finishes: the host is not idle
    /// for UIKit's end of it, so it is asked directly whether it still holds a transition, once per turn.
    private func waitForArrivalInBareHost<T: NavigationCoordinatable>(_ coordinator: T) async {
        await awaitObservedAsync("the host holds no transition", timeout: 3, failsOnTimeout: false, until: {
            !coordinator.host.hasActiveTransition
        })
    }

    /// Suspends until the base's own `viewDidAppear` has run.
    private func waitForAppearance(_ base: SnapshotAppearingViewController) async {
        guard !base.didArrive else { return }
        let appeared = XCTestExpectation(description: "the base appeared")
        base.onArrive = { appeared.fulfill() }
        await fulfillment(of: [appeared], timeout: 3)
    }
}

private struct PreviousRecordSnapshot: Codable {
    static let currentVersion = 1

    struct Step: Codable {
        let identifier: String
        let input: Data
        let children: [Step]
    }

    let version: Int
    let steps: [Step]

    init(version: Int = currentVersion, steps: [Step]) {
        self.version = version
        self.steps = steps
    }
}

private struct PreviousRecordTabbedSnapshot: Codable {
    let tabIdentifier: String
    let line: PreviousRecordSnapshot
}

@MainActor
private final class SnapshotCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<SnapshotCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var a = makeA
    @Route(.push) var b = makeB
    @Route(.push) var unrecorded = makeUnrecorded
    @Route(.push) var d = makeD
    @Route(.push) var child = makeChild
    @Route(.push) var withoutInput = makeWithoutInput
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\SnapshotCoordinator.a), RouteLineEntry(\SnapshotCoordinator.b),
         RouteLineEntry(\SnapshotCoordinator.d), RouteLineEntry(\SnapshotCoordinator.child)]
    }
    func makeRoot() -> some View { Text("root") }
    func makeA(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeB(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeUnrecorded(_ input: String) -> some View { Text(input) }
    func makeD(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeChild(_ input: String) -> SnapshotChildCoordinator { SnapshotChildCoordinator() }
    func makeWithoutInput() -> some View { Text("void") }
}

@MainActor
private final class SnapshotChildCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<SnapshotChildCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var leaf = makeLeaf
    @Route(.push) var grandchild = makeGrandchild
    @Route(.push) var unrecorded = makeUnrecorded
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\SnapshotChildCoordinator.leaf),
         RouteLineEntry(\SnapshotChildCoordinator.grandchild)]
    }
    func makeRoot() -> some View { Text("child root") }
    func makeLeaf(_ input: String) -> some View { received.append(input); return Text(input) }
    func makeGrandchild(_ input: String) -> SnapshotGrandchildCoordinator {
        SnapshotGrandchildCoordinator()
    }
    func makeUnrecorded(_ input: String) -> some View { Text(input) }
}

@MainActor
private final class SnapshotGrandchildCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<SnapshotGrandchildCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var leaf = makeLeaf
    var routeLineEntries: [RouteLineEntry] { [RouteLineEntry(\SnapshotGrandchildCoordinator.leaf)] }
    func makeRoot() -> some View { Text("grandchild root") }
    func makeLeaf(_ input: String) -> some View { Text(input) }
}

@MainActor
private enum SnapshotTransitionLog {
    static var events: [String] = []
    static var contextual: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen, context in
                events.append("contextual:\(context.animated):\(navigation.viewControllers.count)")
                navigation.pushViewController(screen, animated: context.animated)
            },
            dismiss: { _ in }
        )
    }
    static var legacy: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in UIHostingController(rootView: content) },
            push: { navigation, screen in
                events.append("legacy:\(navigation.viewControllers.count)")
                navigation.pushViewController(screen, animated: true)
            },
            dismiss: { _ in }
        )
    }
}

@MainActor
private final class SnapshotTransitionCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<SnapshotTransitionCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(SnapshotTransitionLog.contextual) var contextual = makeContextual
    @Route(SnapshotTransitionLog.legacy) var legacy = makeLegacy
    var factoryFlags: [Bool] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\SnapshotTransitionCoordinator.contextual),
         RouteLineEntry(\SnapshotTransitionCoordinator.legacy)]
    }
    func makeRoot() -> some View { Text("root") }
    func makeContextual(_ input: String) -> some View {
        factoryFlags.append(isRestoring)
        return Text(input)
    }
    func makeLegacy(_ input: String) -> some View {
        factoryFlags.append(isRestoring)
        return Text(input)
    }
}

@MainActor
private enum SnapshotModalPresentation {
    static var navigation: AnyPresentationType {
        AnyPresentationType(
            make: { content, _ in
                SnapshotObservedNavigationController(rootViewController: UIHostingController(rootView: content))
            },
            present: { parent, navigation in
                parent.present(navigation, animated: true)
            },
            dismiss: { $0.dismiss(animated: false) },
            kind: .modal
        )
    }
}

@MainActor
private final class SnapshotObservedNavigationController: UINavigationController, ScreenLifecycleReporting {
    var didArrive = false
    let screenLifecycleReporter = ScreenLifecycleReporter()

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        screenLifecycleReporter.viewWillAppear(self, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        didArrive = true
        screenLifecycleReporter.viewDidAppear(self, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        screenLifecycleReporter.viewWillDisappear(self, animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        screenLifecycleReporter.viewDidDisappear(self, animated: animated)
    }
}

@MainActor
private final class SnapshotAppearingViewController: UIViewController {
    var didArrive = false
    /// Called from `viewDidAppear`, so a test waits on the appearance itself.
    var onArrive: (() -> Void)?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        didArrive = true
        onArrive?()
    }
}

@MainActor
private final class SnapshotAppearingFixture {
    let window: UIWindow
    let navigation: UINavigationController
    let base = SnapshotAppearingViewController()

    init<T: NavigationCoordinatable>(coordinator: T) {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        navigation = UINavigationController(rootViewController: base)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.loadViewIfNeeded()
        base.loadViewIfNeeded()
        window.layoutIfNeeded()
        coordinator.host.bind(base: base)
        DeferredMisuseReportLifetime.register(coordinator.host)
        precondition(base.viewIfLoaded?.window != nil)
    }

    deinit {
        window.isHidden = true
    }
}

@MainActor
private final class SnapshotModalCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<SnapshotModalCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(SnapshotModalPresentation.navigation) var modal = makeModal
    @Route(.push) var pushed = makePushed
    var pushSawModalArrived: [Bool] = []
    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\SnapshotModalCoordinator.modal),
         RouteLineEntry(\SnapshotModalCoordinator.pushed)]
    }
    func makeRoot() -> some View { Text("root") }
    func makeModal(_ input: String) -> some View { Text(input) }
    func makePushed(_ input: String) -> some View {
        let modal = stack.value.first?.viewController as? SnapshotObservedNavigationController
        pushSawModalArrived.append(modal?.didArrive == true)
        return Text(input)
    }
}
