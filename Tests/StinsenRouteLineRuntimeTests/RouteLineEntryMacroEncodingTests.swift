import SwiftUI
import UIKit
import XCTest
@testable import Stinsen
import StinsenRouteLine

/// Pins what `@RouteLineEntry` saves: the JSON text the core encoder writes for each argument shape,
/// and the saved identifier. A default `JSONEncoder` does not fix key order, so a case with two
/// or more keys is compared after sorting the keys of the real bytes; a case with at most one key
/// is compared as the exact text.
@MainActor
final class RouteLineEntryMacroEncodingTests: XCTestCase {
    func testNoArgumentsSavesEmptyObject() {
        let step = savedStep { $0.routeToNone() }
        XCTAssertEqual(step.identifier, "routeToNone()")
        XCTAssertEqual(text(step), "{}")
    }

    func testOneArgumentSavesTheBareValue() {
        let step = savedStep { $0.routeToOne(text: "hello") }
        XCTAssertEqual(step.identifier, "routeToOne(text:)")
        XCTAssertEqual(text(step), "\"hello\"")
    }

    func testOneOptionalNilSavesNull() {
        let step = savedStep { $0.routeToMaybe(id: nil) }
        XCTAssertEqual(step.identifier, "routeToMaybe(id:)")
        XCTAssertEqual(text(step), "null")
    }

    func testOneOptionalValueSavesTheBareValue() {
        let step = savedStep { $0.routeToMaybe(id: 7) }
        XCTAssertEqual(text(step), "7")
    }

    func testTwoArgumentsSaveObjectKeyedByLabels() {
        let step = savedStep { $0.routeToTwo(a: 1, b: "x") }
        XCTAssertEqual(step.identifier, "routeToTwo(a:b:)")
        assertObject(step, "{\"a\":1,\"b\":\"x\"}")
    }

    func testUnderscoreLabelUsesTheInnerNameAsKey() {
        let step = savedStep { $0.routeToLeftRight(1, with: 2) }
        XCTAssertEqual(step.identifier, "routeToLeftRight(_:with:)")
        assertObject(step, "{\"left\":1,\"with\":2}")
    }

    func testReservedWordLabelsAreKeys() {
        let step = savedStep { $0.routeToPick(in: [1, 2], for: "n") }
        XCTAssertEqual(step.identifier, "routeToPick(in:for:)")
        assertObject(step, "{\"for\":\"n\",\"in\":[1,2]}")
    }

    // MARK: - Helpers

    private func savedStep(_ open: (MacroCoordinator) -> Void) -> RouteLineStep {
        let coordinator = MacroCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        open(coordinator)
        awaitHostIdle(of: [coordinator.host], "the screen has been pushed and the push is over", until: {
            fixture.navigation.viewControllers.count == 2 &&
                fixture.navigation.transitionCoordinator == nil &&
                fixture.navigation.topViewController?.viewIfLoaded?.window != nil
        }, timeout: 3, failsOnTimeout: false)
        let steps = coordinator.captureRouteLineSnapshot().steps
        XCTAssertEqual(steps.count, 1)
        return steps[0]
    }

    private func text(_ step: RouteLineStep) -> String {
        String(decoding: step.input, as: UTF8.self)
    }

    /// The real bytes must be this object: no extra whitespace, and the same pairs once sorted.
    private func assertObject(_ step: RouteLineStep, _ expectedSorted: String) {
        guard let object = try? JSONSerialization.jsonObject(with: step.input),
              let sorted = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return XCTFail("saved input is not JSON: \(text(step))")
        }
        XCTAssertEqual(String(decoding: sorted, as: UTF8.self), expectedSorted)
        XCTAssertEqual(step.input.count, sorted.count)
    }
}

@MainActor
private final class MacroCoordinator: RouteLineProviding {
    let stack = CoordinatorStack<MacroCoordinator>(initial: \.root)
    @Root var root = makeRoot

    var routeLineEntries: [RouteLineEntry] {
        [Self.routeLineEntry_routeToNone,
         Self.routeLineEntry_routeToOne_text,
         Self.routeLineEntry_routeToMaybe_id,
         Self.routeLineEntry_routeToTwo_a_b,
         Self.routeLineEntry_routeToLeftRight___with,
         Self.routeLineEntry_routeToPick_in_for]
    }

    func makeRoot() -> some View { Text("root") }

    @RouteLineEntry
    func routeToNone() { route(.push, to: Text("none")) }

    @RouteLineEntry
    func routeToOne(text: String) { route(.push, to: Text(text)) }

    @RouteLineEntry
    func routeToMaybe(id: Int?) { route(.push, to: Text("maybe")) }

    @RouteLineEntry
    func routeToTwo(a: Int, b: String) { route(.push, to: Text(b)) }

    @RouteLineEntry
    func routeToLeftRight(_ left: Int, with right: Int) { route(.push, to: Text("\(left)\(right)")) }

    @RouteLineEntry
    func routeToPick(in list: [Int], for name: String) { route(.push, to: Text(name)) }
}
