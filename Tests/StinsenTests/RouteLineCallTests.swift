import SwiftUI
import UIKit
import XCTest
@testable import Stinsen

@MainActor
final class RouteLineCallTests: XCTestCase {
    private let first = "routeToFirst(text:)"
    private let second = "routeToSecond(item:)"
    private let third = "routeToThird(args:)"

    // MARK: - Line of calls

    func testThreeCallsRecordNamedStepsWithArgumentJSON() throws {
        let coordinator = CallCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        openThree(coordinator, fixture)

        let snapshot = coordinator.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), [first, second, third])
        guard snapshot.steps.count == 3 else { return }
        XCTAssertEqual(try JSONDecoder().decode(String.self, from: snapshot.steps[0].input), "one")
        XCTAssertEqual(try JSONDecoder().decode(CallItem.self, from: snapshot.steps[1].input),
                       CallItem(id: 2, title: "two"))
        XCTAssertEqual(try JSONDecoder().decode(CallThirdArgs.self, from: snapshot.steps[2].input),
                       CallThirdArgs(count: 3, flag: true))
    }

    func testSavedIdentifiersCarryNoCoordinatorTypeName() {
        let coordinator = CallCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.routeToFirst(text: "one")
        settle(fixture, coordinator, count: 2)
        coordinator.route(to: \.keyPathScreen, "kp")
        settle(fixture, coordinator, count: 3)

        let identifiers = coordinator.captureRouteLineSnapshot().steps.map(\.identifier)
        XCTAssertEqual(identifiers, ["routeToFirst(text:)", "keyPathScreen"])
        XCTAssertFalse(identifiers.contains { $0.contains("CallCoordinator") || $0.contains(".") })
    }

    func testSnapshotRestoresSameThreeScreensInNewTree() async throws {
        let source = CallCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        await openThreeAsync(source, sourceFixture)
        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.count, 3)

        let restored = CallCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 3)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 4)
        XCTAssertEqual(restored.opened, ["first:one", "second:2:two", "third:3:true"])

        // A restored line is recorded again, so it can be restored once more.
        await awaitHostIdleAsync(of: [restored.host], "the restored line's last transition is over", timeout: 10, failsOnTimeout: false)
        let again = restored.captureRouteLineSnapshot()
        XCTAssertEqual(again.steps.map(\.identifier), [first, second, third])
        guard again.steps.count == 3 else { return }
        XCTAssertEqual(try JSONDecoder().decode(String.self, from: again.steps[0].input), "one")
        XCTAssertEqual(try JSONDecoder().decode(CallItem.self, from: again.steps[1].input),
                       CallItem(id: 2, title: "two"))
        XCTAssertEqual(try JSONDecoder().decode(CallThirdArgs.self, from: again.steps[2].input),
                       CallThirdArgs(count: 3, flag: true))
    }

    func testUnwrappedRouteInTheMiddleEndsSnapshotThere() {
        let coordinator = CallCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.routeToFirst(text: "one")
        settle(fixture, coordinator, count: 2)
        coordinator.route(.push, to: Text("plain"))
        settle(fixture, coordinator, count: 3)
        coordinator.routeToThird(args: CallThirdArgs(count: 3, flag: true))
        settle(fixture, coordinator, count: 4)

        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier), [first])
    }

    func testClosedTopScreenLeavesSnapshot() {
        let coordinator = CallCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        openThree(coordinator, fixture)
        let popped = fixture.navigation.popViewController(animated: false)
        fixture.window.layoutIfNeeded()
        // The snapshot judges a screen alive while it is attached to anything, so wait for
        // UIKit to let go of the popped one.
        // UIKit's letting go of a screen has no signal; asked at the end of every turn. Not failing on the
        // ceiling: the count and the snapshot below say what was left.
        awaitObserved("UIKit has let go of the popped screen", timeout: 3, failsOnTimeout: false, until: { popped?.isAttachedToHierarchy != true })
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)

        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier), [first, second])
    }

    // MARK: - Mixed with KeyPath routes and children

    func testCallAndKeyPathStepsMixInOneLineWithChildren() async throws {
        let source = CallCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.routeToFirst(text: "one")
        await settleAsync(sourceFixture, source, count: 2)
        source.route(to: \.keyPathScreen, "kp")
        await settleAsync(sourceFixture, source, count: 3)
        source.routeToFlow(name: "flow")
        await settleAsync(sourceFixture, source, count: 4)
        let sourceChild = try XCTUnwrap(source.flowChild)
        sourceChild.route(to: \.leaf, "leaf")
        await settleAsync(sourceFixture, sourceChild, count: 5)

        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier),
                       [first, "keyPathScreen", "routeToFlow(name:)"])
        XCTAssertEqual(snapshot.steps.last?.children.map(\.identifier), ["leaf"])

        let restored = CallCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 4)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 5)
        XCTAssertEqual(restored.opened, ["first:one", "kp:kp", "flow:flow"])
        XCTAssertEqual(restored.flowChild?.received, ["leaf"])
    }

    // MARK: - Marking rules

    func testCallThatOpensZeroOrTwoRecordsLeavesNoMark() {
        let coordinator = CallCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.routeToFirst(text: "one")
        settle(fixture, coordinator, count: 2)

        coordinator.routeToNothing(text: "none")
        XCTAssertEqual(markedIdentifiers(coordinator), [first])

        coordinator.routeToTwo(text: "two")
        settle(fixture, coordinator, count: 4)
        XCTAssertEqual(markedIdentifiers(coordinator), [first])
        XCTAssertEqual(coordinator.captureRouteLineSnapshot().steps.map(\.identifier), [first])
    }

    func testNestedCallsKeepTheOuterMark() async throws {
        let source = CallCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.routeToOuter(text: "nested")
        await settleAsync(sourceFixture, source, count: 2)
        let outer = "routeToOuter(text:)"
        XCTAssertEqual(markedIdentifiers(source), [outer])
        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.map(\.identifier), [outer])

        let restored = CallCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 1)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertEqual(restored.opened, ["first:nested"])
        XCTAssertEqual(markedIdentifiers(restored), [outer])
    }

    func testReplayThatOpensChildScreenEarlyDoesNotFollowChildren() async throws {
        let source = CallCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.routeToFlow(name: "flow")
        await settleAsync(sourceFixture, source, count: 2)
        let sourceChild = try XCTUnwrap(source.flowChild)
        sourceChild.route(to: \.leaf, "leaf")
        await settleAsync(sourceFixture, sourceChild, count: 3)
        let snapshot = source.captureRouteLineSnapshot()
        XCTAssertEqual(snapshot.steps.first?.children.count, 1)

        let restored = CallCoordinator()
        restored.replayOpensChildEarly = true
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 1)
        XCTAssertFalse(count.completed)
        // The replay itself pushed the child's "early" leaf; the saved leaf was not pushed again.
        await awaitHostIdleAsync(of: [restored.host], "the early leaf has been pushed", until: {
            fixture.navigation.viewControllers.count == 3
        }, timeout: 10, failsOnTimeout: false)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 3)
        XCTAssertEqual(restored.flowChild?.received, ["early"])
    }

    func testUnregisteredCoordinatorOnlyPerformsAndLeavesNoMark() {
        let coordinator = PlainCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        let result: Int = coordinator.captureRouteCall("routeToPlain(text:)", "plain") {
            coordinator.route(.push, to: Text("plain"))
            return 42
        }
        XCTAssertEqual(result, 42)
        awaitHostIdle(of: [coordinator.host], "the plain screen has been pushed", until: {
            fixture.navigation.viewControllers.count == 2
        }, timeout: 3, failsOnTimeout: false)
        XCTAssertTrue(coordinator.unboundHost.records.allSatisfy { $0.routeLineCall == nil })
    }

    func testRouteLineNoArgsSavesAsEmptyJSONObject() throws {
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(RouteLineNoArgs()), as: UTF8.self), "{}")
        XCTAssertEqual(try JSONDecoder().decode(RouteLineNoArgs.self, from: Data("{}".utf8)), RouteLineNoArgs())

        let coordinator = CallCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        coordinator.captureRouteCall("routeToNone()", RouteLineNoArgs()) {
            coordinator.route(.push, to: Text("none"))
        }
        settle(fixture, coordinator, count: 2)
        let input = coordinator.unboundHost.records.compactMap { $0.routeLineCall?.input }.first
        XCTAssertEqual(input.map { String(decoding: $0, as: UTF8.self) }, "{}")
    }

    func testStableNameStillOpensAfterFunctionRename() async throws {
        let before = StableCallCoordinator(renamed: false)
        let beforeFixture = HostFixture(coordinator: before)
        before.routeBeforeRename(text: "saved")
        await settleAsync(beforeFixture, before, count: 2)
        let saved = before.captureRouteLineSnapshot()
        XCTAssertEqual(saved.steps.map(\.identifier), ["app.first"])

        let after = StableCallCoordinator(renamed: true)
        let fixture = HostFixture(coordinator: after)
        let count = await after.openRouteLine(saved.steps, mode: .show)

        XCTAssertEqual(count.opened, 1)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertEqual(after.opened, ["renamed:saved"])
        XCTAssertEqual(after.captureRouteLineSnapshot().steps.map(\.identifier), ["app.first"])
    }

    // MARK: - Helpers

    private func openThree(_ coordinator: CallCoordinator, _ fixture: HostFixture) {
        coordinator.routeToFirst(text: "one")
        settle(fixture, coordinator, count: 2)
        coordinator.routeToSecond(item: CallItem(id: 2, title: "two"))
        settle(fixture, coordinator, count: 3)
        coordinator.routeToThird(args: CallThirdArgs(count: 3, flag: true))
        settle(fixture, coordinator, count: 4)
    }

    private func openThreeAsync(_ coordinator: CallCoordinator, _ fixture: HostFixture) async {
        coordinator.routeToFirst(text: "one")
        await settleAsync(fixture, coordinator, count: 2)
        coordinator.routeToSecond(item: CallItem(id: 2, title: "two"))
        await settleAsync(fixture, coordinator, count: 3)
        coordinator.routeToThird(args: CallThirdArgs(count: 3, flag: true))
        await settleAsync(fixture, coordinator, count: 4)
    }

    private func markedIdentifiers(_ coordinator: CallCoordinator) -> [String] {
        coordinator.unboundHost.records.compactMap { $0.routeLineCall?.identifier }
    }

    /// For async tests: the run loop cannot be handed to a waiter from inside an async body without the host
    /// being kept from finishing its transition, so this suspends and the host's idle wake resumes it. Not
    /// failing on the ceiling: the count asserted after says what was missing.
    private func settleAsync<T: NavigationCoordinatable>(_ fixture: HostFixture, _ coordinator: T, count: Int) async {
        await awaitHostIdleAsync(of: [coordinator.host], "the screen count is \(count) and the push is over", until: {
            fixture.navigation.viewControllers.count == count &&
                fixture.navigation.transitionCoordinator == nil &&
                fixture.navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 10, failsOnTimeout: false)
        XCTAssertEqual(fixture.navigation.viewControllers.count, count)
    }

    private func settle<T: NavigationCoordinatable>(_ fixture: HostFixture, _ coordinator: T, count: Int) {
        awaitHostIdle(of: [coordinator.host], "the screen count is \(count) and the push is over", until: {
            fixture.navigation.viewControllers.count == count &&
                fixture.navigation.transitionCoordinator == nil &&
                fixture.navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3, failsOnTimeout: false)
        XCTAssertEqual(fixture.navigation.viewControllers.count, count)
    }
}

private struct CallItem: Codable, Equatable {
    let id: Int
    let title: String
}

private struct CallThirdArgs: Codable, Equatable {
    let count: Int
    let flag: Bool
}

@MainActor
private final class CallCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<CallCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var keyPathScreen = makeKeyPathScreen
    var opened: [String] = []
    var flowChild: CallChildCoordinator?
    var replayOpensChildEarly = false

    var routeLineEntries: [RouteLineEntry] {
        [RouteLineEntry(\CallCoordinator.keyPathScreen),
         RouteLineEntry(call: "routeToFirst(text:)") { (coordinator: CallCoordinator, text: String) in
             coordinator.routeToFirst(text: text)
         },
         RouteLineEntry(call: "routeToSecond(item:)") { (coordinator: CallCoordinator, item: CallItem) in
             coordinator.routeToSecond(item: item)
         },
         RouteLineEntry(call: "routeToThird(args:)") { (coordinator: CallCoordinator, args: CallThirdArgs) in
             coordinator.routeToThird(args: args)
         },
         RouteLineEntry(call: "routeToOuter(text:)") { (coordinator: CallCoordinator, text: String) in
             coordinator.routeToOuter(text: text)
         },
         RouteLineEntry(call: "routeToFlow(name:)") { (coordinator: CallCoordinator, name: String) in
             coordinator.routeToFlow(name: name)
             if coordinator.replayOpensChildEarly {
                 coordinator.flowChild?.route(to: \.leaf, "early")
             }
         }]
    }

    func makeRoot() -> some View { Text("root") }
    func makeKeyPathScreen(_ input: String) -> some View { opened.append("kp:\(input)"); return Text(input) }

    func routeToFirst(text: String) {
        captureRouteCall("routeToFirst(text:)", text) {
            opened.append("first:\(text)")
            route(.push, to: Text(text))
        }
    }

    func routeToSecond(item: CallItem) {
        captureRouteCall("routeToSecond(item:)", item) {
            opened.append("second:\(item.id):\(item.title)")
            route(.push, to: Text(item.title))
        }
    }

    func routeToThird(args: CallThirdArgs) {
        captureRouteCall("routeToThird(args:)", args) {
            opened.append("third:\(args.count):\(args.flag)")
            route(.push, to: Text("third"))
        }
    }

    func routeToOuter(text: String) {
        captureRouteCall("routeToOuter(text:)", text) {
            routeToFirst(text: text)
        }
    }

    func routeToFlow(name: String) {
        captureRouteCall("routeToFlow(name:)", name) {
            opened.append("flow:\(name)")
            flowChild = route(.push, to: CallChildCoordinator())
        }
    }

    func routeToNothing(text: String) {
        captureRouteCall("routeToNothing(text:)", text) {}
    }

    func routeToTwo(text: String) {
        captureRouteCall("routeToTwo(text:)", text) {
            route(.push, to: Text(text))
            route(.push, to: Text(text))
        }
    }
}

@MainActor
private final class StableCallCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<StableCallCoordinator>(initial: \.root)
    @Root var root = makeRoot
    let renamed: Bool
    var opened: [String] = []

    init(renamed: Bool) { self.renamed = renamed }

    var routeLineEntries: [RouteLineEntry] {
        let call = renamed ? "routeAfterRename(text:)" : "routeBeforeRename(text:)"
        return [RouteLineEntry(call: call, name: "app.first") { (coordinator: StableCallCoordinator, text: String) in
            if coordinator.renamed {
                coordinator.routeAfterRename(text: text)
            } else {
                coordinator.routeBeforeRename(text: text)
            }
        }]
    }

    func makeRoot() -> some View { Text("root") }
    func routeBeforeRename(text: String) {
        captureRouteCall("routeBeforeRename(text:)", text, name: "app.first") {
            opened.append("before:\(text)")
            route(.push, to: Text(text))
        }
    }
    func routeAfterRename(text: String) {
        captureRouteCall("routeAfterRename(text:)", text, name: "app.first") {
            opened.append("renamed:\(text)")
            route(.push, to: Text(text))
        }
    }
}

@MainActor
private final class CallChildCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<CallChildCoordinator>(initial: \.root)
    @Root var root = makeRoot
    @Route(.push) var leaf = makeLeaf
    var received: [String] = []
    var routeLineEntries: [RouteLineEntry] { [RouteLineEntry(\CallChildCoordinator.leaf)] }
    func makeRoot() -> some View { Text("child root") }
    func makeLeaf(_ input: String) -> some View { received.append(input); return Text(input) }
}

@MainActor
private final class PlainCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<PlainCoordinator>(initial: \.root)
    @Root var root = makeRoot
    func makeRoot() -> some View { Text("root") }
}
