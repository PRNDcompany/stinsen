import SwiftUI
import UIKit
import XCTest
import Stinsen

// Swift 6 language mode twin of StinsenSwift5ConsumerTests: the same declarations and the same
// `_compileOnly_` calls, built with `.swiftLanguageMode(.v6)` (see Package.swift). It exists to
// check what README says about an app in the Swift 6 language mode: coordinators declared as
// the README shows compile, and calls made from the main actor compile.
//
// Expected result of building this target:
//   * it BUILDS (an error here breaks the whole SPM run, so only calls expected to compile are
//     here);
//   * the plain `_compileOnly_` functions are nonisolated and give WARNINGS ("call to main
//     actor-isolated ... in a synchronous nonisolated context");
//   * functions that form route key paths, or pass non-Sendable values across the main actor
//     (route(to:_:)/popLast() on a generic coordinator, captureTabbedRouteLineSnapshot()), are
//     @MainActor, as an app's would be: in a nonisolated function those are ERRORS in the Swift 6
//     mode, as the compiler reported in Xcode 26.6. Those error cases are not compiled here.
// Nothing here runs. Only the public API is used (no `@testable`).

@MainActor
private final class ConsumerNavigation: NavigationCoordinatable {
    let stack = CoordinatorStack<ConsumerNavigation>(initial: \.main)
    @Root var main = makeMain
    func makeMain() -> some View { EmptyView() }
}

// The same declaration without @MainActor (the 2.x shape) must also compile in the Swift 6 mode.
private final class ConsumerNavigationNoMainActor: NavigationCoordinatable {
    let stack = CoordinatorStack<ConsumerNavigationNoMainActor>(initial: \.main)
    @Root var main = makeMain
    func makeMain() -> some View { EmptyView() }
}

// Conformance declared in an extension. The class must be @MainActor itself: an extension
// conformance does not make the class main-actor isolated, and without it the `stack` default
// value is "main actor-isolated default value in a nonisolated context" (Xcode 26.6). Stored
// properties stay in the class body; extensions cannot hold them.
@MainActor
private final class ConsumerNavigationByExtension {
    let stack = CoordinatorStack<ConsumerNavigationByExtension>(initial: \.main)
    @Root var main = makeMain
}

extension ConsumerNavigationByExtension: NavigationCoordinatable {
    func makeMain() -> some View { EmptyView() }
}

@MainActor
private final class ConsumerTabs: TabCoordinatable {
    let child = TabChild(startingItems: [\ConsumerTabs.first])
    @Route(tabItem: makeTabItem, tabBarItem: makeTabBarItem) var first = makeFirst
    func makeFirst() -> some View { EmptyView() }
    func makeTabItem(isActive: Bool) -> some View { EmptyView() }
    func makeTabBarItem() -> UITabBarItem { UITabBarItem(title: "tab", image: nil, tag: 0) }
}

// The shape Revolt uses: a coordinator whose stack names its `@Root` without spelling the type
// parameter, a root switch with an animation, and a tab focused with `try?`.
@MainActor
private final class ConsumerRevoltRoot: NavigationCoordinatable {
    let stack = CoordinatorStack(initial: \ConsumerRevoltRoot.root)
    @Root var root = makeRoot
    @Root var other = makeOther
    func makeRoot() -> some View { EmptyView() }
    func makeOther() -> some View { EmptyView() }
}

@MainActor private func _compileOnly_revoltRootAnimation(_ coordinator: ConsumerRevoltRoot) {
    coordinator.root(\.other, animation: .easeInOut)
}

@MainActor private func _compileOnly_revoltTabFocusFirst(_ tabs: ConsumerTabs) {
    _ = try? tabs.focusFirst(\.first)
}

// ViewWrapperCoordinator (class)
private func _compileOnly_viewWrapper(_ navigation: ConsumerNavigation) {
    _ = ViewWrapperCoordinator<ConsumerNavigation, AnyView>(navigation, { $0 })
}

// TabChild (class)
private func _compileOnly_tabChild(_ child: TabChild) {
    _ = child.activeTab
}

// TabRouter (class), and its extension where T: TabCoordinatable
private func _compileOnly_tabRouter(_ router: TabRouter<ConsumerTabs>) {
    _ = router.coordinator
}

private func _compileOnly_tabRouterExtension(_ router: TabRouter<ConsumerTabs>) {
    router.selectTab(0)
}

// TabCoordinatable: the public extension that supplies `parent` and `dismissChild`.
// (The other extension of the protocol has internal members only, so nothing public to call.)
private func _compileOnly_tabCoordinatableExtension(_ tabs: ConsumerTabs) {
    _ = tabs.parent
    tabs.dismissChild(coordinator: tabs, action: nil)
}

// RouteLineRestoration: the extension of TabCoordinatable (a synchronous capture, not the async restore)
@MainActor private func _compileOnly_routeLineRestoration(_ tabs: ConsumerTabs) {
    _ = tabs.captureTabbedRouteLineSnapshot()
}

// CoordinatorStack (class)
private func _compileOnly_coordinatorStack(_ stack: CoordinatorStack<ConsumerNavigation>) {
    _ = stack.currentRouteKey
}

// NavigationRoot (class)
private func _compileOnly_navigationRoot(_ root: NavigationRoot) {
    _ = root.objectWillChange
}

// Screen (enum)
private func _compileOnly_screen(_ screen: Screen) {
    _ = screen.viewController()
    _ = Screen.view(AnyView(EmptyView()))
}

// RouteLineEntry (struct)
private func _compileOnly_routeLineEntry() {
    _ = RouteLineEntry(call: "route()", replay: { (_: ConsumerNavigation, _: RouteLineNoArgs) in })
}

// The two calls README names, in the generic shape that .local/p9c/swift6-isolation/Caller.swift
// type-checked in the Swift 6 mode (two warnings: route(to:_:) and popLast()).
@MainActor private func _compileOnly_routeAndPopLast<C: NavigationCoordinatable, Output: View>(
    _ coordinator: C,
    route: KeyPath<C, Stinsen.Transition<C, Presentation, Void, Output>>
) {
    coordinator.route(to: route, ())
    coordinator.popLast()
}

final class Swift6ConsumerTests: XCTestCase {
    func testCompiles() {
        XCTAssertTrue(true)
    }
}
