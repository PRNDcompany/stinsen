//
//  ChildCoordinatorExposingTests.swift
//  StinsenTests
//
//  What `ChildCoordinatorExposing` means once the built-in coordinators have adopted it:
//  that a coordinator's children are listed, as the objects themselves, one level down,
//  and nothing else. These pin the meaning, not the teardown cascade built on top of it.
//

import XCTest
@testable import Stinsen
import SwiftUI

@MainActor
final class ChildCoordinatorExposingTests: XCTestCase {

    // MARK: - NavigationCoordinatable

    func testNavigationCoordinatorWithNoScreensHasNoChildren() {
        let coordinator = TestNavigationCoordinator()

        XCTAssertTrue(coordinator.childCoordinators.isEmpty)
    }

    func testNavigationCoordinatorListsRoutedCoordinatorsInOrderAndSkipsViews() {
        let coordinator = TestNavigationCoordinator()
        coordinator.setupRoot()

        // A declared route hands back an `AnyCoordinator` box, so compare against what is
        // inside it; the exposed child is the coordinator itself, never the box.
        let first = coordinator.route(to: \.childCoordinator)
        coordinator.route(to: \.detailView)
        let second = coordinator.route(to: \.childCoordinator)

        let children = coordinator.childCoordinators
        XCTAssertEqual(children.count, 2, "a screen that is a view has nothing underneath it to follow")
        XCTAssertTrue(children[0] === coordinatorInstance(first))
        XCTAssertTrue(children[1] === coordinatorInstance(second))
    }

    func testNavigationCoordinatorListsAnImperativelyRoutedCoordinator() {
        let coordinator = TestNavigationCoordinator()
        coordinator.setupRoot()

        // The imperative form stores the coordinator as given, with no box around it.
        let child = coordinator.route(.push, to: ExposingLeafCoordinator())

        let children = coordinator.childCoordinators
        XCTAssertEqual(children.count, 1)
        XCTAssertTrue(children[0] === child)
    }

    func testNavigationCoordinatorListsABoxedChildAsTheCoordinatorInsideTheBox() {
        let coordinator = TestNavigationCoordinator()
        coordinator.setupRoot()

        let box = coordinator.route(to: \.opaqueChild)

        let children = coordinator.childCoordinators
        XCTAssertEqual(children.count, 1)
        XCTAssertFalse(children[0] is AnyCoordinator, "a box is a different object from what it holds")
        XCTAssertTrue(children[0] === coordinatorInstance(box))
    }

    func testAskingForChildrenDoesNotBindTheHost() {
        let coordinator = TestNavigationCoordinator()

        _ = coordinator.childCoordinators

        XCTAssertNil(coordinator.stack.host.owner)
    }

    // MARK: - TabCoordinatable

    func testTabCoordinatorHasNoChildrenBeforeItsTabsAreSetUp() {
        let coordinator = MixedTabsCoordinator()

        XCTAssertTrue(coordinator.childCoordinators.isEmpty)
        XCTAssertNil(coordinator.child.allItems, "asking must not have built the tabs")
    }

    func testTabCoordinatorListsOnlyTheTabsThatAreCoordinatorsInTabOrder() {
        let coordinator = MixedTabsCoordinator()
        coordinator.setupAllTabs()

        let children = coordinator.childCoordinators
        XCTAssertEqual(children.count, 2, "the view tab has nothing underneath it to follow")
        XCTAssertTrue(children[0] === coordinator.leaves[0])
        XCTAssertTrue(children[1] === coordinator.leaves[1])
    }

    func testImperativeTabCoordinatorListsItsCoordinatorTabs() {
        let coordinator = ImperativeTabCoordinator()
        coordinator.addTab(Text("view"), tabItem: { _ in EmptyView() })
        let leaf = coordinator.addTab(ExposingLeafCoordinator(), tabItem: { _ in EmptyView() })

        let children = coordinator.childCoordinators
        XCTAssertEqual(children.count, 1)
        XCTAssertTrue(children[0] === leaf)
    }

    // MARK: - ViewWrapperCoordinator

    func testWrapperListsTheCoordinatorItWraps() {
        let leaf = ExposingLeafCoordinator()
        let wrapper = NavigationViewCoordinator(leaf)

        let children = wrapper.childCoordinators
        XCTAssertEqual(children.count, 1)
        XCTAssertTrue(children[0] === leaf)
    }

    func testWrapperListsOnlyOneLevelDown() {
        let leaf = ExposingLeafCoordinator()
        let inner = NavigationViewCoordinator(leaf)
        let outer = NavigationViewCoordinator(inner)

        let children = outer.childCoordinators
        XCTAssertEqual(children.count, 1)
        XCTAssertTrue(children[0] === inner, "the leaf is the inner wrapper's child, not the outer's")
    }

    // MARK: - Adopting from outside

    /// The reason this is a protocol: a coordinator the library has never heard of takes
    /// part by adopting it, and a walk that goes through the protocol alone finds
    /// everything under it — a tab, a wrapper and a custom holder included.
    func testAWalkThroughTheProtocolReachesBuiltInAndCustomCoordinatorsAlike() {
        let leaf = ExposingLeafCoordinator()
        let custom = CustomHolder(holding: [leaf])
        let wrapper = NavigationViewCoordinator(leaf)
        let tabs = ImperativeTabCoordinator()
        tabs.addTab(wrapper, tabItem: { _ in EmptyView() })

        // tabs   -> wrapper -> leaf : two levels, the second reached through a wrapper
        // custom -> leaf            : one level, through a type the library does not ship
        let fromTabs = descendants(of: tabs)
        XCTAssertEqual(fromTabs.count, 2)
        XCTAssertTrue(fromTabs[0] === wrapper)
        XCTAssertTrue(fromTabs[1] === leaf)

        let fromCustom = descendants(of: custom)
        XCTAssertEqual(fromCustom.count, 1)
        XCTAssertTrue(fromCustom[0] === leaf)
    }

    /// Everything below `node`, depth first, asking only through the protocol.
    private func descendants(of node: AnyObject) -> [AnyObject] {
        guard let exposing = coordinatorInstance(object: node) as? ChildCoordinatorExposing else { return [] }
        return exposing.childCoordinators.flatMap { [$0] + descendants(of: $0) }
    }
}

// MARK: - Test Helpers

@MainActor
private final class ExposingLeafCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack<ExposingLeafCoordinator>(initial: \.start)
    @Root var start = makeStart
    @ViewBuilder func makeStart() -> some View { EmptyView() }
}

/// A coordinator-like holder the library does not ship, adopting the protocol the way an
/// app's own coordinator would.
@MainActor
private final class CustomHolder: ChildCoordinatorExposing {
    let childCoordinators: [AnyObject]
    init(holding children: [AnyObject]) { childCoordinators = children }
}

/// Three tabs: a coordinator, a view, a coordinator.
@MainActor
private final class MixedTabsCoordinator: TabCoordinatable {
    var child = TabChild(startingItems: [
        \MixedTabsCoordinator.first,
        \MixedTabsCoordinator.plain,
        \MixedTabsCoordinator.last
    ])

    /// The coordinators the tabs built, in tab order, for the test to compare against.
    private(set) var leaves: [ExposingLeafCoordinator] = []

    @Route(tabItem: makeTabItem) var first = makeLeaf
    @Route(tabItem: makeTabItem) var plain = makePlain
    @Route(tabItem: makeTabItem) var last = makeLeaf

    func makeLeaf() -> ExposingLeafCoordinator {
        let leaf = ExposingLeafCoordinator()
        leaves.append(leaf)
        return leaf
    }

    func makePlain() -> some View { EmptyView() }

    @ViewBuilder func makeTabItem(isActive: Bool) -> some View { EmptyView() }
}
