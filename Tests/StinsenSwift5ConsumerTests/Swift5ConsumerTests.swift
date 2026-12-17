import SwiftUI
import UIKit
import XCTest
import Stinsen

// Compile-only evidence. A package that still builds in Swift 5 language mode calls Stinsen's
// public API from code that is not on the main actor. Each `_compileOnly_` function below is
// nonisolated (no `@MainActor`), and calls one public member of a type that the Q2 T3 list
// marks `@preconcurrency @MainActor`. It is a compile error if that member is a plain
// `@MainActor` member. Nothing here runs. Only the public API is used (no `@testable`).

@MainActor
private final class ConsumerNavigation: NavigationCoordinatable {
    let stack = CoordinatorStack<ConsumerNavigation>(initial: \.main)
    @Root var main = makeMain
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

private func _compileOnly_revoltRootAnimation(_ coordinator: ConsumerRevoltRoot) {
    coordinator.root(\.other, animation: .easeInOut)
}

private func _compileOnly_revoltTabFocusFirst(_ tabs: ConsumerTabs) {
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
private func _compileOnly_routeLineRestoration(_ tabs: ConsumerTabs) {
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

final class Swift5ConsumerTests: XCTestCase {
    func testCompiles() {
        XCTAssertTrue(true)
    }
}
