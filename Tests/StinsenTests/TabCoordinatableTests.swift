//
//  TabCoordinatableTests.swift
//  StinsenTests
//

import XCTest
@testable import Stinsen
import SwiftUI

@MainActor
final class TabCoordinatableTests: XCTestCase {

    // MARK: - Imperative Tab API Tests

    func testAddTabViewIncreasesTabCount() {
        let coordinator = ImperativeTabCoordinator()
        coordinator.setupAllTabs()

        XCTAssertEqual(coordinator.child.allItems.count, 0)

        coordinator.addTab(Text("Tab 1"), tabItem: { _ in Text("T1") })
        XCTAssertEqual(coordinator.child.allItems.count, 1)

        coordinator.addTab(Text("Tab 2"), tabItem: { _ in Text("T2") })
        XCTAssertEqual(coordinator.child.allItems.count, 2)
    }

    func testAddTabCoordinatorIncreasesTabCount() {
        let coordinator = ImperativeTabCoordinator()
        coordinator.setupAllTabs()

        let child = TestChildCoordinator()
        coordinator.addTab(child, tabItem: { _ in Text("T1") })

        XCTAssertEqual(coordinator.child.allItems.count, 1)
    }

    func testFirstAddedTabBecomesActive() {
        let coordinator = ImperativeTabCoordinator()
        coordinator.setupAllTabs()

        coordinator.addTab(Text("Tab 1"), tabItem: { _ in Text("T1") })

        XCTAssertNotNil(coordinator.child.activeItem)
        XCTAssertEqual(coordinator.child.activeTab, 0)
    }

    func testSelectTabChangesActiveTab() {
        let coordinator = ImperativeTabCoordinator()
        coordinator.setupAllTabs()

        coordinator.addTab(Text("Tab 1"), tabItem: { _ in Text("T1") })
        coordinator.addTab(Text("Tab 2"), tabItem: { _ in Text("T2") })

        coordinator.selectTab(1)
        XCTAssertEqual(coordinator.child.activeTab, 1)

        coordinator.selectTab(0)
        XCTAssertEqual(coordinator.child.activeTab, 0)
    }

    func testOnTappedCalledWithIsRepeat() {
        let coordinator = ImperativeTabCoordinator()
        coordinator.setupAllTabs()

        var tappedRepeat: Bool?
        coordinator.addTab(Text("Tab 1"), tabItem: { _ in Text("T1") }, onTapped: { isRepeat in
            tappedRepeat = isRepeat
        })
        coordinator.addTab(Text("Tab 2"), tabItem: { _ in Text("T2") })

        // Changed with Q1.6c-TAB: choosing a tab from code is not a user tap (as in UIKit), so
        // onTapped is reached through the user's path, `userSelectedTab`, and not `selectTab`.
        coordinator.selectTab(0)
        coordinator.selectTab(1)
        coordinator.selectTab(0)
        XCTAssertNil(tappedRepeat)

        // User taps the same tab again → isRepeat = true
        coordinator.child.userSelectedTab(0)
        XCTAssertEqual(tappedRepeat, true)

        // User taps a different tab → isRepeat = false
        coordinator.child.userSelectedTab(1)
        coordinator.child.userSelectedTab(0)
        XCTAssertEqual(tappedRepeat, false)
    }

    // MARK: - TabChild Tests

    func testTabChildUserSelectionTriggersOnTapped_codeAssignmentDoesNot() {
        let child = TabChild(activeTab: 0)
        var tappedCount = 0

        child.allItems = [
            TabChildItem(
                presentable: AnyView(Text("A")),
                keyPathIsEqual: { _ in false },
                tabItem: { _ in AnyView(EmptyView()) },
                tabBarItem: { nil },
                onTapped: { _ in tappedCount += 1 }
            ),
            TabChildItem(
                presentable: AnyView(Text("B")),
                keyPathIsEqual: { _ in false },
                tabItem: { _ in AnyView(EmptyView()) },
                tabBarItem: { nil },
                onTapped: { _ in tappedCount += 1 }
            )
        ]
        child.activeItem = child.allItems[0]

        // Changed with Q1.6c-TAB: assigning activeTab from code is not a user tap; only
        // userSelectedTab (the tab bar's path) announces to onTapped.
        child.activeTab = 1
        XCTAssertEqual(tappedCount, 0)

        child.userSelectedTab(0)
        XCTAssertEqual(tappedCount, 1)
    }

    func testTabFocusFirst_tabNotInItems_throwsRouteNotFound() {
        let coordinator = FocusTabsCoordinator()
        coordinator.setupAllTabs()
        XCTAssertEqual(coordinator.child.allItems.count, 2)
        coordinator.selectTab(1)

        // `third` is declared on the coordinator but is not one of its `startingItems`.
        XCTAssertThrowsError(try coordinator.focusFirst(\.third)) { error in
            XCTAssertEqual(error as? FocusError, .routeNotFound)
        }
        XCTAssertEqual(coordinator.child.activeTab, 1, "a route that is not a tab leaves the selection where it was")

        XCTAssertNoThrow(try coordinator.focusFirst(\.first))
        XCTAssertEqual(coordinator.child.activeTab, 0)
    }

    func testTabChildAllItemViewsReturnsNilWhenNoItems() {
        let child = TabChild(startingItems: [], activeTab: 0)
        XCTAssertNil(child.allItemViews)
    }

    func testTabChildImperativeInitStartsEmpty() {
        let child = TabChild(activeTab: 0)
        XCTAssertNotNil(child.allItems)
        XCTAssertTrue(child.allItems.isEmpty)
    }

    // MARK: - Memory Tests

    func testTabCoordinatorIsReleasedAfterSetupAllTabs() {
        weak var weakCoordinator: ReleaseTestTabCoordinator?

        autoreleasepool {
            let coordinator = ReleaseTestTabCoordinator()
            coordinator.setupAllTabs()
            weakCoordinator = coordinator
        }

        XCTAssertNil(weakCoordinator)
    }

    // The test above has a tab that is a view. The cases below have tabs that are
    // coordinators, which is where a tab coordinator can be kept alive by what it holds,
    // or keep what it holds alive: each tab is its own object with its own closures.

    func testTabCoordinatorAndItsCoordinatorTabsAreReleasedTogether() {
        var weakCoordinator: WeakObject!
        var weakTabs: [WeakObject] = []

        autoreleasepool {
            let coordinator = CoordinatorTabsTestCoordinator()
            coordinator.setupAllTabs()
            weakCoordinator = WeakObject(coordinator)
            weakTabs = coordinator.tabbedCoordinators.map { WeakObject($0) }

            XCTAssertEqual(weakTabs.count, 2, "the test must start with both tabs alive, or it proves nothing")
        }

        XCTAssertNil(weakCoordinator.object, "the tab coordinator outlived its owner")
        XCTAssertEqual(weakTabs.map { $0.object == nil }, [true, true], "a tab outlived the tab coordinator that held it")
    }

    func testTabCoordinatorAndItsCoordinatorTabsAreReleasedAfterTabsWereTapped() {
        var weakCoordinator: WeakObject!
        var weakTabs: [WeakObject] = []

        autoreleasepool {
            let coordinator = CoordinatorTabsTestCoordinator()
            coordinator.setupAllTabs()
            weakCoordinator = WeakObject(coordinator)
            weakTabs = coordinator.tabbedCoordinators.map { WeakObject($0) }

            // Changed with Q1.6c-TAB: onTapped is reached by user taps only, so the taps that
            // exercise the closures (and what they capture) are the user's, not selectTab's.
            coordinator.child.userSelectedTab(1)
            coordinator.child.userSelectedTab(0)
            coordinator.child.userSelectedTab(0)

            // Guards against a test that taps nothing and passes for the wrong reason.
            XCTAssertEqual(coordinator.taps, [false, false, true])
        }

        XCTAssertNil(weakCoordinator.object, "tapping a tab left the tab coordinator retained")
        XCTAssertEqual(weakTabs.map { $0.object == nil }, [true, true], "tapping a tab left a tab retained")
    }

    /// The other cases are owned by the test's own scope. Here a real parent coordinator
    /// holds the tab coordinator, which is the direction the weak back-references exist for:
    /// the tab coordinator's `parent` points at the navigation coordinator, and a tab's
    /// ownership must not run back up through it.
    func testTabCoordinatorAndItsTabsAreReleasedWhenTheParentCoordinatorLetsGo() {
        var weakParent: WeakObject!
        var weakCoordinator: WeakObject!
        var weakTabs: [WeakObject] = []

        autoreleasepool {
            let parent = TestNavigationCoordinator()
            let coordinator = parent.route(.push, to: CoordinatorTabsTestCoordinator())
            coordinator.setupAllTabs()
            coordinator.selectTab(1)
            weakParent = WeakObject(parent)
            weakCoordinator = WeakObject(coordinator)
            weakTabs = coordinator.tabbedCoordinators.map { WeakObject($0) }

            XCTAssertTrue(coordinator.parent === parent, "the test must really have a parent to let go")
            XCTAssertEqual(weakTabs.count, 2)
        }

        XCTAssertNil(weakParent.object)
        XCTAssertNil(weakCoordinator.object, "the tab coordinator outlived the coordinator that held it")
        XCTAssertEqual(weakTabs.map { $0.object == nil }, [true, true], "a tab outlived its grandparent")
    }

    func testImperativeCoordinatorTabIsReleasedWithTabCoordinator() {
        var weakCoordinator: WeakObject!
        var weakTab: WeakObject!

        autoreleasepool {
            let coordinator = ImperativeTabCoordinator()
            let tab = coordinator.addTab(CoordinatorTabLeaf(), tabItem: { _ in EmptyView() })
            weakCoordinator = WeakObject(coordinator)
            weakTab = WeakObject(tab)

            coordinator.selectTab(0)
            XCTAssertNotNil(weakTab.object)
        }

        XCTAssertNil(weakCoordinator.object)
        XCTAssertNil(weakTab.object)
    }

    // MARK: - A tab's child asking the tab to close it (R1.4c, Q5)

    /// A tab coordinator cannot close the screens it shows. That used to be a `fatalError`; it is
    /// now a misuse report that closes nothing, runs no `action`, and takes back the "close was
    /// asked for" mark, so the same child asking again gets the same answer and not "already
    /// closed".
    ///
    /// The library does not make a tab the parent of the coordinators it shows, so the test sets
    /// it, as an app would that wanted this path.
    func testTabChildDismissCoordinator_isReportedAsMisuse_neverRunsAction_andAsksAgainTheSameWay() {
        let originalHandler = PresentationMisuse.assertHandler
        let originalObserver = PresentationMisuse.observer
        var asserted: [String] = []
        var observed: [String] = []
        PresentationMisuse.assertHandler = { asserted.append($0) }
        PresentationMisuse.observer = { observed.append($0) }
        defer {
            PresentationMisuse.assertHandler = originalHandler
            PresentationMisuse.observer = originalObserver
        }

        let tab = CoordinatorTabsTestCoordinator()
        tab.setupAllTabs()
        guard let leaf = tab.tabbedCoordinators.first as? CoordinatorTabLeaf else {
            return XCTFail("the first tab must be the coordinator the test closes")
        }
        leaf.parent = tab

        var actions = 0
        leaf.dismissCoordinator { actions += 1 }
        XCTAssertEqual(actions, 0, "a refused close must not run the caller's action")
        XCTAssertEqual(observed.count, 1, "the refusal is reported once")
        XCTAssertEqual(asserted.count, 1, "and asserts in DEBUG, like any misuse")
        XCTAssertFalse(leaf.stack.dismissalRequested, "nothing will close it, so it must not stay marked as asked to close")

        leaf.dismissCoordinator { actions += 1 }
        XCTAssertEqual(actions, 0)
        XCTAssertEqual(observed.count, 2, "the second ask is refused the same way")
        XCTAssertTrue(observed.allSatisfy { $0.contains("tab") && !$0.contains("already closed") },
            "the second ask is not reported as a repeat of a close that happened")

        // The refused ask lets go of the closure it was given.
        weak var probe: CompletionProbe?
        autoreleasepool {
            let held = CompletionProbe()
            probe = held
            leaf.dismissCoordinator { _ = held }
        }
        XCTAssertNil(probe, "a refused close must not keep the caller's action alive")
    }
}

// MARK: - Test Helpers

@MainActor
final class ImperativeTabCoordinator: TabCoordinatable {
    let child = TabChild(activeTab: 0)
}

/// Three tabs declared, two of them in `startingItems`.
@MainActor
private final class FocusTabsCoordinator: TabCoordinatable {
    var child = TabChild(startingItems: [\FocusTabsCoordinator.first, \FocusTabsCoordinator.second])

    @Route(tabItem: makeTabItem) var first = makeView
    @Route(tabItem: makeTabItem) var second = makeView
    @Route(tabItem: makeTabItem) var third = makeView

    func makeView() -> some View { EmptyView() }

    @ViewBuilder func makeTabItem(isActive: Bool) -> some View { EmptyView() }
}

@MainActor
private final class ReleaseTestTabCoordinator: TabCoordinatable {
    var child = TabChild(startingItems: [\ReleaseTestTabCoordinator.first])

    @Route(tabItem: makeTabItem, onTapped: onTappedFirst) var first = makeFirst

    func makeFirst() -> some View {
        EmptyView()
    }

    @ViewBuilder func makeTabItem(isActive: Bool) -> some View {
        EmptyView()
    }

    func onTappedFirst(_ isRepeat: Bool, view: AnyView) {}
}

/// A weak reference that can sit in an array, so a test can ask "is it gone?" of several
/// objects after the strong ones went out of scope.
@MainActor
private struct WeakObject {
    weak var object: AnyObject?
    init(_ object: AnyObject) { self.object = object }
}

@MainActor
private final class CoordinatorTabLeaf: NavigationCoordinatable {
    let stack = CoordinatorStack<CoordinatorTabLeaf>(initial: \.start)
    @Root var start = makeStart
    @ViewBuilder func makeStart() -> some View { EmptyView() }
}

/// Two tabs, both coordinators — the other release test's coordinator has a view tab.
@MainActor
private final class CoordinatorTabsTestCoordinator: TabCoordinatable {
    var child = TabChild(startingItems: [
        \CoordinatorTabsTestCoordinator.first,
        \CoordinatorTabsTestCoordinator.second
    ])

    /// What `didTap` reported, in order: whether each tap was a re-tap.
    private(set) var taps: [Bool] = []

    @Route(tabItem: makeTabItem, onTapped: didTap) var first = makeFirst
    @Route(tabItem: makeTabItem, onTapped: didTap) var second = makeSecond

    func makeFirst() -> CoordinatorTabLeaf { CoordinatorTabLeaf() }
    func makeSecond() -> CoordinatorTabLeaf { CoordinatorTabLeaf() }

    @ViewBuilder func makeTabItem(isActive: Bool) -> some View { EmptyView() }

    func didTap(_ isRepeat: Bool, tab: CoordinatorTabLeaf) {
        taps.append(isRepeat)
    }
}
