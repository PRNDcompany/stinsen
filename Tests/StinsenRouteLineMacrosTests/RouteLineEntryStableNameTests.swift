#if canImport(StinsenRouteLineMacros)
import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest
@testable import StinsenRouteLineMacros

final class RouteLineEntryStableNameTests: XCTestCase {
    func testStableNameAppearsInBothTheCallMarkerAndEntry() {
        assertMacroExpansion(
            """
            final class C {
                @RouteLineEntry(name: "app.detail")
                func routeToDetail(id: Int) {
                    route(to: \\.detail, id)
                }
            }
            """,
            expandedSource: """
            final class C {
                func routeToDetail(id: Int) {
                    captureRouteCall("routeToDetail(id:)", id, name: "app.detail") {
                        route(to: \\.detail, id)
                    }
                }

                static var routeLineEntry_routeToDetail_id: Stinsen.RouteLineEntry {
                    Stinsen.RouteLineEntry(call: "routeToDetail(id:)", name: "app.detail") { (c: Self, a: Int) in
                        c.routeToDetail(id: a)
                    }
                }
            }
            """,
            macros: ["RouteLineEntry": RouteLineEntryMacro.self]
        )
    }
}
#endif
