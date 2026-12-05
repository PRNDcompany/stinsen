#if canImport(StinsenRouteLineMacros)
import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest
@testable import StinsenRouteLineMacros

final class RouteLineEntryMacroTests: XCTestCase {
    private let macros: [String: Macro.Type] = ["RouteLineEntry": RouteLineEntryMacro.self]

    // MARK: - Arguments

    func testNoArguments() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToHome() {
                    route(to: \\.home)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToHome() {
                    captureRouteCall("routeToHome()", Stinsen.RouteLineNoArgs()) {
                        route(to: \\.home)
                    }
                }

                static var routeLineEntry_routeToHome: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToHome()") { (c: Self, a: Stinsen.RouteLineNoArgs) in
                        c.routeToHome()
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testOneArgumentIsSavedAsItsValue() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToFirst(text: String) {
                    route(to: \\.first, text)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToFirst(text: String) {
                    captureRouteCall("routeToFirst(text:)", text) {
                        route(to: \\.first, text)
                    }
                }

                static var routeLineEntry_routeToFirst_text: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToFirst(text:)") { (c: Self, a: String) in
                        c.routeToFirst(text: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testThreeArgumentsMakeAnArgumentStruct() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToCarDetail(carHashId: String, referrer: Referrer, visitSpec: VisitSpec) {
                    route(to: \\.carDetail, carHashId)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToCarDetail(carHashId: String, referrer: Referrer, visitSpec: VisitSpec) {
                    captureRouteCall("routeToCarDetail(carHashId:referrer:visitSpec:)", RouteLineArgs_routeToCarDetail_carHashId_referrer_visitSpec(carHashId: carHashId, referrer: referrer, visitSpec: visitSpec)) {
                        route(to: \\.carDetail, carHashId)
                    }
                }

                struct RouteLineArgs_routeToCarDetail_carHashId_referrer_visitSpec: Codable {
                    let carHashId: String
                    let referrer: Referrer
                    let visitSpec: VisitSpec
                }

                static var routeLineEntry_routeToCarDetail_carHashId_referrer_visitSpec: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToCarDetail(carHashId:referrer:visitSpec:)") { (c: Self, a: RouteLineArgs_routeToCarDetail_carHashId_referrer_visitSpec) in
                        c.routeToCarDetail(carHashId: a.carHashId, referrer: a.referrer, visitSpec: a.visitSpec)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testOptionalArgumentTypeIsKept() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToPair(first: Int?, second: [String]?) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToPair(first: Int?, second: [String]?) {
                    captureRouteCall("routeToPair(first:second:)", RouteLineArgs_routeToPair_first_second(first: first, second: second)) {
                        open()
                    }
                }

                struct RouteLineArgs_routeToPair_first_second: Codable {
                    let first: Int?
                    let second: [String]?
                }

                static var routeLineEntry_routeToPair_first_second: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToPair(first:second:)") { (c: Self, a: RouteLineArgs_routeToPair_first_second) in
                        c.routeToPair(first: a.first, second: a.second)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testOneOptionalArgumentIsSavedAsItsOptionalValue() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToMaybe(id: Int?) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToMaybe(id: Int?) {
                    captureRouteCall("routeToMaybe(id:)", id) {
                        open()
                    }
                }

                static var routeLineEntry_routeToMaybe_id: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToMaybe(id:)") { (c: Self, a: Int?) in
                        c.routeToMaybe(id: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    // MARK: - Labels

    func testUnderscoreLabelKeepsUnderscoreInNamesAndDropsItInTheCall() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToItem(_ item: Item) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToItem(_ item: Item) {
                    captureRouteCall("routeToItem(_:)", item) {
                        open()
                    }
                }

                static var routeLineEntry_routeToItem__: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToItem(_:)") { (c: Self, a: Item) in
                        c.routeToItem(a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testUnderscoreLabelFieldTakesTheInnerName() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToPair(_ left: Int, with right: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToPair(_ left: Int, with right: Int) {
                    captureRouteCall("routeToPair(_:with:)", RouteLineArgs_routeToPair___with(left: left, with: right)) {
                        open()
                    }
                }

                struct RouteLineArgs_routeToPair___with: Codable {
                    let left: Int
                    let with: Int
                }

                static var routeLineEntry_routeToPair___with: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToPair(_:with:)") { (c: Self, a: RouteLineArgs_routeToPair___with) in
                        c.routeToPair(a.left, with: a.with)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testOuterLabelIsTheFieldAndInnerNameIsTheValue() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToRange(from start: Int, to end: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToRange(from start: Int, to end: Int) {
                    captureRouteCall("routeToRange(from:to:)", RouteLineArgs_routeToRange_from_to(from: start, to: end)) {
                        open()
                    }
                }

                struct RouteLineArgs_routeToRange_from_to: Codable {
                    let from: Int
                    let to: Int
                }

                static var routeLineEntry_routeToRange_from_to: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToRange(from:to:)") { (c: Self, a: RouteLineArgs_routeToRange_from_to) in
                        c.routeToRange(from: a.from, to: a.to)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testKeywordLabelFieldIsBackticked() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToPick(in list: [Int], default value: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToPick(in list: [Int], default value: Int) {
                    captureRouteCall("routeToPick(in:default:)", RouteLineArgs_routeToPick_in_default(`in`: list, `default`: value)) {
                        open()
                    }
                }

                struct RouteLineArgs_routeToPick_in_default: Codable {
                    let `in`: [Int]
                    let `default`: Int
                }

                static var routeLineEntry_routeToPick_in_default: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToPick(in:default:)") { (c: Self, a: RouteLineArgs_routeToPick_in_default) in
                        c.routeToPick(in: a.`in`, default: a.`default`)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    // MARK: - Return value and throws

    func testReturnValueIsReturned() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToChild(id: Int) -> Child {
                    route(to: \\.child, id)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToChild(id: Int) -> Child {
                    return captureRouteCall("routeToChild(id:)", id) {
                        route(to: \\.child, id)
                    }
                }

                static var routeLineEntry_routeToChild_id: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToChild(id:)") { (c: Self, a: Int) in
                        _ = c.routeToChild(id: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testThrowingBodyGetsTryAndReplayDiscardsErrors() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToLoaded(id: Int) throws {
                    try load(id)
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToLoaded(id: Int) throws {
                    try captureRouteCall("routeToLoaded(id:)", id) {
                        try load(id)
                        open()
                    }
                }

                static var routeLineEntry_routeToLoaded_id: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToLoaded(id:)") { (c: Self, a: Int) in
                        _ = try? c.routeToLoaded(id: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testThrowingFunctionWithReturnValue() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToLoaded(id: Int) throws -> Child {
                    guard id > 0 else { throw Failure() }
                    return route(to: \\.child, id)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToLoaded(id: Int) throws -> Child {
                    return try captureRouteCall("routeToLoaded(id:)", id) {
                        guard id > 0 else {
                            throw Failure()
                        }
                        return route(to: \\.child, id)
                    }
                }

                static var routeLineEntry_routeToLoaded_id: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToLoaded(id:)") { (c: Self, a: Int) in
                        _ = try? c.routeToLoaded(id: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testThrowingFunctionWhoseBodyCannotThrowGetsNoTry() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToQuiet() throws {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToQuiet() throws {
                    captureRouteCall("routeToQuiet()", Stinsen.RouteLineNoArgs()) {
                        open()
                    }
                }

                static var routeLineEntry_routeToQuiet: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToQuiet()") { (c: Self, a: Stinsen.RouteLineNoArgs) in
                        _ = try? c.routeToQuiet()
                    }
                }
            }
            """,
            macros: macros
        )
    }

    // MARK: - Overloads and access

    func testOverloadsWithDifferentLabelsGetDifferentTails() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToB(text: String) {
                    open()
                }

                @RouteLineEntry
                func routeToB(item: Item) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToB(text: String) {
                    captureRouteCall("routeToB(text:)", text) {
                        open()
                    }
                }

                static var routeLineEntry_routeToB_text: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToB(text:)") { (c: Self, a: String) in
                        c.routeToB(text: a)
                    }
                }
                func routeToB(item: Item) {
                    captureRouteCall("routeToB(item:)", item) {
                        open()
                    }
                }

                static var routeLineEntry_routeToB_item: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToB(item:)") { (c: Self, a: Item) in
                        c.routeToB(item: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testPublicFunctionMakesPublicPeers() {
        assertMacroExpansion(
            """
            public final class C {
                @RouteLineEntry
                public func routeToPair(left: Int, right: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            public final class C {
                public func routeToPair(left: Int, right: Int) {
                    captureRouteCall("routeToPair(left:right:)", RouteLineArgs_routeToPair_left_right(left: left, right: right)) {
                        open()
                    }
                }

                public struct RouteLineArgs_routeToPair_left_right: Codable {
                    public let left: Int
                    public let right: Int
                }

                public static var routeLineEntry_routeToPair_left_right: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToPair(left:right:)") { (c: Self, a: RouteLineArgs_routeToPair_left_right) in
                        c.routeToPair(left: a.left, right: a.right)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testProtocolExtensionAcceptsZeroAndOneArgument() {
        assertMacroExpansion(
            """
            extension Routable where Self: NavigationCoordinatable {
                @RouteLineEntry
                func routeToDetail(id: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            extension Routable where Self: NavigationCoordinatable {
                func routeToDetail(id: Int) {
                    captureRouteCall("routeToDetail(id:)", id) {
                        open()
                    }
                }

                static var routeLineEntry_routeToDetail_id: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToDetail(id:)") { (c: Self, a: Int) in
                        c.routeToDetail(id: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    // MARK: - Diagnostics

    func testBacktickedFunctionNameMatchesFunctionTextAndMakesValidPeerName() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func `default`() {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func `default`() {
                    captureRouteCall("default()", Stinsen.RouteLineNoArgs()) {
                        open()
                    }
                }

                static var routeLineEntry_default: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "default()") { (c: Self, a: Stinsen.RouteLineNoArgs) in
                        c.`default`()
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testBacktickedFunctionNameWithLabelsKeepsLabelsInCallName() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func `in`(x: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func `in`(x: Int) {
                    captureRouteCall("in(x:)", x) {
                        open()
                    }
                }

                static var routeLineEntry_in_x: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "in(x:)") { (c: Self, a: Int) in
                        c.`in`(x: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testBacktickedSingleNameParameterKeepsBackticksInGeneratedCode() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func go(`default`: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func go(`default`: Int) {
                    captureRouteCall("go(default:)", `default`) {
                        open()
                    }
                }

                static var routeLineEntry_go_default: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "go(default:)") { (c: Self, a: Int) in
                        c.go(default: a)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testBacktickedParametersInTwoParameterFunctionKeepBackticksInGeneratedCode() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func go(`default`: Int, `in` y: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func go(`default`: Int, `in` y: Int) {
                    captureRouteCall("go(default:in:)", RouteLineArgs_go_default_in(`default`: `default`, `in`: y)) {
                        open()
                    }
                }

                struct RouteLineArgs_go_default_in: Codable {
                    let `default`: Int
                    let `in`: Int
                }

                static var routeLineEntry_go_default_in: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "go(default:in:)") { (c: Self, a: RouteLineArgs_go_default_in) in
                        c.go(default: a.`default`, in: a.`in`)
                    }
                }
            }
            """,
            macros: macros
        )
    }

    func testTypedThrowsIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToTyped(id: Int) throws(Oops) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToTyped(id: Int) throws(Oops) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot be applied to a function with typed throws: captureRouteCall rethrows any Error", line: 3, column: 32)
            ],
            macros: macros
        )
    }

    func testAsyncFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToLater(id: Int) async {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToLater(id: Int) async {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot wrap an async function: captureRouteCall takes a synchronous body", line: 3, column: 32)
            ],
            macros: macros
        )
    }

    func testInoutParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToCount(count: inout Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToCount(count: inout Int) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot save the inout parameter 'count'", line: 3, column: 23)
            ],
            macros: macros
        )
    }

    func testVariadicParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToMany(ids: Int...) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToMany(ids: Int...) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot save the variadic parameter 'ids': take an array instead", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testFunctionTypeParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToDone(onDone: @escaping () -> Void) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToDone(onDone: @escaping () -> Void) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot save the parameter 'onDone': a function type is not Codable", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testOptionalFunctionTypeParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToDone(onDone: (() -> Void)?) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToDone(onDone: (() -> Void)?) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot save the parameter 'onDone': a function type is not Codable", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testGenericFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToAny<T: Codable>(value: T) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToAny<T: Codable>(value: T) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot be applied to a generic function: the replay entry cannot name its argument types", line: 3, column: 20)
            ],
            macros: macros
        )
    }

    func testStaticFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                static func routeToHome() {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                static func routeToHome() {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot be applied to a static or class function: captureRouteCall is an instance method", line: 3, column: 5)
            ],
            macros: macros
        )
    }

    func testOpaqueParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                func routeToShow(view: some View) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToShow(view: some View) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry cannot save the parameter 'view': an opaque 'some' type has no name the replay entry can use", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testNonFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry
                var screen = 1
            }
            """,
            expandedSource: """
            final class C {
                var screen = 1
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@RouteLineEntry can only be applied to a function", line: 2, column: 5)
            ],
            macros: macros
        )
    }

    func testProtocolExtensionRejectsTwoOrMoreArguments() {
        assertMacroExpansion(
            """
            extension Routable where Self: NavigationCoordinatable {
                @RouteLineEntry
                func routeToDetail(id: Int, referrer: String) {
                    open()
                }
            }
            """,
            expandedSource: """
            extension Routable where Self: NavigationCoordinatable {
                func routeToDetail(id: Int, referrer: String) {
                    open()
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@RouteLineEntry cannot generate an argument struct inside a protocol extension: write captureRouteCall and a static RouteLineEntry by hand with a top-level Codable struct",
                    line: 3, column: 10)
            ],
            macros: macros
        )
    }
}
#endif
