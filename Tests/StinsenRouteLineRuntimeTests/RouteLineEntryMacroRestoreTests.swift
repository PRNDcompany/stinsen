import SwiftUI
import UIKit
import XCTest
@testable import Stinsen
import StinsenRouteLine

/// Saves and restores real screens opened through `@RouteLineEntry` functions: three coordinators
/// (parent, child, grandchild) with zero, one, and two arguments, a snapshot whose middle step
/// cannot be decoded, and the hand-written form for a function in a protocol extension.
@MainActor
final class RouteLineEntryMacroRestoreTests: XCTestCase {
    private let parentStep = "routeToChild(name:)"
    private let childStep = "routeToGrand(id:tag:)"
    private let grandStep = "routeToDetail()"

    // MARK: - Three coordinators

    func testSnapshotHasThreeNamedStepsWithArguments() async throws {
        let source = RestoreParent()
        let fixture = HostFixture(coordinator: source)
        try await openThree(source, fixture)

        let steps = source.captureRouteLineSnapshot().steps
        XCTAssertEqual(steps.map(\.identifier), [parentStep])
        let childSteps = try XCTUnwrap(steps.first?.children)
        XCTAssertEqual(childSteps.map(\.identifier), [childStep])
        let grandSteps = try XCTUnwrap(childSteps.first?.children)
        XCTAssertEqual(grandSteps.map(\.identifier), [grandStep])

        XCTAssertEqual(try JSONDecoder().decode(String.self, from: steps[0].input), "flow")
        XCTAssertEqual(try object(childSteps[0].input), ["id": 7, "tag": "x"] as NSDictionary)
        XCTAssertEqual(String(decoding: grandSteps[0].input, as: UTF8.self), "{}")
    }

    func testSnapshotRestoresSameThreeScreensInNewTree() async throws {
        let source = RestoreParent()
        let sourceFixture = HostFixture(coordinator: source)
        try await openThree(source, sourceFixture)
        let snapshot = source.captureRouteLineSnapshot()

        let restored = RestoreParent()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 3)
        XCTAssertTrue(count.completed)
        await awaitHostIdleAsync(of: [restored.host], "the restored screens are all up", until: {
            fixture.navigation.viewControllers.count == 4
        }, timeout: 10, failsOnTimeout: false)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 4)
        XCTAssertEqual(restored.opened, ["child:flow"])
        let child = try XCTUnwrap(restored.child)
        XCTAssertEqual(child.opened, ["grand:7:x"])
        let grand = try XCTUnwrap(child.grand)
        XCTAssertEqual(grand.opened, ["detail"])

        // A restored line is recorded again, so it can be restored once more.
        let again = restored.captureRouteLineSnapshot().steps
        XCTAssertEqual(again.map(\.identifier), [parentStep])
        XCTAssertEqual(again.first?.children.map(\.identifier), [childStep])
        XCTAssertEqual(again.first?.children.first?.children.map(\.identifier), [grandStep])
    }

    func testSnapshotSurvivesJSONRoundTrip() async throws {
        let source = RestoreParent()
        let sourceFixture = HostFixture(coordinator: source)
        try await openThree(source, sourceFixture)
        let data = try JSONEncoder().encode(source.captureRouteLineSnapshot())

        let restored = RestoreParent()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: data)
        XCTAssertEqual(count.opened, 3)
        XCTAssertTrue(count.completed)
        await awaitHostIdleAsync(of: [restored.host], "the restored screens are all up", until: {
            fixture.navigation.viewControllers.count == 4
        }, timeout: 10, failsOnTimeout: false)
        XCTAssertEqual(restored.child?.grand?.opened, ["detail"])
    }

    // MARK: - Undecodable step

    func testMiddleStepWithWrongInputTypeEndsLineAfterFirstStep() async throws {
        let source = RestoreParent()
        let sourceFixture = HostFixture(coordinator: source)
        try await openThree(source, sourceFixture)
        let data = try JSONEncoder().encode(source.captureRouteLineSnapshot())

        // The middle step expects an object with `id` and `tag`; give it a string.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var steps = try XCTUnwrap(json["steps"] as? [[String: Any]])
        var children = try XCTUnwrap(steps[0]["children"] as? [[String: Any]])
        XCTAssertEqual(children[0]["identifier"] as? String, childStep)
        children[0]["input"] = Data("\"not an object\"".utf8).base64EncodedString()
        steps[0]["children"] = children
        json["steps"] = steps
        let broken = try JSONSerialization.data(withJSONObject: json)

        let restored = RestoreParent()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: broken)
        XCTAssertEqual(count.opened, 1)
        XCTAssertFalse(count.completed)
        await awaitHostIdleAsync(of: [restored.host], "the restored screen is up", until: {
            fixture.navigation.viewControllers.count == 2
        }, timeout: 10, failsOnTimeout: false)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertEqual(restored.opened, ["child:flow"])
        XCTAssertEqual(restored.child?.opened, [])
        XCTAssertNil(restored.child?.grand)
    }

    // MARK: - Hand-written form for a protocol extension

    func testProtocolExtensionHandWrittenFormRecordsAndRestores() async throws {
        let source = ManualCoordinator()
        let sourceFixture = HostFixture(coordinator: source)
        source.routeToManual(id: 5, label: "five", flag: true)
        await settleAsync(sourceFixture, source, count: 2)

        let snapshot = source.captureRouteLineSnapshot()
        let manualStep = "routeToManual(id:label:flag:)"
        XCTAssertEqual(snapshot.steps.map(\.identifier), [manualStep])
        XCTAssertEqual(try object(try XCTUnwrap(snapshot.steps.first).input),
                       ["id": 5, "label": "five", "flag": true] as NSDictionary)

        let restored = ManualCoordinator()
        let fixture = HostFixture(coordinator: restored)
        let count = await restored.restoreRouteLineSnapshot(from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(count.opened, 1)
        XCTAssertTrue(count.completed)
        XCTAssertEqual(fixture.navigation.viewControllers.count, 2)
        XCTAssertEqual(restored.opened, ["manual:5:five:true"])
    }

    // MARK: - Helpers

    private func openThree(_ parent: RestoreParent, _ fixture: HostFixture) async throws {
        parent.routeToChild(name: "flow")
        await settleAsync(fixture, parent, count: 2)
        let child = try XCTUnwrap(parent.child)
        child.routeToGrand(id: 7, tag: "x")
        await settleAsync(fixture, child, count: 3)
        let grand = try XCTUnwrap(child.grand)
        grand.routeToDetail()
        await settleAsync(fixture, grand, count: 4)
    }

    private func object(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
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
}

@MainActor
private final class RestoreParent: RouteLineProviding {
    let stack = CoordinatorStack<RestoreParent>(initial: \.root)
    @Root var root = makeRoot
    var opened: [String] = []
    var child: RestoreChild?

    var routeLineEntries: [RouteLineEntry] { [Self.routeLineEntry_routeToChild_name] }

    func makeRoot() -> some View { Text("parent root") }

    @RouteLineEntry
    func routeToChild(name: String) {
        opened.append("child:\(name)")
        child = route(.push, to: RestoreChild())
    }
}

@MainActor
private final class RestoreChild: RouteLineProviding {
    let stack = CoordinatorStack<RestoreChild>(initial: \.root)
    @Root var root = makeRoot
    var opened: [String] = []
    var grand: RestoreGrand?

    var routeLineEntries: [RouteLineEntry] { [Self.routeLineEntry_routeToGrand_id_tag] }

    func makeRoot() -> some View { Text("child root") }

    @RouteLineEntry
    func routeToGrand(id: Int, tag: String) {
        opened.append("grand:\(id):\(tag)")
        grand = route(.push, to: RestoreGrand())
    }
}

@MainActor
private final class RestoreGrand: RouteLineProviding {
    let stack = CoordinatorStack<RestoreGrand>(initial: \.root)
    @Root var root = makeRoot
    var opened: [String] = []

    var routeLineEntries: [RouteLineEntry] { [Self.routeLineEntry_routeToDetail] }

    func makeRoot() -> some View { Text("grand root") }

    @RouteLineEntry
    func routeToDetail() {
        opened.append("detail")
        route(.push, to: Text("detail"))
    }
}

// The form for a protocol extension function with two or more arguments: a top-level Codable
// bundle, `captureRouteCall` written by hand, and one static entry that each coordinator lists.
private struct ManualArgs: Codable {
    let id: Int
    let label: String
    let flag: Bool
}

@MainActor
private protocol ManualRoutable: NavigationCoordinatable {
    var opened: [String] { get set }
}

extension ManualRoutable {
    func routeToManual(id: Int, label: String, flag: Bool) {
        captureRouteCall("routeToManual(id:label:flag:)", ManualArgs(id: id, label: label, flag: flag)) {
            opened.append("manual:\(id):\(label):\(flag)")
            route(.push, to: Text(label))
        }
    }

    static var routeLineEntry_routeToManual: RouteLineEntry {
        RouteLineEntry(call: "routeToManual(id:label:flag:)") { (c: Self, a: ManualArgs) in
            c.routeToManual(id: a.id, label: a.label, flag: a.flag)
        }
    }
}

@MainActor
private final class ManualCoordinator: RouteLineProviding, ManualRoutable {
    let stack = CoordinatorStack<ManualCoordinator>(initial: \.root)
    @Root var root = makeRoot
    var opened: [String] = []

    var routeLineEntries: [RouteLineEntry] { [Self.routeLineEntry_routeToManual] }

    func makeRoot() -> some View { Text("manual root") }
}
