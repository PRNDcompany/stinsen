#if canImport(StinsenRecordMacros)
import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest
@testable import StinsenRecordMacros

final class RecordMacroTests: XCTestCase {
    private let macros: [String: Macro.Type] = ["Record": RecordMacro.self]

    // MARK: - Arguments

    func testNoArguments() {
        assertMacroExpansion(
            """
            final class C {
                @Record
                func routeToHome() {
                    route(to: \\.home)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToHome() {
                    recordCall("routeToHome()", RecordNoArgs()) {
                        route(to: \\.home)
                    }
                }

                static var recordRoute_routeToHome: RecordRoute {
                    RecordRoute(call: "routeToHome()") { (c: Self, a: RecordNoArgs) in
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
                @Record
                func routeToFirst(text: String) {
                    route(to: \\.first, text)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToFirst(text: String) {
                    recordCall("routeToFirst(text:)", text) {
                        route(to: \\.first, text)
                    }
                }

                static var recordRoute_routeToFirst_text: RecordRoute {
                    RecordRoute(call: "routeToFirst(text:)") { (c: Self, a: String) in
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
                @Record
                func routeToCarDetail(carHashId: String, referrer: Referrer, visitSpec: VisitSpec) {
                    route(to: \\.carDetail, carHashId)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToCarDetail(carHashId: String, referrer: Referrer, visitSpec: VisitSpec) {
                    recordCall("routeToCarDetail(carHashId:referrer:visitSpec:)", RecordArgs_routeToCarDetail_carHashId_referrer_visitSpec(carHashId: carHashId, referrer: referrer, visitSpec: visitSpec)) {
                        route(to: \\.carDetail, carHashId)
                    }
                }

                struct RecordArgs_routeToCarDetail_carHashId_referrer_visitSpec: Codable {
                    let carHashId: String
                    let referrer: Referrer
                    let visitSpec: VisitSpec
                }

                static var recordRoute_routeToCarDetail_carHashId_referrer_visitSpec: RecordRoute {
                    RecordRoute(call: "routeToCarDetail(carHashId:referrer:visitSpec:)") { (c: Self, a: RecordArgs_routeToCarDetail_carHashId_referrer_visitSpec) in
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
                @Record
                func routeToPair(first: Int?, second: [String]?) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToPair(first: Int?, second: [String]?) {
                    recordCall("routeToPair(first:second:)", RecordArgs_routeToPair_first_second(first: first, second: second)) {
                        open()
                    }
                }

                struct RecordArgs_routeToPair_first_second: Codable {
                    let first: Int?
                    let second: [String]?
                }

                static var recordRoute_routeToPair_first_second: RecordRoute {
                    RecordRoute(call: "routeToPair(first:second:)") { (c: Self, a: RecordArgs_routeToPair_first_second) in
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
                @Record
                func routeToMaybe(id: Int?) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToMaybe(id: Int?) {
                    recordCall("routeToMaybe(id:)", id) {
                        open()
                    }
                }

                static var recordRoute_routeToMaybe_id: RecordRoute {
                    RecordRoute(call: "routeToMaybe(id:)") { (c: Self, a: Int?) in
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
                @Record
                func routeToItem(_ item: Item) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToItem(_ item: Item) {
                    recordCall("routeToItem(_:)", item) {
                        open()
                    }
                }

                static var recordRoute_routeToItem__: RecordRoute {
                    RecordRoute(call: "routeToItem(_:)") { (c: Self, a: Item) in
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
                @Record
                func routeToPair(_ left: Int, with right: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToPair(_ left: Int, with right: Int) {
                    recordCall("routeToPair(_:with:)", RecordArgs_routeToPair___with(left: left, with: right)) {
                        open()
                    }
                }

                struct RecordArgs_routeToPair___with: Codable {
                    let left: Int
                    let with: Int
                }

                static var recordRoute_routeToPair___with: RecordRoute {
                    RecordRoute(call: "routeToPair(_:with:)") { (c: Self, a: RecordArgs_routeToPair___with) in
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
                @Record
                func routeToRange(from start: Int, to end: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToRange(from start: Int, to end: Int) {
                    recordCall("routeToRange(from:to:)", RecordArgs_routeToRange_from_to(from: start, to: end)) {
                        open()
                    }
                }

                struct RecordArgs_routeToRange_from_to: Codable {
                    let from: Int
                    let to: Int
                }

                static var recordRoute_routeToRange_from_to: RecordRoute {
                    RecordRoute(call: "routeToRange(from:to:)") { (c: Self, a: RecordArgs_routeToRange_from_to) in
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
                @Record
                func routeToPick(in list: [Int], default value: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToPick(in list: [Int], default value: Int) {
                    recordCall("routeToPick(in:default:)", RecordArgs_routeToPick_in_default(`in`: list, `default`: value)) {
                        open()
                    }
                }

                struct RecordArgs_routeToPick_in_default: Codable {
                    let `in`: [Int]
                    let `default`: Int
                }

                static var recordRoute_routeToPick_in_default: RecordRoute {
                    RecordRoute(call: "routeToPick(in:default:)") { (c: Self, a: RecordArgs_routeToPick_in_default) in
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
                @Record
                func routeToChild(id: Int) -> Child {
                    route(to: \\.child, id)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToChild(id: Int) -> Child {
                    return recordCall("routeToChild(id:)", id) {
                        route(to: \\.child, id)
                    }
                }

                static var recordRoute_routeToChild_id: RecordRoute {
                    RecordRoute(call: "routeToChild(id:)") { (c: Self, a: Int) in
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
                @Record
                func routeToLoaded(id: Int) throws {
                    try load(id)
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToLoaded(id: Int) throws {
                    try recordCall("routeToLoaded(id:)", id) {
                        try load(id)
                        open()
                    }
                }

                static var recordRoute_routeToLoaded_id: RecordRoute {
                    RecordRoute(call: "routeToLoaded(id:)") { (c: Self, a: Int) in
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
                @Record
                func routeToLoaded(id: Int) throws -> Child {
                    guard id > 0 else { throw Failure() }
                    return route(to: \\.child, id)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToLoaded(id: Int) throws -> Child {
                    return try recordCall("routeToLoaded(id:)", id) {
                        guard id > 0 else {
                            throw Failure()
                        }
                        return route(to: \\.child, id)
                    }
                }

                static var recordRoute_routeToLoaded_id: RecordRoute {
                    RecordRoute(call: "routeToLoaded(id:)") { (c: Self, a: Int) in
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
                @Record
                func routeToQuiet() throws {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToQuiet() throws {
                    recordCall("routeToQuiet()", RecordNoArgs()) {
                        open()
                    }
                }

                static var recordRoute_routeToQuiet: RecordRoute {
                    RecordRoute(call: "routeToQuiet()") { (c: Self, a: RecordNoArgs) in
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
                @Record
                func routeToB(text: String) {
                    open()
                }

                @Record
                func routeToB(item: Item) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToB(text: String) {
                    recordCall("routeToB(text:)", text) {
                        open()
                    }
                }

                static var recordRoute_routeToB_text: RecordRoute {
                    RecordRoute(call: "routeToB(text:)") { (c: Self, a: String) in
                        c.routeToB(text: a)
                    }
                }
                func routeToB(item: Item) {
                    recordCall("routeToB(item:)", item) {
                        open()
                    }
                }

                static var recordRoute_routeToB_item: RecordRoute {
                    RecordRoute(call: "routeToB(item:)") { (c: Self, a: Item) in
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
                @Record
                public func routeToPair(left: Int, right: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            public final class C {
                public func routeToPair(left: Int, right: Int) {
                    recordCall("routeToPair(left:right:)", RecordArgs_routeToPair_left_right(left: left, right: right)) {
                        open()
                    }
                }

                public struct RecordArgs_routeToPair_left_right: Codable {
                    public let left: Int
                    public let right: Int
                }

                public static var recordRoute_routeToPair_left_right: RecordRoute {
                    RecordRoute(call: "routeToPair(left:right:)") { (c: Self, a: RecordArgs_routeToPair_left_right) in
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
                @Record
                func routeToDetail(id: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            extension Routable where Self: NavigationCoordinatable {
                func routeToDetail(id: Int) {
                    recordCall("routeToDetail(id:)", id) {
                        open()
                    }
                }

                static var recordRoute_routeToDetail_id: RecordRoute {
                    RecordRoute(call: "routeToDetail(id:)") { (c: Self, a: Int) in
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
                @Record
                func `default`() {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func `default`() {
                    recordCall("default()", RecordNoArgs()) {
                        open()
                    }
                }

                static var recordRoute_default: RecordRoute {
                    RecordRoute(call: "default()") { (c: Self, a: RecordNoArgs) in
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
                @Record
                func `in`(x: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func `in`(x: Int) {
                    recordCall("in(x:)", x) {
                        open()
                    }
                }

                static var recordRoute_in_x: RecordRoute {
                    RecordRoute(call: "in(x:)") { (c: Self, a: Int) in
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
                @Record
                func go(`default`: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func go(`default`: Int) {
                    recordCall("go(default:)", `default`) {
                        open()
                    }
                }

                static var recordRoute_go_default: RecordRoute {
                    RecordRoute(call: "go(default:)") { (c: Self, a: Int) in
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
                @Record
                func go(`default`: Int, `in` y: Int) {
                    open()
                }
            }
            """,
            expandedSource: """
            final class C {
                func go(`default`: Int, `in` y: Int) {
                    recordCall("go(default:in:)", RecordArgs_go_default_in(`default`: `default`, `in`: y)) {
                        open()
                    }
                }

                struct RecordArgs_go_default_in: Codable {
                    let `default`: Int
                    let `in`: Int
                }

                static var recordRoute_go_default_in: RecordRoute {
                    RecordRoute(call: "go(default:in:)") { (c: Self, a: RecordArgs_go_default_in) in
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
                @Record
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
                DiagnosticSpec(message: "@Record cannot be applied to a function with typed throws: recordCall rethrows any Error", line: 3, column: 32)
            ],
            macros: macros
        )
    }

    func testAsyncFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot wrap an async function: recordCall takes a synchronous body", line: 3, column: 32)
            ],
            macros: macros
        )
    }

    func testInoutParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot save the inout parameter 'count'", line: 3, column: 23)
            ],
            macros: macros
        )
    }

    func testVariadicParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot save the variadic parameter 'ids': take an array instead", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testFunctionTypeParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot save the parameter 'onDone': a function type is not Codable", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testOptionalFunctionTypeParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot save the parameter 'onDone': a function type is not Codable", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testGenericFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot be applied to a generic function: the replay entry cannot name its argument types", line: 3, column: 20)
            ],
            macros: macros
        )
    }

    func testStaticFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot be applied to a static or class function: recordCall is an instance method", line: 3, column: 5)
            ],
            macros: macros
        )
    }

    func testOpaqueParameterIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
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
                DiagnosticSpec(message: "@Record cannot save the parameter 'view': an opaque 'some' type has no name the replay entry can use", line: 3, column: 22)
            ],
            macros: macros
        )
    }

    func testNonFunctionIsRejected() {
        assertMacroExpansion(
            """
            final class C {
                @Record
                var screen = 1
            }
            """,
            expandedSource: """
            final class C {
                var screen = 1
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@Record can only be applied to a function", line: 2, column: 5)
            ],
            macros: macros
        )
    }

    func testProtocolExtensionRejectsTwoOrMoreArguments() {
        assertMacroExpansion(
            """
            extension Routable where Self: NavigationCoordinatable {
                @Record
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
                    message: "@Record cannot generate an argument struct inside a protocol extension: write recordCall and a static RecordRoute by hand with a top-level Codable struct",
                    line: 3, column: 10)
            ],
            macros: macros
        )
    }
}
#endif
