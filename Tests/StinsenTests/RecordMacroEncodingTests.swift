import SwiftUI
import UIKit
import XCTest
@testable import Stinsen
import StinsenRecord

/// Pins what `@Record` saves: the JSON text the core encoder writes for each argument shape,
/// and the saved identifier. A default `JSONEncoder` does not fix key order, so a case with two
/// or more keys is compared after sorting the keys of the real bytes; a case with at most one key
/// is compared as the exact text.
@MainActor
final class RecordMacroEncodingTests: XCTestCase {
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

    private func savedStep(_ open: (MacroCoordinator) -> Void) -> RecordSnapshot.Step {
        let coordinator = MacroCoordinator()
        let fixture = HostFixture(coordinator: coordinator)
        open(coordinator)
        fixture.settle(until: { fixture.navigation.viewControllers.count == 2 &&
            !coordinator.host.hasActiveTransition &&
            fixture.navigation.transitionCoordinator == nil &&
            fixture.navigation.topViewController?.viewIfLoaded?.window != nil })
        let steps = coordinator.recordSnapshot().steps
        XCTAssertEqual(steps.count, 1)
        return steps[0]
    }

    private func text(_ step: RecordSnapshot.Step) -> String {
        String(decoding: step.input, as: UTF8.self)
    }

    /// The real bytes must be this object: no extra whitespace, and the same pairs once sorted.
    private func assertObject(_ step: RecordSnapshot.Step, _ expectedSorted: String) {
        guard let object = try? JSONSerialization.jsonObject(with: step.input),
              let sorted = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return XCTFail("saved input is not JSON: \(text(step))")
        }
        XCTAssertEqual(String(decoding: sorted, as: UTF8.self), expectedSorted)
        XCTAssertEqual(step.input.count, sorted.count)
    }
}

@MainActor
private final class MacroCoordinator: RecordRouteProviding {
    let stack = CoordinatorStack<MacroCoordinator>(initial: \.root)
    @Root var root = makeRoot

    var recordRoutes: [RecordRoute] {
        [Self.recordRoute_routeToNone,
         Self.recordRoute_routeToOne_text,
         Self.recordRoute_routeToMaybe_id,
         Self.recordRoute_routeToTwo_a_b,
         Self.recordRoute_routeToLeftRight___with,
         Self.recordRoute_routeToPick_in_for]
    }

    func makeRoot() -> some View { Text("root") }

    @Record
    func routeToNone() { route(.push, to: Text("none")) }

    @Record
    func routeToOne(text: String) { route(.push, to: Text(text)) }

    @Record
    func routeToMaybe(id: Int?) { route(.push, to: Text("maybe")) }

    @Record
    func routeToTwo(a: Int, b: String) { route(.push, to: Text(b)) }

    @Record
    func routeToLeftRight(_ left: Int, with right: Int) { route(.push, to: Text("\(left)\(right)")) }

    @Record
    func routeToPick(in list: [Int], for name: String) { route(.push, to: Text(name)) }
}
